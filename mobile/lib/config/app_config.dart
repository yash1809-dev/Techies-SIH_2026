/// Centralised runtime configuration for Krishi AI intelligence layer.
///
/// URLs use Android emulator host alias (10.0.2.2 maps to the host machine).
/// For physical device testing change to your LAN IP.
class AppConfig {
  AppConfig._();

  // ── RAG retrieval server ──────────────────────────────────────────────────
  /// Base URL of the RAG FastAPI server (rag/rag_server.py).
  /// Run: cd rag && uvicorn rag_server:app --host 0.0.0.0 --port 5050
  static const String ragBaseUrl = 'http://10.0.2.2:5050';

  /// Number of knowledge chunks to retrieve per query.
  static const int ragTopK = 5;

  // ── Local LLM (Ollama) ───────────────────────────────────────────────────
  /// Base URL of the Ollama server.
  /// Run: ollama serve   (then: ollama pull gemma3:1b)
  static const String ollamaBaseUrl = 'http://10.0.2.2:11434';

  /// Ollama model tag.
  static const String llmModel = 'gemma3:1b';

  /// Maximum tokens for LLM generation.
  static const int llmMaxTokens = 512;

  /// LLM inference timeout.
  static const Duration llmTimeout = Duration(seconds: 60);

  // ── Weather (Open-Meteo — free, no API key) ───────────────────────────────
  static const String weatherBaseUrl = 'https://api.open-meteo.com/v1/forecast';

  /// How long to cache weather data before re-fetching.
  static const Duration weatherCacheTtl = Duration(minutes: 30);

  // ── Alert system ─────────────────────────────────────────────────────────
  /// Minimum gap between two alerts of the same type per user.
  static const Duration alertCooldown = Duration(hours: 6);

  // ── Context budget ────────────────────────────────────────────────────────
  /// Approximate max characters fed into the LLM prompt
  /// (~1500 tokens × ~4 chars/token).
  static const int maxContextChars = 6000;
}
