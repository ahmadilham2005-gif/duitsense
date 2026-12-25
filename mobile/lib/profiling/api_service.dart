import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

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
    String base = const String.fromEnvironment(
      'DUITSENSE_API_URL',
      defaultValue: 'http://10.0.2.2:8000/api/v1',
    ),
  }) : base = base.trim().replaceFirst(RegExp(r'/+$'), ''),
       _client = client ?? http.Client();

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

  Future<Json> settings(String path, {Json? body, String? method}) => _request(
    method ?? (body == null ? 'GET' : 'POST'),
    '/settings/$path',
    body: body,
  );
  Future<void> logout() async {
    final offline = _offlineKey;
    _token = null;
    await _storage.delete(key: _key);
    if (offline != null) await _storage.delete(key: offline);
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

  Future<Json> updateProfile(Json data) =>
      _request('PUT', '/auth/me', body: data);
  Future<Json> manualHistory() => _request('GET', '/budget/expenses/manual');

  // Tie offline access to the last validated session, never to a global user.
  String? get _offlineKey => _token == null
      ? null
      : 'offline.' + sha256.convert(utf8.encode('$base:$_token')).toString();
  Future<void> rememberOwner(int id) async {
    final key = _offlineKey;
    if (key != null) await _storage.write(key: key, value: '$id');
  }

  Future<int?> offlineOwner() async {
    final key = _offlineKey;
    return key == null
        ? null
        : int.tryParse(await _storage.read(key: key) ?? '');
  }

  Future<Json> expenses() => _request('GET', '/auth/expenses');
  Future<Json> me() => _request('GET', '/auth/me');

  Future<Json> checkAlerts(int id) =>
      _request('POST', '/notifications/$id/check');

  Future<List<Json>> history(int id) async {
    final data = await _send('GET', '/notifications/$id');
    if (data is! List || data.any((row) => row is! Json)) {
      throw const ApiError('Could not read your alert history.');
    }
    return data.cast<Json>();
  }

  Future<Json> preferences(int id) =>
      _request('GET', '/notifications/$id/prefs');

  Future<Json> updatePreferences(int id, Json values) =>
      _request('PUT', '/notifications/$id/prefs', body: values);

  Future<Json> device(int id, String fid, {bool remove = false}) => _request(
    remove ? 'DELETE' : 'PUT',
    '/notifications/$id/devices',
    body: {'fid': fid},
  );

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
  Future<Json> finance(String kind, Json body) =>
      _request('POST', '/finance/$kind', body: body);
  Future<Json> dismissInsight(int id) =>
      _request('PATCH', '/insights/feed/$id');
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
    final data = await _send(method, path, body: body, signedIn: signedIn);
    if (data is! Json) {
      throw const ApiError('DuitSense returned an unreadable response.');
    }
    return data;
  }

  Future<Object?> _send(
    String method,
    String path, {
    Json? body,
    bool signedIn = true,
  }) async {
    final uri = Uri.tryParse('$base$path');
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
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
        if (status == 422 && path.startsWith('/budget/')) {
          final error = jsonDecode(utf8.decode(response.bodyBytes));
          if (error is Map &&
              error['detail'] is String &&
              const {
                'Use a date in this cycle through today.',
                'Choose an active category.',
                'Check the existing bill name and frequency.',
                'No nearby bill date. Check the bill or save as one-off.',
                'This bill occurrence is already paid.',
              }.contains(error['detail'])) {
            throw ApiError(error['detail'] as String, status);
          }
        }
        final message = switch (status) {
          401 =>
            signedIn ? 'Please sign in again.' : 'Incorrect email or password.',
          429 => 'Too many attempts. Wait five minutes.',
          503 when path.startsWith('/settings/') =>
            'This server needs an encryption key.',
          413 => 'The selected file is too large.',
          403 when path.startsWith('/settings/') =>
            'Check the password or account ownership.',
          409 when path == '/settings/categories' =>
            'That category name is already in use.',
          403 when path == '/auth/me' => 'Check your current password.',
          409 when path == '/auth/me' => 'Email already in use.',
          409 when path == '/budget/receipts' =>
            'Already imported or cycle changed. Refresh to check.',
          409 when !signedIn =>
            'This email is already registered. Log in instead.',
          409 => 'The active cycle changed. Refresh your dashboard.',
          422 => 'Check the values you entered and try again.',
          _ => 'Could not load DuitSense (HTTP $status). Please try again.',
        };
        throw ApiError(message, status);
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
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
