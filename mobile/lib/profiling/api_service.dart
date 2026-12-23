import 'dart:async';
import 'dart:convert';

import '../push_service.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

class ApiError implements Exception {
  final String message;
  final int? status;
  const ApiError(this.message, [this.status]);
}

class ApiService {
  ApiService({
    http.Client? client,
    this.base = const String.fromEnvironment(
      'DUITSENSE_API_URL',
      defaultValue: 'http://10.0.2.2:8000/api/v1',
    ),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String base;
  static const _storage = FlutterSecureStorage();
  String? _token;
  String get _key => 'duitsense.session.$base';

  void close() => _client.close();

  Future<bool> restore() async {
    _token = await _storage.read(key: _key);
    return _token != null;
  }

  int? userId;
  Future<void> enablePush(int uid) async {
    if (uid == userId) return;
    userId = uid;
    await PushService.registerForUser((token) async {
      if (userId == uid) {
        await _request(
          'POST',
          '/notifications/$uid/fcm-token',
          body: {'fcm_token': token},
        );
      }
    });
  }

  Future<List<dynamic>> alerts() async {
    final id = userId;
    if (id == null) return [];
    await _request('POST', '/notifications/$id/check');
    final data = await _request('GET', '/notifications/$id');
    return data['notifications'] as List;
  }

  Future<void> logout() async {
    final uid = userId;
    userId = null;
    await PushService.stop();
    if (uid != null && _token != null) {
      try {
        await _request(
          'POST',
          '/notifications/$uid/fcm-token',
          body: {'fcm_token': null},
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        /* Expired and offline sessions must still clear locally. */
      }
    }
    _token = null;
    await _storage.delete(key: _key);
  }

  Future<void> authenticate(String? name, String email, String password) async {
    final registration = name != null;
    final result = await _request(
      'POST',
      registration ? '/auth/register' : '/auth/login',
      body: {
        if (registration) 'display_name': name,
        'email': email,
        'password': password,
      },
      signedIn: false,
    );
    final token = result['access_token'];
    if (token is! String || token.isEmpty) {
      throw const ApiError('The sign-in response was incomplete.');
    }
    try {
      await _storage.write(key: _key, value: token);
    } on PlatformException {
      throw const ApiError(
        'Could not store your session securely. Try logging in again.',
      );
    }
    _token = token;
  }

  Future<Json> me() => _request('GET', '/auth/me');
  Future<Json?> activeCycle() async {
    try {
      return await _request('GET', '/profile/cycle/active');
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<Json> budget(String path, Json data) =>
      _request("POST", "/budget/$path", body: data);
  Future<Json> insights() => _request('GET', '/insights');
  Future<Json> saveCycle(Json data, {int? id}) => id == null
      ? _request('POST', '/profile/cycle', body: data)
      : _request('PUT', '/profile/cycle/$id', body: data);

  Future<Json> _request(
    String method,
    String path, {
    Json? body,
    bool signedIn = true,
  }) async {
    final uri = Uri.tryParse('$base$path');
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'https' && !(kDebugMode && uri.scheme == 'http'))) {
      throw const ApiError(
        'Configure the DuitSense API address. Release builds require HTTPS.',
      );
    }
    final request = http.Request(method, uri)..followRedirects = false;
    if (signedIn) request.headers['Authorization'] = 'Bearer $_token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        final message = switch (status) {
          401 =>
            signedIn ? 'Please sign in again.' : 'Incorrect email or password.',
          409 when path == '/budget/receipts' => 'Already imported or cycle changed. Refresh to check.',
          409 when !signedIn =>
            'This email is already registered. Log in instead.',
          409 => 'The active cycle changed. Refresh your dashboard.',
          422 => 'Check the values you entered and try again.',
          _ => 'Could not load DuitSense (HTTP $status). Please try again.',
        };
        throw ApiError(message, status);
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is List && path.startsWith('/notifications/')) {
        return {'notifications': data};
      }
      if (data is! Json) throw const FormatException();
      return data;
    } on TimeoutException {
      throw const ApiError(
        'Request timed out. Refresh to check before saving again.',
      );
    } on http.ClientException {
      throw const ApiError(
        'Cannot reach DuitSense. Check your connection and API address.',
      );
    } on FormatException {
      throw const ApiError('DuitSense returned an unreadable response.');
    }
  }
}
