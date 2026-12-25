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
  for (final status in ['missing', 'empty', 'available']) {
    testWidgets(
      'Bills shows saved expense section when candidates are $status',
      (t) async {
        final api = Recorder();
        addTearDown(api.close);
        final profile = sampleProfile();
        if (status != 'missing') {
          profile.raw['bill_candidates'] = [
            if (status == 'available')
              {
                'merchant': 'Spotify',
                'date': '2026-12-24',
                'expense_id': 1,
                'amount_cents': 1590,
              },
          ];
        }
        await t.pumpWidget(
          MaterialApp(
            home: DashboardScreen(
              api: api,
              data: profile,
              name: 'Test',
              onLogout: () {},
              onRefresh: () {},
            ),
          ),
        );
        await t.tap(find.text('Bills'));
        await t.pumpAndSettle();
        expect(find.text('Track a saved expense'), findsOneWidget);
        if (status == 'missing') {
          expect(find.textContaining('Restart the updated'), findsOneWidget);
        }
        if (status == 'empty') {
          expect(find.textContaining('No unlinked'), findsOneWidget);
        }
        if (status == 'available') {
          expect(find.byTooltip('Track as recurring'), findsOneWidget);
        }
      },
    );
  }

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
      final destinations = tester.widgetList<NavigationDestination>(
        find.byType(NavigationDestination),
      );
      expect(destinations.map((item) => item.label).take(4), [
        'Home',
        'Insights',
        'Flow',
        'Bills',
      ]);
      await tester.tap(find.text('Flow'));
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
    await tester.tap(find.text('Flow'));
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

  for (final oneOff in [false, true]) {
    testWidgets('subscription saving with one-off = $oneOff', (t) async {
      final api = Recorder();
      addTearDown(api.close);
      await t.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            api: api,
            data: sampleProfile(),
            name: 'Test',
            onLogout: () {},
            onRefresh: () {},
          ),
        ),
      );
      await t.tap(find.text('Flow'));
      await t.pumpAndSettle();
      await t.tap(find.text('Add expense'));
      await t.pumpAndSettle();
      await t.enterText(
        find.widgetWithText(TextFormField, 'Merchant (optional)'),
        'Spotify',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, 'Amount (RM)'),
        '15.90',
      );
      await t.enterText(
        find.widgetWithText(TextFormField, 'Category'),
        'Subscription',
      );
      await t.pumpAndSettle();
      expect(find.text('Recurring bill'), findsOneWidget);
      if (oneOff) {
        final menu = find.byType(DropdownButton<String>);
        await t.ensureVisible(menu);
        await t.pumpAndSettle();
        await t.tap(menu);
        await t.pumpAndSettle();
        await t.tap(find.text('One-off only').last);
        await t.pumpAndSettle();
      }
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(
        api.calls.single['recurring'],
        oneOff ? null : {'name': 'Spotify', 'frequency': 'MONTHLY'},
      );
    });
  }
}
