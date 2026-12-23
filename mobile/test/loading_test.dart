import 'dart:async';

import 'package:duitsense/glass.dart';
import 'package:duitsense/main.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    'Startup stays visible while initialization is pending and releases its ticker',
    (t) async {
      final ready = Completer<void>();
      await t.pumpWidget(DuitSenseApp(startup: ready.future));
      await t.pump(const Duration(seconds: 2));
      expect(find.byType(Orbit), findsOneWidget);
      ready.complete();
      await t.pumpAndSettle();
      expect(find.text('Log in'), findsOneWidget);
      expect(find.byType(Orbit), findsNothing);
    },
  );
  testWidgets(
    'Reduced motion skips intro and high contrast disables panel blur',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            disableAnimations: true,
            highContrast: true,
          );
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pumpWidget(DuitSenseApp(startup: Future.value()));
      await t.pump();
      await t.pump();
      expect(find.byType(LoadingScreen), findsNothing);
      expect(
        t.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse,
      );
    },
  );
  testWidgets('Compact loader stops animating when motion is disabled', (
    t,
  ) async {
    await t.pumpWidget(const MaterialApp(home: Center(child: Orbit())));
    await t.pump(const Duration(milliseconds: 150));
    expect(t.binding.transientCallbackCount, greaterThan(0));
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.pumpAndSettle();
    expect(t.binding.transientCallbackCount, 0);
  });
}
