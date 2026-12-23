import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Sends the device token to the backend (use your existing API client and
/// attach the logged-in user's JWT there).
typedef TokenSender = Future<void> Function(String token);

class PushService {
  static StreamSubscription<String>? _refreshSub;

  /// Call once in main(), before runApp():
  ///   WidgetsFlutterBinding.ensureInitialized();
  ///   await PushService.init();
  static Future<void> init() async {
    try {
      await Firebase.initializeApp();
    } catch (e) {
      // Never let a push problem stop the app from starting.
      debugPrint('Firebase init failed: $e');
    }
  }

  /// Call after a successful login.
  static Future<void> registerForUser(TokenSender sendToken) async {
    try {
      final messaging = FirebaseMessaging.instance;

      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('Push permission denied by the user');
        return;
      }

      final token = await messaging.getToken();
      debugPrint('FCM token: $token'); // handy for the Firebase test message
      if (token != null) await sendToken(token);

      // Tokens can change, so keep the backend up to date.
      await _refreshSub?.cancel();
      _refreshSub = messaging.onTokenRefresh.listen((t) {
        sendToken(t).catchError((Object e) => debugPrint('Token update failed: $e'));
      });
    } catch (e) {
      debugPrint('Push registration failed: $e');
    }
  }

  /// Messages that arrive while the app is open (Android does not show these
  /// as system notifications by itself, so show a SnackBar or dialog).
  static Stream<RemoteMessage> get foregroundMessages =>
      FirebaseMessaging.onMessage;

  /// Call on logout so the old account stops being updated.
  static Future<void> stop() async {
    await _refreshSub?.cancel();
    _refreshSub = null;
  }
}