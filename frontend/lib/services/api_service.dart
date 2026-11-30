import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/errors/app_exception.dart';

typedef TokenProvider = String? Function();

/// Thin HTTP client for the FastAPI backend. Attaches the Supabase access token;
/// the backend verifies it independently. No secrets live in the app.
class ApiService {
  ApiService({required this.baseUrl, required this.tokenProvider, http.Client? client}) : _client = client ?? http.Client();

  final String baseUrl;
  final TokenProvider tokenProvider;
  final http.Client _client;

  static const _timeout = Duration(seconds: 45);

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final uri = base.isEmpty ? Uri.base.resolve(path) : Uri.parse('$base$path');
    return query == null ? uri : uri.replace(queryParameters: {...uri.queryParameters, ...query});
  }

  Map<String, String> get _headers {
    final token = tokenProvider();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send(() => _client.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> patch(String path, Object body) =>
      _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    final http.Response resp;
    try {
      resp = await request().timeout(_timeout);
    } on TimeoutException {
      throw const AppException('The server took too long to respond. Please try again.', code: 'timeout');
    } catch (_) {
      throw const AppException('Cannot reach the Vaani Kirana server. Check your connection.', code: 'network');
    }
    final body = resp.body.isEmpty ? null : jsonDecode(utf8.decode(resp.bodyBytes));
    if (resp.statusCode >= 200 && resp.statusCode < 300) return body;
    final err = body is Map<String, dynamic> ? body['error'] as Map<String, dynamic>? : null;
    throw AppException(
      (err?['message'] as String?) ?? 'Request failed (${resp.statusCode})',
      code: (err?['code'] as String?) ?? 'http_${resp.statusCode}',
      statusCode: resp.statusCode,
    );
  }
}
