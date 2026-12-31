import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// The API is hosted on Vercel (see `deploy_vercel.bat`).
///
/// For local development, `run_on_phone.bat` overrides the address with
/// `--dart-define=VOICE_SALES_API_BASE_URL=...`.
const backendBaseUrl = String.fromEnvironment(
  'VOICE_SALES_API_BASE_URL',
  defaultValue: 'https://supplier-connect-api-fh786.vercel.app',
);

/// The first request after a quiet period, or to the local API, can be slow.
const backendTimeout = Duration(seconds: 60);

const backendUnreachableMessage =
    'Could not reach the Supplier Connect server. Check your internet '
    'connection, then try again.';

class BackendApiException implements Exception {
  const BackendApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Sends signed-in requests for orders, inventory and wholesaler details.
class BackendApi {
  BackendApi({http.Client? client, FirebaseAuth? auth, String? baseUrl})
    : _client = client ?? http.Client(),
      _auth = auth ?? FirebaseAuth.instance,
      _baseUrl = baseUrl ?? backendBaseUrl;

  final http.Client _client;
  final FirebaseAuth _auth;
  final String _baseUrl;

  Future<Map<String, dynamic>> request(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final user = _auth.currentUser;
    if (user == null) throw const BackendApiException('Sign in first.');
    final uri = Uri.parse(
      '${_baseUrl.trim().replaceFirst(RegExp(r'/$'), '')}/$path',
    );

    Future<http.Response> send(bool refreshToken) async {
      final token = await user.getIdToken(refreshToken);
      final request = http.Request(method, uri)
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Content-Type'] = 'application/json';
      if (body != null) request.body = jsonEncode(body);
      return http.Response.fromStream(await _client.send(request));
    }

    http.Response response;
    try {
      response = await send(false).timeout(backendTimeout);
      if (response.statusCode == 401) {
        response = await send(true).timeout(backendTimeout);
      }
    } on TimeoutException {
      throw const BackendApiException(
        'The server took too long to answer. Try again.',
      );
    } on http.ClientException {
      throw const BackendApiException(backendUnreachableMessage);
    }

    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      decoded = null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map ? decoded['error'] : null;
      throw BackendApiException(
        message is String
            ? message
            : 'The request failed (HTTP ${response.statusCode}).',
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    throw const BackendApiException('The server returned an invalid answer.');
  }
}
