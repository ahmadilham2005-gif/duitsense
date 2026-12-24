import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class Recorder extends ApiService {
  final calls = <Json>[];

  @override
  Future<Json> checkAlerts(int id) async {
    calls.add({'check': id});
    return {};
  }

  @override
  Future<List<Json>> history(int id) async => [
    {
      'message': 'Limit warning',
      'priority': 'urgent',
      'sent_at': '2026-12-23T17:00:00Z',
    },
  ];
  @override
  Future<Json> budget(String path, Json data) async {
    calls.add({'path': path, ...data});
    return {};
  }
}

void main() {
  testWidgets(
    'receipt review opens without signing in or saving automatically',
    (tester) async {
      var refreshed = 0;
      var loggedOut = 0;
      final api = Recorder();
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            api: api,
            userId: 42,
            data: sampleProfile(),
            name: 'Test',
            onRefresh: () => refreshed++,
            onLogout: () => loggedOut++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review email receipts'));
      await tester.pumpAndSettle();
      expect(find.text('Review receipts'), findsOneWidget);
      expect(find.text('Connect test Gmail'), findsOneWidget);
      expect(api.calls.where((call) => call.containsKey('path')), isEmpty);
      // Simulate receipt route results without connecting a mailbox.
      for (final result in <bool?>[null, true, false]) {
        Navigator.pop<bool>(
          tester.element(find.text('Review receipts')),
          result,
        );
        await tester.pumpAndSettle();
        expect(refreshed, result == null ? 0 : 1);
        expect(loggedOut, result == false ? 1 : 0);
        if (result != false) {
          await tester.tap(find.text('Review email receipts'));
          await tester.pumpAndSettle();
        }
      }
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  testWidgets(
    'signed-in dashboard checks alerts and shows dated history in MYT',
    (tester) async {
      final api = Recorder();
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            api: api,
            userId: 42,
            data: sampleProfile(),
            name: 'Test',
            onLogout: () {},
            onRefresh: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.calls.single['check'], 42);
      await tester.tap(find.text('Alerts'));
      await tester.pumpAndSettle();
      expect(find.text('Limit warning'), findsOneWidget);
      expect(find.text('24 Dec 2026'), findsOneWidget);
      expect(find.byTooltip('Notification settings'), findsOneWidget);
    },
  );

  testWidgets('expense validation, authenticated save and refresh', (
    tester,
  ) async {
    final api = Recorder();
    addTearDown(api.close);
    var refreshed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          api: api,
          data: sampleProfile(),
          name: 'Test',
          onLogout: () {},
          onRefresh: () {
            refreshed = true;
          },
        ),
      ),
    );
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    expect(find.text('Review email receipts'), findsOneWidget);
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Category'),
      'Food',
    );
    await tester.enterText(find.byType(TextFormField).last, '3.25');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.calls.single, {
      'path': 'expenses',
      'cycle_id': 0,
      'category': 'Food',
      'amount': '3.25',
      'expense_date': iso(todayMY()),
    });
    expect(refreshed, isTrue);
  });
}
