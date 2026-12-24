import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final platform in TargetPlatform.values) {
    testWidgets('Shared financial panels on $platform', (t) async {
      final wide = [
        TargetPlatform.macOS,
        TargetPlatform.linux,
        TargetPlatform.windows,
      ].contains(platform);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = wide ? const Size(1250, 840) : const Size(320, 740);
      addTearDown(t.view.reset);
      final sample = sampleProfile();
      final path = [
        for (int i = 0; i < 10; i++)
          {
            'date': iso(todayMY().add(Duration(days: i))),
            'spend_cents': 500,
            'balance_cents': 40000 - 500 * (i + 1),
            'bill_cents': 0,
          },
      ];
      final p = Profile.fromJson({
        ...sample.raw,
        'routine': [
          for (int i = 21; i > 0; i--)
            {
              'day': iso(todayMY().subtract(Duration(days: i))),
              'amount': i * 100,
            },
        ],
        'today_allowance_cents': 3000,
        'remaining_today_cents': 2100,
        'months': [
          {'month': '2026-11', 'income': 200, 'expenses': 400},
          {'month': '2026-12', 'income': 0, 'expenses': 0},
        ],
        'goals': [
          {'name': 'Travel', 'saved': 0, 'target': 5000},
        ],
        'forecast': {
          'risk_level': 'on_track',
          'will_last': true,
          'projected_balance_cents': 35000,
          'daily_projection': path,
          'category_projection': {'Food': 5000},
          'confidence': .8,
          'projected_surplus_cents': 5000,
          'scenarios': {
            for (final name in ['careful', 'normal', 'excessive'])
              name: {
                'daily_projection': path,
                'daily_spend_cents': 500,
                'projected_balance_cents': 35000,
              },
          },
        },
      });
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform, brightness: Brightness.dark),
          home: MediaQuery(
            data: MediaQueryData(
              size: t.view.physicalSize,
              textScaler: TextScaler.linear(wide ? 1 : 1.45),
              disableAnimations: true,
            ),
            child: DashboardScreen(data: p, name: 'Test', onLogout: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('RM 21.00'), findsOneWidget);
      await t.tap(find.text('Balance'));
      await t.pumpAndSettle();
      expect(find.text('RM 400.00'), findsOneWidget);
      await t.tap(find.byIcon(Icons.insights_outlined));
      await t.pumpAndSettle();
      expect(find.text('Income vs expenses'), findsOneWidget);
      for (final (name, heading) in [
        ('Spending', 'Spending calendar'),
        ('Savings', 'Savings growth'),
        ('Forecast', 'Simulated balance'),
      ]) {
        await t.tap(find.text(name).first);
        await t.pumpAndSettle();
        expect(find.text(heading), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    });
  }
}
