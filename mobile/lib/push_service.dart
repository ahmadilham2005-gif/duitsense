import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

typedef TokenSender = Future<void> Function(String token);

class PushService {
  static StreamSubscription<String>? _refresh;
  static bool _ready = false;
  static int _generation = 0;
  static final openAlerts = ValueNotifier<int?>(null);

  static Future<void> init() async {
    if (kIsWeb ||
        ![
          TargetPlatform.iOS,
          TargetPlatform.android,
        ].contains(defaultTargetPlatform)) {
      return;
    }
    try {
      await Firebase.initializeApp();
      _ready = true;
      final messaging = FirebaseMessaging.instance;
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _open(initial);
    } catch (_) {
      debugPrint('Push unavailable. Local account features remain available.');
    }
  }

  static void _open(RemoteMessage message) {
    openAlerts.value = int.tryParse(message.data['user_id'] ?? '');
  }

  static Future<void> registerForUser(TokenSender sendToken) async {
    if (!_ready) return;
    final generation = ++_generation;
    try {
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission();
      if (generation != _generation ||
          permission.authorizationStatus == AuthorizationStatus.denied) {
        return;
      }
      await _refresh?.cancel();
      if (generation != _generation) return;
      _refresh = messaging.onRegistered.listen((token) async {
        if (generation != _generation) return;
        try {
          for (var attempt = 0; attempt < 3; attempt++) {
            if (generation != _generation) return;
            try {
              await sendToken(token);
              break;
            } catch (_) {
              if (attempt == 2) rethrow;
              await Future<void>.delayed(Duration(seconds: 1 << attempt));
            }
          }
        } catch (_) {
          debugPrint('Device registration failed.');
        }
      });
      // iOS may still be waiting for Apple when the permission sheet closes.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        for (var attempt = 0; attempt < 12; attempt++) {
          if (generation != _generation) return;
          if (await messaging.getAPNSToken() != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (generation == _generation) await messaging.register();
    } catch (_) {
      debugPrint('Push unavailable on this device.');
    }
  }

  static Future<void> stop() async {
    ++_generation;
    openAlerts.value = null;
    await _refresh?.cancel();
    _refresh = null;
    if (_ready) {
      try {
        await FirebaseMessaging.instance.unregister().timeout(
          const Duration(seconds: 3),
        );
      } catch (_) {}
    }
  }
}
