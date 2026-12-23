import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/push_service.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('ignore alerts after logout, account switch or missing recipient', () {
    const message = RemoteMessage(data: {'user_id': '42'});
    expect(PushService.matchesAccount(42, 42, message), isTrue);
    expect(PushService.matchesAccount(null, 42, message), isFalse);
    expect(PushService.matchesAccount(43, 42, message), isFalse);
    expect(PushService.matchesAccount(43, 43, message), isFalse);
    expect(PushService.matchesAccount(42, 42, const RemoteMessage()), isFalse);
  });

  testWidgets('small Android Home renders rent and food limit sequence', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sample = sampleProfile();
    for (final (cash, rent, limit, label) in [
      (59000, 5000, 2200, 'RM 22.00'),
      (54000, 0, 2200, 'RM 22.00'),
      (53800, 0, 2190, 'RM 21.90'),
    ]) {
      final profile = Profile.fromJson({
        'cycle': {
          ...sample.cycle,
          'next_payday': iso(todayMY().add(const Duration(days: 19))),
          'protected_savings': 100,
          'buffer_pct': 5,
        },
        'forecast_inputs': {
          ...sample.inputs,
          'days_remaining': 19,
          'current_balance_cents': cash,
          'upcoming_bills_cents': rent,
          'protected_savings_cents': 10000,
        },
        'safe_daily_limit_cents': limit,
        'spent_today_cents': 59000 - cash,
        'spendable_cents': limit * 19,
        'weekly_trend': sample.trend,
        'by_category': [],
        'upcoming_bills': [],
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.android,
            brightness: Brightness.dark,
          ),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(1.5),
            ),
            child: DashboardScreen(
              data: profile,
              name: 'Test',
              onLogout: () {},
              onRefresh: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
