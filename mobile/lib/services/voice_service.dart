import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'language_service.dart';

/// Centralized voice interaction service providing Speech-to-Text (STT)
/// and Text-to-Speech (TTS) for KisaanBandhu.
///
/// Designed for field resilience:
/// - Supports Hindi (`hi_IN` / `hi-IN`) and English (`en_IN` / `en_US`).
/// - Auto-selects voice engine configuration matching response language.
/// - Non-blocking: assistant text conversation works seamlessly even if audio fails.
class VoiceService {
  static final VoiceService _instance = VoiceService._internal();
  factory VoiceService() => _instance;
  VoiceService._internal();

  static VoiceService get instance => _instance;

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  bool _isSpeechInitialized = false;
  bool _isTtsInitialized = false;

  final ValueNotifier<bool> isListeningNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isSpeakingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String> spokenMessageIdNotifier = ValueNotifier<String>('');

  bool get isListening => isListeningNotifier.value;
  bool get isSpeaking => isSpeakingNotifier.value;

  /// Initializes STT and TTS engines.
  Future<void> initialize() async {
    await _initTts();
    await _initStt();
  }

  Future<void> _initTts() async {
    if (_isTtsInitialized) return;
    try {
      await _tts.awaitSynthCompletion(true);
      await _tts.setSpeechRate(0.45); // Slightly slower for clarity in field
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);

      _tts.setStartHandler(() {
        isSpeakingNotifier.value = true;
      });

      _tts.setCompletionHandler(() {
        isSpeakingNotifier.value = false;
        spokenMessageIdNotifier.value = '';
      });

      _tts.setCancelHandler(() {
        isSpeakingNotifier.value = false;
        spokenMessageIdNotifier.value = '';
      });

      _tts.setErrorHandler((msg) {
        debugPrint('[VoiceService] TTS Error: $msg');
        isSpeakingNotifier.value = false;
        spokenMessageIdNotifier.value = '';
      });

      _isTtsInitialized = true;
      debugPrint('[VoiceService] TTS initialized successfully');
    } catch (e) {
      debugPrint('[VoiceService] TTS initialization warning: $e');
    }
  }

  Future<bool> _initStt() async {
    if (_isSpeechInitialized) return true;
    try {
      _isSpeechInitialized = await _speech.initialize(
        onError: (err) {
          debugPrint('[VoiceService] STT Error: ${err.errorMsg}');
          isListeningNotifier.value = false;
        },
        onStatus: (status) {
          debugPrint('[VoiceService] STT Status: $status');
          if (status == 'notListening' || status == 'done') {
            isListeningNotifier.value = false;
          }
        },
      );
      debugPrint('[VoiceService] STT initialized: $_isSpeechInitialized');
      return _isSpeechInitialized;
    } catch (e) {
      debugPrint('[VoiceService] STT initialization warning: $e');
      _isSpeechInitialized = false;
      return false;
    }
  }

  /// Starts speech recognition in the designated or detected locale.
  Future<bool> startListening({
    required Function(String recognizedWords, double confidence) onResult,
    String? preferredLanguageCode,
  }) async {
    final ready = await _initStt();
    if (!ready) {
      debugPrint('[VoiceService] Speech recognition unavailable on this device');
      return false;
    }

    if (isSpeaking) {
      await stopSpeaking();
    }

    final isHi = preferredLanguageCode == 'hi' ||
        (preferredLanguageCode == null && LanguageService.instance.isHindi);
    final localeId = isHi ? 'hi_IN' : 'en_IN';

    try {
      isListeningNotifier.value = true;
      await _speech.listen(
        onResult: (result) {
          onResult(result.recognizedWords, result.confidence);
          if (result.finalResult) {
            isListeningNotifier.value = false;
          }
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.confirmation,
          cancelOnError: true,
          partialResults: true,
          onDevice: false,
          localeId: localeId,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('[VoiceService] Listen error: $e');
      isListeningNotifier.value = false;
      return false;
    }
  }

  /// Stops active speech recognition.
  Future<void> stopListening() async {
    if (_speech.isListening) {
      await _speech.stop();
    }
    isListeningNotifier.value = false;
  }

  /// Speaks the given text using appropriate Hindi or English voice.
  Future<void> speak(
    String text, {
    String? messageId,
    String? languageCode,
  }) async {
    await _initTts();

    // Clean Markdown formatting for clean TTS narration
    final cleanText = _cleanMarkdownForSpeech(text);
    if (cleanText.isEmpty) return;

    // Determine voice language: if text has Devanagari script, use Hindi voice
    final isHindiText = LanguageService.isTextHindi(cleanText) || languageCode == 'hi';
    final ttsLanguage = isHindiText ? 'hi-IN' : 'en-IN';

    try {
      await _tts.stop();
      spokenMessageIdNotifier.value = messageId ?? '';
      await _tts.setLanguage(ttsLanguage);
      await _tts.speak(cleanText);
    } catch (e) {
      debugPrint('[VoiceService] Speak error: $e');
      isSpeakingNotifier.value = false;
      spokenMessageIdNotifier.value = '';
    }
  }

  /// Stops any currently playing speech audio.
  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
    isSpeakingNotifier.value = false;
    spokenMessageIdNotifier.value = '';
  }

  /// Strips Markdown symbols and URLs so TTS sounds natural and farmer-friendly.
  String _cleanMarkdownForSpeech(String input) {
    var text = input;
    // Remove Markdown headers (#, ##, etc.)
    text = text.replaceAll(RegExp(r'#+\s*'), '');
    // Remove bold/italic stars and underscores
    text = text.replaceAll(RegExp(r'[*_~`]+'), '');
    // Remove links [text](url) -> text
    text = text.replaceAllMapped(
        RegExp(r'\[(.*?)\]\(.*?\)'), (match) => match.group(1) ?? '');
    // Remove bullet dashes and symbols
    text = text.replaceAll(RegExp(r'^\s*[-•*]\s*', multiLine: true), '');
    // Replace colons followed by newlines with periods
    text = text.replaceAll(RegExp(r':\s*\n'), '. ');
    return text.trim();
  }
}
