import 'package:duitsense/preferences.dart';
import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:duitsense/screens/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAccount extends ApiService {
  Json? saved;
  @override
  Future<Json> preferences(int id) async => {'bills': true, 'limit': true};
  @override
  Future<Json> updatePreferences(int id, Json values) async {
    saved = values;
    return {};
  }

  @override
  Future<Json> updateProfile(Json data) async {
    saved = Map.of(data);
    return {};
  }
}

void main() {
  test('Short projections reserve only unpaid bills before the boundary', () {
    final sample = sampleProfile();
    final data = Profile.fromJson({
      'cycle': sample.cycle,
      'forecast_inputs': sample.inputs,
      'weekly_trend': sample.trend,
      'by_category': sample.categories,
      'upcoming_bills': [
        for (final offset in [1, 7])
          {
            'amount_cents': 500,
            'due_date': iso(todayMY().add(Duration(days: offset))),
          },
      ],
      'safe_daily_limit_cents': 0,
      'spent_today_cents': 0,
      'spendable_cents': 0,
      'forecast': {
        'scenarios': {
          'normal': {
            'daily_spend_cents': 100,
            'projected_balance_cents': 38000,
          },
        },
      },
    });
    expect(data.projection(7, 'normal')!['projected_balance_cents'], 38800);
    expect(data.projection(90, 'normal')!['period'], 10);
  });

  testWidgets('Master switch preserves bill reminders on a small phone', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 720);
    addTearDown(t.view.reset);
    final api = FakeAccount();
    addTearDown(api.close);
    await t.pumpWidget(
      MaterialApp(
        home: Settings(
          DashboardScreen(
            api: api,
            userId: 9,
            onRefresh: () {},
            name: 'Test',
            account: const {'email': 'test@example.org'},
            data: sampleProfile(),
            onLogout: () {},
          ),
        ),
      ),
    );
    await t.ensureVisible(find.text('Notifications & quiet hours'));
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications & quiet hours'));
    await t.pumpAndSettle();
    await t.tap(find.text('Enable alerts'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(api.saved?['enabled'], false);
    expect(api.saved?['bills'], true);
  });

  testWidgets(
    'Avatar opens settings and display choices survive account changes',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      await display.load(9);
      await t.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            data: sampleProfile(),
            name: 'Test User',
            onLogout: () {},
          ),
        ),
      );
      await t.tap(find.byTooltip('Profile & settings'));
      await t.pumpAndSettle();
      await t.tap(find.text('Hide amounts'));
      await t.pumpAndSettle();
      await t.tap(find.text('Appearance'));
      await t.pumpAndSettle();
      await t.tap(find.text('Dark'));
      await t.pumpAndSettle();
      expect(display.mode, ThemeMode.dark);
      await display.load(10);
      expect(display.hidden, isFalse);
      expect(display.mode, ThemeMode.system);
      await display.load(9);
      expect(display.hidden, isTrue);
      expect(display.mode, ThemeMode.dark);
      await display.load(null);
      await t.pumpAndSettle();
    },
  );
  testWidgets('Profile requires current password and omits blank replacement', (
    t,
  ) async {
    final api = FakeAccount();
    addTearDown(api.close);
    await t.pumpWidget(
      MaterialApp(
        home: Settings(
          DashboardScreen(
            api: api,
            userId: 9,
            onRefresh: () {},
            name: 'Sam Lee',
            account: const {
              'display_name': 'Sam Lee',
              'email': 'sam@example.org',
            },
            data: sampleProfile(),
            onLogout: () {},
          ),
        ),
      ),
    );
    await t.tap(find.text('Edit profile & password'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, 'Taylor');
    await t.ensureVisible(find.text('Save changes'));
    await t.tap(find.text('Save changes'));
    await t.pumpAndSettle();
    expect(api.saved, isNull);
    expect(find.text('Required'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).last, 'test-password');
    await t.ensureVisible(find.text('Save changes'));
    await t.tap(find.text('Save changes'));
    await t.pumpAndSettle();
    expect(api.saved?['display_name'], 'Taylor');
    expect(api.saved!.containsKey('new_password'), isFalse);
  });
}
