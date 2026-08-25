import '../../../models/prediction_result.dart';

enum MessageSender { user, assistant }

class ChatMessage {
  final String id;
  final String text;
  final MessageSender sender;
  final DateTime timestamp;

  /// Absolute path to an attached image (user messages only).
  final String? imagePath;

  /// ML inference result from attached image (user messages only).
  final PredictionResult? mlResult;

  /// RAG knowledge section names used to generate this response (assistant messages).
  final List<String> ragSources;

  /// True if the LLM generated this response (vs. RAG-only fallback).
  final bool llmUsed;

  const ChatMessage({
    required this.id,
    required this.text,
    required this.sender,
    required this.timestamp,
    this.imagePath,
    this.mlResult,
    this.ragSources = const [],
    this.llmUsed = false,
  });
}
