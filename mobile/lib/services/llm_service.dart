import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import '../config/app_config.dart';
import 'llm_provisioning_service.dart';

enum LlmStatus { uninitialized, ready, generating, unavailable }

/// Manages local, on-device Gemma 3 1B INT4 inference via Google LiteRT-LM (`dart:ffi`).
///
/// Architecture:
/// - Engine: LiteRtLmEngine (direct C++ FFI bindings, zero JNI overhead)
/// - Backend: PreferredBackend.cpu (XNNPACK multi-threaded CPU)
/// - Storage: application-private directory via flutter_gemma file system service
/// - Network: ZERO (100% on-device local execution)
///
/// Lifecycle:
/// - Lazy initialization: weights loaded only on first inference request
/// - Memory release: RAM released when leaving Assistant tab
/// - Session isolation: clean session per query, safely closed in finally block
class LlmService {
  static final LlmService _instance = LlmService._internal();
  factory LlmService() => _instance;
  LlmService._internal();

  static LlmService get instance => _instance;

  LlmStatus _status = LlmStatus.uninitialized;
  InferenceModel? _model;

  LlmStatus get status => _status;
  bool get isAvailable => _status == LlmStatus.ready || _status == LlmStatus.generating;

  /// Lazy-initializes the on-device LiteRT-LM runtime using CPU backend.
  Future<bool> initialize() async {
    if (_model != null && _status == LlmStatus.ready) return true;

    debugPrint('[GEMMA] model initialization started');

    try {
      final provisioned = await LlmProvisioningService.instance.checkModelStatus();
      if (!provisioned) {
        debugPrint('[GEMMA] model not provisioned on device — skipping init.');
        _status = LlmStatus.unavailable;
        return false;
      }

      _model = await FlutterGemma.getActiveModel(
        maxTokens: AppConfig.llmMaxTokens,
        preferredBackend: PreferredBackend.cpu,
      );

      _status = LlmStatus.ready;
      debugPrint('[GEMMA] model initialization completed (engine: LiteRT-LM / CPU, maxTokens: ${AppConfig.llmMaxTokens})');
      debugPrint('[GEMMA] inference engine created');
      return true;
    } catch (e, stack) {
      debugPrint('[GEMMA] initialization error: $e\n$stack');
      _model = null;
      _status = LlmStatus.unavailable;
      return false;
    }
  }

  /// Generates agricultural advice fully on-device using local Gemma weights.
  Future<String?> generate(String prompt) async {
    if (_model == null) {
      final ok = await initialize();
      if (!ok || _model == null) {
        debugPrint('[GEMMA] skipping generation — model not ready.');
        return null;
      }
    }

    _status = LlmStatus.generating;
    final stopwatch = Stopwatch()..start();

    final approxTokens = (prompt.length / 4).round();
    debugPrint('[GEMMA] prompt chars=${prompt.length}');
    debugPrint('[GEMMA] approximate prompt tokens=$approxTokens');
    debugPrint('[GEMMA] generation started');

    InferenceModelSession? session;

    try {
      debugPrint('[FP_GEMMA] SESSION START');
      session = await _model!.createSession();
      debugPrint('[FP_GEMMA] GENERATION START');

      await session.addQueryChunk(Message.text(text: prompt, isUser: true));
      final response = await session.getResponse().timeout(AppConfig.llmTimeout);

      stopwatch.stop();
      _status = LlmStatus.ready;

      final text = response.trim();
      debugPrint('[FP_GEMMA] GENERATION COMPLETE\n  chars=${text.length}');
      if (text.isNotEmpty) {
        debugPrint('[GEMMA] generation completed: ${text.length} chars in ${stopwatch.elapsedMilliseconds}ms');
        return text;
      }
      return null;
    } catch (e, stack) {
      stopwatch.stop();
      debugPrint('[FP_GEMMA] ERROR: $e\n$stack');
      _status = LlmStatus.ready;
      return null;
    } finally {
      if (session != null) {
        try {
          await session.close();
          debugPrint('[GEMMA] session disposed');
        } catch (_) {}
      }
    }
  }

  /// Minimal diagnostic test sending "Hello" directly to the local model.
  Future<String?> testMinimalPrompt(String testPrompt) async {
    debugPrint('[GEMMA-DIAGNOSTIC] Running minimal test prompt: "$testPrompt"');
    return generate(testPrompt);
  }

  /// Releases model weights from RAM when user leaves the Assistant screen.
  Future<void> releaseMemory() async {
    if (_model == null) return;
    try {
      debugPrint('[GEMMA] releasing on-device Gemma RAM resources...');
      await _model?.close();
      _model = null;
      _status = LlmStatus.uninitialized;
      debugPrint('[GEMMA] memory released');
    } catch (e) {
      debugPrint('[GEMMA] release error: $e');
    }
  }
}
