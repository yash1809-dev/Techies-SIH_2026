import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../config/app_config.dart';
import '../models/assistant_response.dart';
import '../models/detection_record.dart';

import '../models/prediction_result.dart';
import '../models/weather_model.dart';
import 'detection_repository.dart';
import 'farm_repository.dart';
import 'llm_service.dart';
import 'location_service.dart';
import 'ml_inference_service.dart';
import 'rag_service.dart';
import 'weather_service.dart';

/// Orchestrates the full Krishi AI intelligence pipeline:
///   User question + optional image
///   → ML inference (if image)
///   → RAG retrieval
///   → Farm/detection context
///   → Weather context
///   → LLM prompt construction
///   → Gemma 3 1B response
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

    // ── 1. Run ML inference if an image is attached and no result given ─────
    PredictionResult? prediction = mlResult;
    if (imageFile != null && prediction == null) {
      try {
        prediction = await _mlService.classifyImageFile(imageFile);
        debugPrint('[AssistantService] ML: ${prediction.displayTitle} (${prediction.confidencePercentage})');
      } catch (e) {
        debugPrint('[AssistantService] ML failed: $e');
      }
    }

    // ── 2. Build enriched query for RAG ─────────────────────────────────────
    String ragQuery = query;
    if (prediction != null && prediction.isValid) {
      ragQuery = '${prediction.crop} ${prediction.condition} $query';
    }

    // ── 3. Retrieve agricultural knowledge ───────────────────────────────────
    final chunks = await _ragService.retrieve(ragQuery, topK: AppConfig.ragTopK);
    final ragUsed = chunks.isNotEmpty;
    debugPrint('[AssistantService] RAG: ${chunks.length} chunks retrieved.');

    // ── 4. Fetch farm context (UID-isolated) ─────────────────────────────────
    String farmContext = '';
    List<DetectionRecord> recentDetections = [];
    if (uid != null) {
      try {
        final farms = await _farmRepo.streamUserFarms(uid).first;
        if (farms.isNotEmpty) {
          final farm = farms.first;
          farmContext = 'Farm: ${farm.name}';
          if (farm.cropType != null) farmContext += ', Crop: ${farm.cropType}';
          farmContext += ', Area: ${farm.formattedArea}';
        }

        // Latest 5 detections for history context
        recentDetections = await _detectionRepo.streamUserDetections(uid).first
            .then((list) => list.take(5).toList());
      } catch (e) {
        debugPrint('[AssistantService] Farm context error: $e');
      }
    }

    // ── 5. Fetch weather context ─────────────────────────────────────────────
    WeatherData? weather;
    final lastPos = LocationService.instance.lastKnownPosition;
    if (lastPos != null) {
      weather = await _weatherService.getWeather(lastPos.latitude, lastPos.longitude);
    }

    // ── 6. Build LLM prompt ──────────────────────────────────────────────────
    final prompt = _buildPrompt(
      query: query,
      prediction: prediction,
      chunks: chunks,
      weather: weather,
      farmContext: farmContext,
      recentDetections: recentDetections,
    );
    debugPrint('[AssistantService] Prompt length: ${prompt.length} chars');

    // ── 7. Generate LLM response ─────────────────────────────────────────────
    final llmText = await _llmService.generate(prompt);
    final llmAvailable = _llmService.isAvailable;
    final ragSources = chunks.map((c) => c.section).where((s) => s.isNotEmpty).toList();
    final mlSummary = prediction != null ? _buildMlSummary(prediction) : null;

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

    // ── 8. RAG-only fallback (LLM unavailable) ───────────────────────────────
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

    // ── 9. Full offline fallback ─────────────────────────────────────────────
    return AssistantResponse.unavailable(
      'The assistant is not fully available right now. '
      'Please ensure the RAG server is running (cd rag && uvicorn rag_server:app --port 5050) '
      'and Ollama is running with Gemma 3 1B (ollama pull gemma3:1b).',
    );
  }

  // ── Prompt builder ─────────────────────────────────────────────────────────

  String _buildPrompt({
    required String query,
    required PredictionResult? prediction,
    required List<RagChunk> chunks,
    required WeatherData? weather,
    required String farmContext,
    required List<DetectionRecord> recentDetections,
  }) {
    final buf = StringBuffer();

    buf.writeln('<start_of_turn>system');
    buf.writeln(
      'You are Krishi AI, an agricultural assistant for Indian farmers. '
      'You help farmers identify crop diseases, pests, and management strategies. '
      'You are precise, practical, and farmer-friendly. '
      'Always base your answers on the retrieved agricultural knowledge provided. '
      'If you are uncertain, say so clearly rather than guessing. '
      'Do NOT invent pesticide doses, chemical names, or treatment schedules. '
      'Give advice in a clear, step-by-step manner appropriate for small-scale farmers.',
    );
    buf.writeln('<end_of_turn>');
    buf.writeln('<start_of_turn>user');

    // ML section
    if (prediction != null) {
      buf.writeln('## ML DETECTION RESULT');
      buf.writeln('Crop: ${prediction.crop}');
      buf.writeln('Condition: ${prediction.condition}');
      buf.writeln('Confidence: ${prediction.confidencePercentage}');
      buf.writeln('Status: ${prediction.state.name}');
      if (!prediction.isValid) {
        buf.writeln('Note: The ML model could not make a confident diagnosis from this image.');
      }
      buf.writeln();
    }

    // RAG section (truncated to context budget)
    if (chunks.isNotEmpty) {
      buf.writeln('## RETRIEVED AGRICULTURAL KNOWLEDGE');
      int charsUsed = 0;
      for (final chunk in chunks) {
        final entry = '[${chunk.section}]\n${chunk.text}\n\n';
        if (charsUsed + entry.length > AppConfig.maxContextChars) break;
        buf.write(entry);
        charsUsed += entry.length;
      }
      buf.writeln();
    }

    // Weather section
    if (weather != null) {
      buf.writeln('## CURRENT WEATHER');
      buf.writeln(weather.toContextString());
      buf.writeln('Agricultural risk level: ${weather.diseaseRiskLevel}');
      buf.writeln();
    }

    // Farm context
    if (farmContext.isNotEmpty) {
      buf.writeln('## FARM CONTEXT');
      buf.writeln(farmContext);
      if (recentDetections.isNotEmpty) {
        buf.writeln('Recent detections:');
        for (final d in recentDetections.take(3)) {
          buf.writeln('  - ${d.displayTitle} (${d.confidencePercentage}) on ${d.createdAt.toLocal().toString().substring(0, 10)}');
        }
      }
      buf.writeln();
    }

    // The actual question
    buf.writeln('## FARMER QUESTION');
    buf.writeln(query);
    buf.writeln('<end_of_turn>');
    buf.writeln('<start_of_turn>model');

    return buf.toString();
  }

  String _buildMlSummary(PredictionResult r) {
    if (!r.isValid) return 'Image diagnosis uncertain (${r.state.name})';
    return '${r.crop} • ${r.condition} — ${r.confidencePercentage} confidence';
  }

  /// Compose a readable answer from RAG chunks when LLM is unavailable.
  String _buildRagOnlyFallback({
    required String query,
    required PredictionResult? prediction,
    required List<RagChunk> chunks,
    required WeatherData? weather,
  }) {
    final buf = StringBuffer();

    if (prediction != null && prediction.isValid) {
      buf.writeln('**Detection:** ${prediction.crop} — ${prediction.condition} (${prediction.confidencePercentage})');
      buf.writeln();
    }

    buf.writeln('**Agricultural Knowledge** (retrieved for your query):');
    buf.writeln();

    for (int i = 0; i < chunks.length.clamp(0, 3); i++) {
      final chunk = chunks[i];
      // Show first 400 chars of each chunk
      final preview = chunk.text.length > 400 ? '${chunk.text.substring(0, 400)}…' : chunk.text;
      buf.writeln('**${chunk.section}**');
      buf.writeln(preview);
      buf.writeln();
    }

    if (weather != null) {
      buf.writeln('**Current Weather:** ${weather.toContextString()}');
      buf.writeln();
    }

    buf.writeln('_Note: AI assistant (Ollama) is not available. Showing retrieved knowledge only._');
    buf.writeln('_Start Ollama with: `ollama serve` then `ollama pull ${AppConfig.llmModel}`_');

    return buf.toString();
  }
}
