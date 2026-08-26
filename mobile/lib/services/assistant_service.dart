import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../config/app_config.dart';
import '../models/assistant_response.dart';
import '../models/detection_record.dart';
import '../models/farm_model.dart';
import '../models/field_point_context.dart';
import '../models/prediction_result.dart';
import '../models/weather_model.dart';
import 'detection_repository.dart';
import 'farm_repository.dart';
import 'language_service.dart';
import 'llm_service.dart';
import 'location_geocoding_service.dart';
import 'location_service.dart';
import 'ml_inference_service.dart';
import 'rag_service.dart';
import 'weather_service.dart';

/// Orchestrates the full KisaanBandhu intelligence pipeline:
///   User question + optional image
///   → vague-query classifier (returns clarification if too short/ambiguous)
///   → ML inference (if image)
///   → RAG retrieval
///   → Current device location + reverse geocoding (separate from farm name)
///   → Farm context
///   → Weather context (injected only when query is weather-relevant)
///   → LLM prompt construction (grounding rules + plain-text instruction)
///   → Gemma 3 1B on-device response
///   → AssistantResponse
class AssistantService {
  static final AssistantService _instance = AssistantService._internal();
  factory AssistantService() => _instance;
  AssistantService._internal();

  static AssistantService get instance => _instance;

  final _mlService = MLInferenceService();
  final _ragService = RagService.instance;
  final _llmService = LlmService.instance;
  final _weatherService = WeatherService.instance;
  final _farmRepo = FarmRepository.instance;
  final _detectionRepo = DetectionRepository.instance;
  final _geocoding = LocationGeocodingService.instance;

  /// Process a farmer's question with optional image attachment.
  ///
  /// [query]       – The farmer's text question.
  /// [imageFile]   – Optional image to run through the ML classifier.
  /// [mlResult]    – Pre-computed ML result (if image was already classified).
  Future<AssistantResponse> respond({
    required String query,
    File? imageFile,
    PredictionResult? mlResult,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    // ── 0. Vague query detection — short-circuit before Gemma ────────────────
    final clarification = _checkVagueQuery(query, hasImage: imageFile != null || mlResult != null);
    if (clarification != null) {
      return AssistantResponse(
        text: clarification,
        ragSources: const [],
        mlSummary: null,
        weatherUsed: false,
        ragUsed: false,
        llmUsed: false,
        llmAvailable: true,
        timestamp: DateTime.now(),
      );
    }

    // ── 1. Run ML inference if an image is attached and no result given ──────
    PredictionResult? prediction = mlResult;
    if (imageFile != null && prediction == null) {
      try {
        prediction = await _mlService.classifyImageFile(imageFile);
        debugPrint('[AssistantService] ML: ${prediction.displayTitle} (${prediction.confidencePercentage})');
      } catch (e) {
        debugPrint('[AssistantService] ML failed: $e');
      }
    }

    // ── 2. Build enriched query for RAG ──────────────────────────────────────
    String ragQuery = query;
    if (prediction != null && prediction.isValid) {
      ragQuery = '${prediction.crop} ${prediction.condition} $query';
    }

    // ── 3. Retrieve agricultural knowledge ───────────────────────────────────
    final chunks = await _ragService.retrieve(ragQuery, topK: AppConfig.ragTopK);
    final ragUsed = chunks.isNotEmpty;
    debugPrint('[AssistantService] RAG: ${chunks.length} chunks retrieved.');

    // ── 4. Get current device GPS position ───────────────────────────────────
    final currentPos = LocationService.instance.lastKnownPosition;
    String? geocodedLocation;
    if (currentPos != null) {
      // Reverse-geocode on demand (10-min cache)
      geocodedLocation = await _geocoding.reverseGeocode(
          currentPos.latitude, currentPos.longitude);
    }

    // ── 5. Fetch farm context (UID-isolated, separate from device location) ──
    String farmContext = '';
    List<DetectionRecord> recentDetections = [];
    if (uid != null) {
      try {
        final farms = await _farmRepo.streamUserFarms(uid).first;
        if (farms.isNotEmpty) {
          final farm = farms.first;
          farmContext = 'Farm name: ${farm.name}';
          if (farm.cropType != null) farmContext += ', Crop: ${farm.cropType}';
          farmContext += ', Area: ${farm.formattedArea}';
        }

        // Latest 5 detections for history context
        recentDetections = await _detectionRepo
            .streamUserDetections(uid)
            .first
            .then((list) => list.take(5).toList());
      } catch (e) {
        debugPrint('[AssistantService] Farm context error: $e');
      }
    }

    // ── 6. Fetch weather context (only when query is weather-relevant) ────────
    WeatherData? weather;
    final weatherNeeded = _isWeatherRelevantQuery(query);
    if (weatherNeeded && currentPos != null) {
      weather = await _weatherService.getWeather(
          currentPos.latitude, currentPos.longitude);
    }
    debugPrint('[AssistantService] Weather injected: ${weather != null}');

    // ── 7. Build LLM prompt ───────────────────────────────────────────────────
    final prompt = _buildPrompt(
      query: query,
      prediction: prediction,
      chunks: chunks,
      weather: weather,
      farmContext: farmContext,
      currentPos: currentPos,
      geocodedLocation: geocodedLocation,
      recentDetections: recentDetections,
    );
    debugPrint('[AssistantService] Prompt length: ${prompt.length} chars');

    // ── 8. Generate LLM response ──────────────────────────────────────────────
    final llmText = await _llmService.generate(prompt);
    final llmAvailable = _llmService.isAvailable;
    final ragSources =
        chunks.map((c) => c.section).where((s) => s.isNotEmpty).toList();
    final mlSummary =
        prediction != null ? _buildMlSummary(prediction) : null;

    if (llmText != null && llmText.isNotEmpty) {
      return AssistantResponse(
        text: llmText,
        ragSources: ragSources,
        mlSummary: mlSummary,
        weatherUsed: weather != null,
        ragUsed: ragUsed,
        llmUsed: true,
        llmAvailable: true,
        timestamp: DateTime.now(),
      );
    }

    // ── 9. RAG-only fallback (LLM unavailable) ────────────────────────────────
    if (ragUsed) {
      final fallbackText = _buildRagOnlyFallback(
        query: query,
        prediction: prediction,
        chunks: chunks,
        weather: weather,
      );
      return AssistantResponse(
        text: fallbackText,
        ragSources: ragSources,
        mlSummary: mlSummary,
        weatherUsed: weather != null,
        ragUsed: true,
        llmUsed: false,
        llmAvailable: llmAvailable,
        timestamp: DateTime.now(),
      );
    }

    // ── 10. Full offline fallback ─────────────────────────────────────────────
    return AssistantResponse.unavailable(
      'The agricultural knowledge base is currently loading. Please try your question again in a moment.',
    );
  }

  // ── Vague query classifier ─────────────────────────────────────────────────

  /// Returns a clarification question if the query is too vague or ambiguous.
  /// Returns null if the query is specific enough to proceed.
  String? _checkVagueQuery(String query, {bool hasImage = false}) {
    if (hasImage) return null; // Image always provides context

    final q = query.trim().toLowerCase();
    final words = q.split(RegExp(r'\s+')).where((w) => w.length > 1).toList();

    // Allow through: location/weather questions (even if short)
    if (_isLocationQuery(q) || _isWeatherRelevantQuery(q)) return null;

    // Allow through: disease/treatment questions with a specific term
    final hasMeaningfulContent = words.length >= 3 ||
        q.contains('how') ||
        q.contains('why') ||
        q.contains('what') ||
        q.contains('when') ||
        q.contains('where') ||
        q.contains('which') ||
        q.contains('should') ||
        q.contains('disease') ||
        q.contains('pest') ||
        q.contains('spray') ||
        q.contains('fertilize') ||
        q.contains('water') ||
        q.contains('irrigat') ||
        q.contains('harvest') ||
        q.contains('sow') ||
        q.contains('diagnos') ||
        q.contains('symptom') ||
        q.contains('treatment') ||
        q.contains('manage') ||
        q.contains('control') ||
        q.contains('detect') ||
        q.contains('रोग') ||
        q.contains('कीट') ||
        q.contains('दवा') ||
        q.contains('इल्ली') ||
        q.contains('सुंडी') ||
        q.contains('मक्खी') ||
        q.contains('उपचार') ||
        q.contains('खाद') ||
        q.contains('उर्वरक') ||
        q.contains('रोकथाम') ||
        q.contains('नियंत्रण') ||
        q.contains('छिड़काव') ||
        q.contains('पानी') ||
        q.contains('सिंचाई') ||
        q.contains('फसल') ||
        q.contains('कपास') ||
        q.contains('सोयाबीन') ||
        q.contains('टमाटर') ||
        q.contains('मौसम');

    if (!hasMeaningfulContent) {
      final isHindi = LanguageService.instance.isHindi;
      // Build a crop-aware clarification when possible
      final crop = _extractCropName(q);
      if (crop != null) {
        if (isHindi) {
          return 'जी अवश्य! आप $crop के बारे में क्या जानना चाहते हैं? '
              'जैसे: रोग की पहचान, कीट रोकथाम, खाद-उर्वरक, सिंचाई या फसल प्रबंधन।';
        }
        return 'Sure! What would you like to know about $crop? '
            'For example: disease identification, pest control, irrigation, '
            'fertilizer, weather risk, or general crop management.';
      }
      if (isHindi) {
        return 'कृपया अपना प्रश्न थोड़ा और स्पष्ट करें। आप फसल में रोग की पहचान, कीट रोकथाम, '
            'खाद-उर्वरक का उपयोग, सिंचाई या मौसम के जोखिम के बारे में पूछ सकते हैं।';
      }
      return 'Could you be more specific? For example, you can ask about '
          'disease identification, pest control, irrigation, fertilizer use, '
          'weather risk, or general crop management for your field.';
    }

    return null;
  }

  /// Detects a crop name in the query for richer clarification messages.
  String? _extractCropName(String q) {
    const crops = [
      'soybean', 'soya', 'cotton', 'wheat', 'rice', 'maize', 'corn',
      'sugarcane', 'groundnut', 'tomato', 'potato', 'onion', 'chili',
      'mango', 'mustard', 'gram', 'lentil', 'chickpea', 'sunflower',
      'कपास', 'सोयाबीन', 'टमाटर', 'गेहूं', 'धान', 'चावल', 'गन्ना', 'चना',
    ];
    for (final crop in crops) {
      if (q.contains(crop)) return crop;
    }
    return null;
  }

  /// True when the query is specifically about location/GPS/position.
  bool _isLocationQuery(String q) {
    return q.contains('locat') ||
        q.contains('where am i') ||
        q.contains('my location') ||
        q.contains('current place') ||
        q.contains('which place') ||
        q.contains('which city') ||
        q.contains('which village') ||
        q.contains('which district') ||
        q.contains('which state') ||
        q.contains('address') ||
        q.contains('gps') ||
        q.contains('coordinates') ||
        q.contains('latitude') ||
        q.contains('longitude') ||
        q.contains('near') ||
        q.contains('am i in') ||
        q.contains('which area');
  }

  /// True when weather context is relevant to the query.
  bool _isWeatherRelevantQuery(String q) {
    final lower = q.toLowerCase();
    return lower.contains('weather') ||
        lower.contains('temperature') ||
        lower.contains('rain') ||
        lower.contains('humid') ||
        lower.contains('wind') ||
        lower.contains('forecast') ||
        lower.contains('climate') ||
        lower.contains('celsius') ||
        lower.contains('degree') ||
        lower.contains('hot') ||
        lower.contains('cold') ||
        lower.contains('wet') ||
        lower.contains('dry') ||
        lower.contains('monsoon') ||
        lower.contains('storm') ||
        lower.contains('drought') ||
        lower.contains('flood') ||
        lower.contains('irrigation') ||
        lower.contains('irrigat') ||
        lower.contains('today') ||
        lower.contains('tonight') ||
        lower.contains('right now') ||
        lower.contains('disease risk') ||
        lower.contains('spray') && (lower.contains('day') || lower.contains('time') || lower.contains('when'));
  }

  // ── Prompt builder ─────────────────────────────────────────────────────────

  String _buildPrompt({
    required String query,
    required PredictionResult? prediction,
    required List<RagChunk> chunks,
    required WeatherData? weather,
    required String farmContext,
    required GeoCoordinate? currentPos,
    required String? geocodedLocation,
    required List<DetectionRecord> recentDetections,
  }) {
    final buf = StringBuffer();

    // ── System instruction ───────────────────────────────────────────────────
    buf.writeln('You are KisaanBandhu, an agricultural expert assistant for Indian farmers.');
    buf.writeln();

    final isHindi = LanguageService.instance.isHindi;
    if (isHindi) {
      buf.writeln('LANGUAGE MANDATE — STRICT DEVANAGARI HINDI:');
      buf.writeln('उत्तर केवल हिंदी में दें। देवनागरी लिपि का प्रयोग करें। हिंग्लिश या रोमन हिंदी का प्रयोग न करें।');
      buf.writeln('भारतीय किसानों के लिए सरल, शुद्ध और स्वाभाविक हिंदी में उत्तर दें।');
      buf.writeln('कृषि संबंधी शब्दों के लिए उचित हिंदी शब्दों (जैसे कीट, रोग, कीटनाशक, उर्वरक, रोकथाम, उपचार) का प्रयोग करें।');
    } else {
      buf.writeln('LANGUAGE MANDATE — ENGLISH:');
      buf.writeln('Respond entirely in English. Use clear, practical agricultural language suitable for Indian farmers.');
    }
    buf.writeln();

    buf.writeln('STRICT RULES — follow without exception:');
    buf.writeln('1. Use ONLY the retrieved agricultural knowledge provided below as your factual source.');
    buf.writeln('2. Do NOT invent scientific names, pesticide names, fertilizer doses, chemical concentrations,');
    buf.writeln('   application intervals, disease thresholds, or any crop-specific claims not in the retrieved context.');
    buf.writeln('3. If the retrieved knowledge does not contain enough information to answer a claim, explicitly say');
    if (isHindi) {
      buf.writeln('   "उपलब्ध कृषि ज्ञानकोष में इस विषय पर सत्यापित जानकारी उपलब्ध नहीं है।"');
    } else {
      buf.writeln('   "The available knowledge base does not contain verified information about this" instead of guessing.');
    }
    buf.writeln('4. For pest/disease management, follow severity escalation:');
    buf.writeln('   Low/early → monitoring, cultural practices, sanitation, mechanical/biological control');
    buf.writeln('   Moderate → integrated pest management, biological control');
    buf.writeln('   High/severe → chemical control ONLY if supported by retrieved knowledge');
    buf.writeln('   Uncertain/out of control → recommend laboratory testing and agricultural expert consultation.');
    buf.writeln('5. Do not describe neem oil as a chemical insecticide. It is a botanical/biological control product.');
    buf.writeln('6. IMPORTANT: Reply in plain text only. Do not use Markdown symbols like **, *, ##, __, or [links].');
    buf.writeln('   Use plain headings with a colon and plain lists with a dash.');
    buf.writeln('7. Be concise and farmer-friendly. Avoid academic jargon.');
    buf.writeln();

    // ── ML detection result ──────────────────────────────────────────────────
    if (prediction != null) {
      buf.writeln('ML DETECTION RESULT:');
      buf.writeln('Crop: ${prediction.crop}');
      buf.writeln('Condition: ${prediction.condition}');
      buf.writeln('Confidence: ${prediction.confidencePercentage}');
      buf.writeln();
    }

    // ── Retrieved agricultural knowledge (grounding source) ──────────────────
    if (chunks.isNotEmpty) {
      buf.writeln('RETRIEVED AGRICULTURAL KNOWLEDGE (primary factual source):');
      int charsUsed = 0;
      for (final chunk in chunks) {
        final entry = '[${chunk.section}]\n${chunk.text}\n\n';
        if (charsUsed + entry.length > AppConfig.maxContextChars) break;
        buf.write(entry);
        charsUsed += entry.length;
      }
      buf.writeln();
    }

    // ── Current device location (GPS + reverse-geocoded) ─────────────────────
    if (currentPos != null) {
      buf.writeln('CURRENT DEVICE LOCATION (from phone GPS sensor):');
      buf.writeln('Latitude: ${currentPos.latitude.toStringAsFixed(5)}');
      buf.writeln('Longitude: ${currentPos.longitude.toStringAsFixed(5)}');
      buf.writeln('GPS accuracy: ±${currentPos.accuracyMeters?.toStringAsFixed(0) ?? "?"}m');
      if (geocodedLocation != null) {
        buf.writeln('Human-readable location: $geocodedLocation');
      } else {
        buf.writeln('Human-readable location: not available (offline or geocoding failed)');
      }
      buf.writeln('Note: This is the physical device location, NOT the farm name.');
      buf.writeln();
    }

    // ── Farm context (separate from device location) ──────────────────────────
    if (farmContext.isNotEmpty) {
      buf.writeln('REGISTERED FARM CONTEXT (user-defined farm record):');
      buf.writeln(farmContext);
      buf.writeln('Note: The farm name is a user-defined label, not a geographical place name.');
      buf.writeln();
    }

    // ── Weather context (only when query is weather-relevant) ─────────────────
    if (weather != null) {
      buf.writeln('CURRENT WEATHER (Open-Meteo, current conditions at device GPS location):');
      buf.writeln(weather.toContextString());
      buf.writeln('Disease risk level: ${weather.diseaseRiskLevel}');
      buf.writeln();
    }

    // ── Farmer question ───────────────────────────────────────────────────────
    buf.writeln('FARMER QUESTION:');
    buf.writeln(query);
    buf.writeln();
    buf.writeln('Answer the question accurately using only the information above. Do not add unverified facts.');

    return buf.toString();
  }

  String _buildMlSummary(PredictionResult r) {
    if (!r.isValid) return 'Image diagnosis uncertain (${r.state.name})';
    return '${r.crop} - ${r.condition} — ${r.confidencePercentage} confidence';
  }

  /// Compose a readable answer from on-device RAG chunks when local LLM is
  /// initializing or offline.
  String _buildRagOnlyFallback({
    required String query,
    required PredictionResult? prediction,
    required List<RagChunk> chunks,
    required WeatherData? weather,
  }) {
    final buf = StringBuffer();

    if (prediction != null && prediction.isValid) {
      buf.writeln('Diagnosis: ${prediction.crop} - ${prediction.condition} (${prediction.confidencePercentage} confidence)');
      buf.writeln();
    }

    buf.writeln('Verified Agricultural Information:');
    buf.writeln();

    for (int i = 0; i < chunks.length.clamp(0, 3); i++) {
      final chunk = chunks[i];
      final preview =
          chunk.text.length > 450 ? '${chunk.text.substring(0, 450)}...' : chunk.text;
      buf.writeln('${chunk.section}:');
      buf.writeln(preview);
      buf.writeln();
    }

    if (weather != null) {
      buf.writeln('Field Weather: ${weather.toContextString()} (Risk: ${weather.diseaseRiskLevel})');
      buf.writeln();
    }

    return buf.toString();
  }

  /// Process a field point inspection with structured progression context.
  Future<AssistantResponse> respondToFieldPoint({
    required FieldPointContext fieldContext,
    required String query,
    File? imageFile,
    PredictionResult? mlResult,
  }) async {
    debugPrint('[FP_GEMMA] ENTER progression method');
    debugPrint('[FP_GEMMA] previous detection loaded\n  condition=${fieldContext.crop} • ${fieldContext.previousCondition}\n  confidence=${fieldContext.previousConfidence}');
    debugPrint('[FP_GEMMA] current ML result loaded\n  prediction=${mlResult?.predictedClass ?? "none"}');

    // 1. Run ML inference on follow-up image if provided
    PredictionResult? prediction = mlResult;
    if (imageFile != null && prediction == null) {
      try {
        debugPrint('[FIELD_GEMMA] ML started');
        prediction = await _mlService.classifyImageFile(imageFile);
        debugPrint('[FIELD_GEMMA] ML completed:\n  crop=${prediction.crop}\n  condition=${prediction.condition}\n  confidence=${prediction.confidence}');
      } catch (e) {
        debugPrint('[FIELD_GEMMA] ERROR: Field ML failed: $e');
      }
    } else if (prediction != null) {
      debugPrint('[FIELD_GEMMA] ML completed:\n  crop=${prediction.crop}\n  condition=${prediction.condition}\n  confidence=${prediction.confidence}');
    }

    // 2. Build enriched query for RAG
    String ragQuery = query;
    if (prediction != null && prediction.isValid) {
      ragQuery = '${prediction.crop} ${prediction.condition} $query';
    } else {
      ragQuery = '${fieldContext.crop} ${fieldContext.previousCondition} $query';
    }

    // 3. Retrieve agricultural knowledge
    debugPrint('[FP_GEMMA] RAG START (query="$ragQuery")');
    final chunks = await _ragService.retrieve(ragQuery, topK: AppConfig.ragTopK);
    debugPrint('[FP_GEMMA] RAG COMPLETE\n  chunks=${chunks.length}');
    final ragUsed = chunks.isNotEmpty;

    // 4. Fetch/use weather
    WeatherData? weather = fieldContext.currentWeather;
    if (weather == null && fieldContext.coordinates.latitude != 0) {
      try {
        weather = await _weatherService.getWeather(
          fieldContext.coordinates.latitude,
          fieldContext.coordinates.longitude,
        );
      } catch (_) {}
    }

    // 5. Build progression-aware prompt
    final prompt = _buildFieldPointPrompt(
      fieldContext: fieldContext,
      query: query,
      currentPrediction: prediction,
      chunks: chunks,
      weather: weather,
    );
    debugPrint('[FP_GEMMA] PROMPT CREATED\n  chars=${prompt.length}\n  approxTokens=${(prompt.length / 4).round()}');

    // 6. Generate LLM response
    debugPrint('[FP_GEMMA] LLM SERVICE ENTER');
    debugPrint('[FP_GEMMA] engine=LiteRT-LM / FFI\n  runtime=flutter_gemma (1.6.5)\n  model=gemma3-1b-it-int4\n  backend=cpu');
    debugPrint('[FP_GEMMA] GEMMA INIT START');
    final llmAvailable = await _llmService.initialize();
    debugPrint('[FP_GEMMA] GEMMA INIT COMPLETE: ready=$llmAvailable');

    String? llmText;
    if (llmAvailable) {
      try {
        llmText = await _llmService.generate(prompt);
      } catch (e, stack) {
        debugPrint('[FP_GEMMA] ERROR: $e\n$stack');
      }
    }

    final ragSources =
        chunks.map((c) => c.section).where((s) => s.isNotEmpty).toList();
    final mlSummary =
        prediction != null ? _buildMlSummary(prediction) : null;

    if (llmText != null && llmText.isNotEmpty) {
      return AssistantResponse(
        text: llmText,
        ragSources: ragSources,
        mlSummary: mlSummary,
        weatherUsed: weather != null,
        ragUsed: ragUsed,
        llmUsed: true,
        llmAvailable: true,
        timestamp: DateTime.now(),
      );
    }

    // 7. RAG fallback
    if (ragUsed) {
      debugPrint('[FP_GEMMA] Fallback to RAG response');
      final fallbackText = _buildRagOnlyFallback(
        query: query,
        prediction: prediction,
        chunks: chunks,
        weather: weather,
      );
      return AssistantResponse(
        text: fallbackText,
        ragSources: ragSources,
        mlSummary: mlSummary,
        weatherUsed: weather != null,
        ragUsed: true,
        llmUsed: false,
        llmAvailable: llmAvailable,
        timestamp: DateTime.now(),
      );
    }

    return AssistantResponse.unavailable(
      'Knowledge base is loading. Please try again.',
    );
  }

  String _buildFieldPointPrompt({
    required FieldPointContext fieldContext,
    required String query,
    required PredictionResult? currentPrediction,
    required List<RagChunk> chunks,
    required WeatherData? weather,
  }) {
    final buf = StringBuffer();

    buf.writeln('You are KisaanBandhu, an expert agricultural assistant embedded directly in a farmer\'s mobile device.');
    buf.writeln('You are inspecting a specific, geotagged detection point in the farmer\'s field.');
    buf.writeln();

    final isHindi = LanguageService.instance.isHindi;
    if (isHindi) {
      buf.writeln('LANGUAGE MANDATE — STRICT DEVANAGARI HINDI:');
      buf.writeln('उत्तर केवल हिंदी में दें। देवनागरी लिपि का प्रयोग करें। हिंग्लिश या रोमन हिंदी का प्रयोग न करें।');
      buf.writeln('भारतीय किसानों के लिए सरल, शुद्ध और स्वाभाविक हिंदी में उत्तर दें।');
      buf.writeln('कृषि संबंधी शब्दों के लिए उचित हिंदी शब्दों (जैसे कीट, रोग, कीटनाशक, उर्वरक, रोकथाम, उपचार) का प्रयोग करें।');
    } else {
      buf.writeln('LANGUAGE MANDATE — ENGLISH:');
      buf.writeln('Respond entirely in English. Use clear, practical agricultural language suitable for Indian farmers.');
    }
    buf.writeln();

    buf.writeln('STRICT GROUNDING & PROGRESSION RULES:');
    buf.writeln('1. Use ONLY verified facts from the RETRIEVED AGRICULTURAL KNOWLEDGE section below.');
    buf.writeln('2. Do NOT invent pesticide names, chemical doses, or unverified treatments.');
    buf.writeln('3. This is a progressive field inspection. Consider previous assessment history:');
    buf.writeln('   - If this is a repeat visit and the condition is persisting or worsening, do NOT blindly repeat the exact same initial advice.');
    buf.writeln('   - Acknowledge what was previously assessed and recommend the next appropriate, verified IPM escalation level.');
    buf.writeln('   - If condition is improving, advise continuing monitoring and good cultural practices.');
    buf.writeln('   - If severe or rapidly spreading, advise consulting a local agricultural extension officer / lab.');
    buf.writeln('4. Output in clean, readable text.');
    buf.writeln();

    // Field point coordinates & identity
    buf.writeln('FIELD POINT IDENTITY & LOCATION:');
    buf.writeln('Detection ID: ${fieldContext.detectionId}');
    buf.writeln('Coordinates: ${fieldContext.coordsLabel} (±${fieldContext.gpsAccuracyMeters?.toStringAsFixed(1) ?? "N/A"}m)');
    buf.writeln('Original Target: ${fieldContext.crop} - ${fieldContext.previousCondition} (${(fieldContext.previousConfidence * 100).toStringAsFixed(1)}% confidence)');
    buf.writeln('Total Previous Assessments: ${fieldContext.reviewCount}');
    buf.writeln();

    // Previous assessment history (structured, compact)
    if (fieldContext.previousAssessments.isNotEmpty) {
      buf.writeln('PREVIOUS FIELD POINT ASSESSMENTS (Newest to Oldest):');
      for (int i = 0; i < fieldContext.previousAssessments.length; i++) {
        final a = fieldContext.previousAssessments[i];
        buf.writeln('Assessment #${fieldContext.previousAssessments.length - i} (${a.createdAt.toIso8601String().split("T").first}):');
        buf.writeln('  Condition: ${a.crop} • ${a.condition} (${(a.mlConfidence * 100).toStringAsFixed(1)}%)');
        buf.writeln('  Severity: ${a.severityLabel}, Progression: ${a.progressionLabel}');
        buf.writeln('  Action Level: ${a.actionLevel.name}');
        if (a.recommendationSummary.isNotEmpty) {
          buf.writeln('  Previous Advice: ${a.recommendationSummary}');
        }
      }
      buf.writeln();
    } else {
      buf.writeln('PREVIOUS FIELD POINT ASSESSMENTS: None (Initial Inspection).');
      buf.writeln();
    }

    // Current visit ML prediction
    if (currentPrediction != null) {
      buf.writeln('CURRENT VISIT RE-SCAN IMAGE DIAGNOSIS:');
      buf.writeln('Crop: ${currentPrediction.crop}');
      buf.writeln('Condition: ${currentPrediction.condition}');
      buf.writeln('Confidence: ${currentPrediction.confidencePercentage}');
      buf.writeln('Status: ${currentPrediction.state.name}');
      buf.writeln();
    }

    // Weather
    if (weather != null) {
      buf.writeln('CURRENT FIELD WEATHER:');
      buf.writeln(weather.toContextString());
      buf.writeln('Disease risk level: ${weather.diseaseRiskLevel}');
      buf.writeln();
    }

    // Retrieved RAG
    if (chunks.isNotEmpty) {
      buf.writeln('RETRIEVED AGRICULTURAL KNOWLEDGE (Source of Truth):');
      int charCount = 0;
      for (final chunk in chunks) {
        if (charCount + chunk.text.length > AppConfig.maxContextChars) break;
        buf.writeln('--- [${chunk.section}] ---');
        buf.writeln(chunk.text);
        buf.writeln();
        charCount += chunk.text.length;
      }
    }

    // Farmer's question
    buf.writeln('FARMER QUESTION / VISIT NOTES:');
    buf.writeln(query.isNotEmpty ? query : 'Please evaluate the current progression of this field point and provide actionable follow-up advice.');
    buf.writeln();
    buf.writeln('Provide a concise, grounded, progression-aware recommendation.');

    return buf.toString();
  }
}
