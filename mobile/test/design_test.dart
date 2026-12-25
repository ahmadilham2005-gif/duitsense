import 'package:duitsense/main.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final size in [const Size(667, 375), const Size(852, 393)]) {
    testWidgets('Open the demo on a landscape phone $size', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      await t.pumpWidget(const DuitSenseApp());
      await t.pumpAndSettle();
      final demo = find.text('Explore a read-only demo');
      await t.ensureVisible(demo);
      await t.pumpAndSettle();
      await t.tap(demo);
      await t.pumpAndSettle();
      expect(find.byTooltip('Hide amounts'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'Hide home amounts and browse categories in the dark sidebar layout',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 852);
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      await t.pumpWidget(const DuitSenseApp());
      await t.pumpAndSettle();
      await t.tap(find.text('Explore a read-only demo'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Hide amounts'));
      await t.pumpAndSettle();
      expect(find.text('RM 30.15'), findsNothing);
      expect(find.text('RM 125.00'), findsNothing);
      await t.tap(find.byTooltip('Show amounts'));
      await t.pumpAndSettle();
      expect(find.text('RM 30.15'), findsOneWidget);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      t.view.physicalSize = const Size(1220, 820);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Toggle sidebar'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.insights_outlined));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Food'),
        240,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Food'));
      await t.pumpAndSettle();
      expect(find.text('RM 105.00'), findsNWidgets(2));
    },
  );
}
