/// Standalone runtime configuration for KisaanBandhu on-device intelligence layer.
///
/// Zero development computer or local HTTP server dependencies.
class AppConfig {
  AppConfig._();

  // ── Geocoding ─────────────────────────────────────────────────────────────
  /// Cache TTL for reverse-geocoded location strings (Mapbox Geocoding v6).
  static const Duration geocodingCacheTtl = Duration(minutes: 10);

  // ── On-Device RAG Retrieval ───────────────────────────────────────────────
  /// Number of knowledge chunks retrieved per farmer query.
  static const int ragTopK = 3;

  /// Knowledge base asset path (109 chunks with precomputed 384d vectors).
  static const String ragKnowledgeAsset = 'assets/rag/knowledge_base.json';

  /// Text embedding model asset path (all-MiniLM-L6-v2 TFLite).
  static const String embeddingModelAsset = 'assets/ml/embedding_model.tflite';

  /// WordPiece tokenizer vocab asset path.
  static const String tokenizerVocabAsset = 'assets/ml/vocab.txt';

  // ── On-Device Local LLM (Google LiteRT-LM / MediaPipe / Gemma 3 1B INT4) ───
  /// Model identifier tag for on-device inference.
  static const String llmModel = 'gemma3-1b-it-int4';

  /// Maximum total sequence length (prompt + output tokens).
  /// Sized to 2048 to support full RAG context and detailed agricultural answers.
  static const int llmMaxTokens = 2048;

  /// Inference execution timeout.
  static const Duration llmTimeout = Duration(seconds: 45);

  // ── Weather (Open-Meteo — free cloud API, no key) ─────────────────────────
  static const String weatherBaseUrl = 'https://api.open-meteo.com/v1/forecast';

  /// Cache TTL for weather observations before re-fetching.
  /// 10 minutes ensures assistant responses reflect current conditions.
  static const Duration weatherCacheTtl = Duration(minutes: 10);

  // ── Alert system ─────────────────────────────────────────────────────────
  /// Minimum cooldown between two consecutive alerts of the same type.
  static const Duration alertCooldown = Duration(hours: 6);

  // ── Context budget ────────────────────────────────────────────────────────
  /// Max characters for retrieved RAG knowledge in prompt (~400 tokens).
  static const int maxContextChars = 1600;
}
