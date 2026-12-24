import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'profiling/api_service.dart';

/// Push is optional. Alert history works on a local build without Firebase.
class PushService {
  static bool _ready = false;
  static const _storage = FlutterSecureStorage();
  static const _key = 'duitsense.installation';

  static Future<void> init() async {
    if (!const bool.fromEnvironment('DUITSENSE_PUSH')) return;
    try {
      await Firebase.initializeApp();
      _ready = true;
    } catch (_) {
      debugPrint('Push unavailable. Check the Firebase app configuration.');
    }
  }

  StreamSubscription<String>? _registrations;
  StreamSubscription<RemoteMessage>? _opened;
  StreamSubscription<RemoteMessage>? _foreground;

  static bool matchesAccount(int? active, int uid, RemoteMessage message) =>
      active == uid && message.data['user_id'] == uid.toString();

  Future<void> _pending = Future.value();
  int? _account;
  int _generation = 0;
  bool _retryOnRefresh = false;
  String? _fid;

  Future<void> registerForUser(
    ApiService api,
    int uid,
    VoidCallback openAlerts,
    VoidCallback showAlert,
  ) async {
    if (!_ready || (_account == uid && !_retryOnRefresh)) return;
    _retryOnRefresh = false;
    _account = uid;
    final generation = ++_generation;
    bool current() => _account == uid && generation == _generation;
    await _foreground?.cancel();
    await _opened?.cancel();
    await _registrations?.cancel();
    if (!current()) return;
    void open(RemoteMessage message) {
      if (matchesAccount(_account, uid, message)) {
        openAlerts();
      }
    }

    try {
      final messaging = FirebaseMessaging.instance;
      _opened = FirebaseMessaging.onMessageOpenedApp.listen(open);
      final initial = await messaging.getInitialMessage();
      if (!current()) return;
      if (initial != null) open(initial);
      final permission = await messaging.requestPermission();
      if (!current()) return;
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('Push permission denied. Enable notifications and refresh.');
        _retryOnRefresh = true;
        return;
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        _foreground = FirebaseMessaging.onMessage.listen((message) {
          if (matchesAccount(_account, uid, message)) showAlert();
        });
      }
      if (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      if (!current()) return;
      final registered = Completer<void>();
      _registrations = messaging.onRegistered.listen((fid) {
        if (!current() || fid.isEmpty) return;
        if (!registered.isCompleted) registered.complete();
        _pending = _pending.then((_) async {
          if (!current()) return;
          try {
            final previous = _fid ?? await _storage.read(key: _key);
            if (!current()) return;
            await api.device(uid, fid);
            _fid = fid;
            if (current()) _retryOnRefresh = false;
            debugPrint('Push registration saved by DuitSense.');
            await _storage.write(key: _key, value: fid);
            if (previous != null && previous != fid) {
              await api.device(uid, previous, remove: true);
            }
          } catch (error) {
            if (current()) _retryOnRefresh = true;
            final status = error is ApiError ? error.status : null;
            debugPrint('Push device sync failed (HTTP $status). Refresh to retry.');
          }
        });
      });
      // Native auto-init is disabled. Register explicitly after permission.
      await messaging.register().timeout(const Duration(seconds: 20));
      if (!current()) return;
      await registered.future.timeout(const Duration(seconds: 15));
    } catch (error) {
      if (!current()) return;
      _retryOnRefresh = true;
      final code = error is FirebaseException ? error.code : error.runtimeType;
      debugPrint('Push registration failed ($code). Refresh to retry.');
    }
  }

  Future<void> stop(ApiService api) async {
    final uid = _account;
    _generation++;
    _account = null;
    await _foreground?.cancel();
    await _opened?.cancel();
    await _registrations?.cancel();
    if (uid == null) return;
    try {
      await _pending;
      final fid = _fid ?? await _storage.read(key: _key);
      if (fid != null) await api.device(uid, fid, remove: true);
      await _storage.delete(key: _key);
    } catch (_) {
      debugPrint('Could not unlink this device on the server.');
    } finally {
      _fid = null;
      try {
        await FirebaseMessaging.instance.unregister().timeout(
          const Duration(seconds: 5),
        );
      } catch (_) {
        debugPrint('Push unregistration unavailable.');
      }
    }
  }

  void dispose() {
    _generation++;
    _account = null;
    _foreground?.cancel();
    _opened?.cancel();
    _registrations?.cancel();
  }
}
