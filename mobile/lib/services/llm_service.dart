import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';

enum LlmStatus { unchecked, available, unavailable, generating }

/// Calls the local Ollama server to generate text using Gemma 3 1B.
///
/// Lazy-initialised — does not connect until first use.
/// Falls back gracefully if Ollama is not running.
///
/// Setup:
///   brew install ollama   (or download from ollama.com)
///   ollama serve
///   ollama pull gemma3:1b
class LlmService {
  static final LlmService _instance = LlmService._internal();
  factory LlmService() => _instance;
  LlmService._internal();

  static LlmService get instance => _instance;

  LlmStatus _status = LlmStatus.unchecked;

  LlmStatus get status => _status;
  bool get isAvailable => _status == LlmStatus.available || _status == LlmStatus.generating;

  /// Check whether Ollama is reachable and has the required model.
  Future<bool> checkAvailability() async {
    try {
      final response = await http
          .get(Uri.parse('${AppConfig.ollamaBaseUrl}/api/tags'))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final models = (body['models'] as List<dynamic>? ?? [])
            .map((m) => (m as Map<String, dynamic>)['name']?.toString() ?? '')
            .toList();

        final hasModel = models.any(
          (name) => name.toLowerCase().contains(AppConfig.llmModel.split(':').first.toLowerCase()),
        );

        _status = hasModel ? LlmStatus.available : LlmStatus.unavailable;
        debugPrint('[LlmService] Ollama models: $models. Target available: $hasModel');
      } else {
        _status = LlmStatus.unavailable;
      }
    } catch (e) {
      debugPrint('[LlmService] Ollama not reachable: $e');
      _status = LlmStatus.unavailable;
    }
    return _status == LlmStatus.available;
  }

  /// Generate a response for the given [prompt].
  ///
  /// Returns null if Ollama is unavailable or generation fails.
  Future<String?> generate(String prompt) async {
    // Lazy availability check on first call
    if (_status == LlmStatus.unchecked) {
      await checkAvailability();
    }
    if (_status == LlmStatus.unavailable) {
      debugPrint('[LlmService] Skipping generation — Ollama unavailable.');
      return null;
    }

    _status = LlmStatus.generating;
    final stopwatch = Stopwatch()..start();

    try {
      final uri = Uri.parse('${AppConfig.ollamaBaseUrl}/api/generate');
      final body = jsonEncode({
        'model': AppConfig.llmModel,
        'prompt': prompt,
        'stream': false,
        'options': {
          'num_predict': AppConfig.llmMaxTokens,
          'temperature': 0.3,   // Low temperature → more factual, consistent
          'top_p': 0.9,
          'stop': ['<end_of_turn>', '<eos>'],
        },
      });

      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(AppConfig.llmTimeout);

      stopwatch.stop();

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final text = decoded['response'] as String? ?? '';
        _status = LlmStatus.available;
        debugPrint('[LlmService] Generated ${text.length} chars in ${stopwatch.elapsedMilliseconds}ms');
        return text.trim().isEmpty ? null : text.trim();
      } else {
        debugPrint('[LlmService] HTTP ${response.statusCode}: ${response.body.substring(0, 200.clamp(0, response.body.length))}');
        _status = LlmStatus.available; // Server is up, just failed this request
        return null;
      }
    } catch (e) {
      stopwatch.stop();
      debugPrint('[LlmService] Generation error: $e');
      _status = LlmStatus.unavailable;
      return null;
    }
  }
}
