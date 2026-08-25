import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';

/// A single retrieved agricultural knowledge chunk.
class RagChunk {
  final String text;
  final String section;
  final String part;
  final String chunkId;
  final double score;

  const RagChunk({
    required this.text,
    required this.section,
    required this.part,
    required this.chunkId,
    required this.score,
  });

  factory RagChunk.fromJson(Map<String, dynamic> json) {
    return RagChunk(
      text: json['text'] as String? ?? '',
      section: json['section'] as String? ?? '',
      part: json['part'] as String? ?? '',
      chunkId: json['chunk_id'] as String? ?? '',
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// HTTP client for the RAG retrieval server (rag/rag_server.py).
///
/// Returns empty list gracefully if the server is unreachable.
class RagService {
  static final RagService _instance = RagService._internal();
  factory RagService() => _instance;
  RagService._internal();

  static RagService get instance => _instance;

  bool _serverAvailable = true;

  /// Retrieve the most relevant agricultural knowledge chunks for [query].
  Future<List<RagChunk>> retrieve(String query, {int topK = AppConfig.ragTopK}) async {
    if (!_serverAvailable) {
      // Briefly retry every call in case server came back up
      _serverAvailable = true;
    }

    try {
      final uri = Uri.parse('${AppConfig.ragBaseUrl}/query');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'query': query, 'top_k': topK}),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final results = (body['results'] as List<dynamic>? ?? [])
            .map((r) => RagChunk.fromJson(r as Map<String, dynamic>))
            .toList();
        debugPrint('[RagService] Retrieved ${results.length} chunks. Top: ${results.isNotEmpty ? results.first.section : "none"}');
        _serverAvailable = true;
        return results;
      } else {
        debugPrint('[RagService] HTTP ${response.statusCode}');
        return [];
      }
    } catch (e) {
      debugPrint('[RagService] Unavailable: $e');
      _serverAvailable = false;
      return [];
    }
  }

  /// Check whether the RAG server is reachable.
  Future<bool> isHealthy() async {
    try {
      final response = await http
          .get(Uri.parse('${AppConfig.ragBaseUrl}/health'))
          .timeout(const Duration(seconds: 5));
      _serverAvailable = response.statusCode == 200;
      return _serverAvailable;
    } catch (_) {
      _serverAvailable = false;
      return false;
    }
  }
}
