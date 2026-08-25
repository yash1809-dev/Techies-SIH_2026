import "dart:convert";
import "dart:typed_data";

import "package:http/http.dart" as http;
import "package:supabase_flutter/supabase_flutter.dart";

import "config.dart";

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  ApiException(this.message, [this.statusCode]);
  @override
  String toString() => message;
}

class Api {
  static final _client = http.Client();

  static Future<Map<String, String>> _headers() async {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    return {
      "Content-Type": "application/json",
      if (token != null) "Authorization": "Bearer $token",
    };
  }

  static dynamic _unwrap(http.Response res) {
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode >= 400 || body["success"] != true) {
      throw ApiException(
        (body is Map ? body["error"] : null)?.toString() ?? "Request failed (${res.statusCode})",
        res.statusCode,
      );
    }
    return body["data"];
  }

  static Future<dynamic> get(String path) async {
    final res = await _client.get(Uri.parse("${AppConfig.apiBaseUrl}$path"), headers: await _headers());
    return _unwrap(res);
  }

  static Future<dynamic> post(String path, {Map<String, dynamic>? body}) async {
    final res = await _client.post(
      Uri.parse("${AppConfig.apiBaseUrl}$path"),
      headers: await _headers(),
      body: jsonEncode(body ?? {}),
    );
    return _unwrap(res);
  }

  static Future<dynamic> put(String path, {Map<String, dynamic>? body}) async {
    final res = await _client.put(
      Uri.parse("${AppConfig.apiBaseUrl}$path"),
      headers: await _headers(),
      body: jsonEncode(body ?? {}),
    );
    return _unwrap(res);
  }

  static Future<dynamic> upload(String path, Uint8List bytes, String filename,
      {String field = "image", Map<String, String>? fields}) async {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    final req = http.MultipartRequest("POST", Uri.parse("${AppConfig.apiBaseUrl}$path"))
      ..fields.addAll(fields ?? {})
      ..files.add(http.MultipartFile.fromBytes(field, bytes, filename: filename));
    if (token != null) req.headers["Authorization"] = "Bearer $token";
    final streamed = await _client.send(req);
    final res = await http.Response.fromStream(streamed);
    return _unwrap(res);
  }
}
