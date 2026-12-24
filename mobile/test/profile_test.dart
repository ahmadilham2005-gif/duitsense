import 'dart:convert';

import 'package:duitsense/main.dart';
import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/profiling/session_screen.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:duitsense/screens/profile_setup_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('Android API prefix and unexpected responses', () async {
    final api = ApiService(
      base: 'http://10.0.2.2:8000/api/v1/',
      client: MockClient((request) async {
        expect(request.url.path, '/api/v1/notifications/42/check');
        return http.Response('[]', 200);
      }),
    );
    addTearDown(api.close);
    await expectLater(api.checkAlerts(42), throwsA(isA<ApiError>()));
  });

  test('reject an API query before sending a request', () async {
    final api = ApiService(
      base: 'http://10.0.2.2:8000/api/v1?wrong',
      client: MockClient((_) async => fail('unexpected request')),
    );
    addTearDown(api.close);
    await expectLater(api.me(), throwsA(isA<ApiError>()));
  });

  testWidgets('login validates fields and toggles password visibility', (
    tester,
  ) async {
    await tester.pumpWidget(const DuitSenseApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'invalid');
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address'), findsOneWidget);
    for (final hidden in [true, false]) {
      expect(
        tester.widget<EditableText>(find.byType(EditableText).last).obscureText,
        hidden,
      );
      await tester.tap(
        find.byTooltip(hidden ? 'Show password' : 'Hide password'),
      );
      await tester.pumpAndSettle();
    }
  });

  testWidgets('read-only demo has all five tabs and exits without a session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const DuitSenseApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore a read-only demo'));
    await tester.pumpAndSettle();
    expect(find.text('RM 30.15'), findsOneWidget);
    expect(find.byTooltip('Pay cycle options'), findsNothing);
    for (final item in [
      ('Expenses', 'Food'),
      ('Bills', 'Mobile plan'),
      ('Insights', 'Balanced'),
      ('Alerts', 'Cycle reminders'),
    ]) {
      await tester.tap(
        find.byIcon(switch (item.$1) {
          'Expenses' => Icons.receipt_long_outlined,
          'Bills' => Icons.event_note_outlined,
          'Insights' => Icons.insights_outlined,
          _ => Icons.notifications_outlined,
        }),
      );
      await tester.pumpAndSettle();
      if (item.$1 == 'Insights') {
        expect(find.text('Income vs expenses'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text(item.$2),
          240,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }
      expect(find.text(item.$2), findsOneWidget);
      expect(find.text('Review email receipts'), findsNothing);
    }
    await tester.tap(find.byTooltip('Profile & settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Exit demo'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Exit demo'));
    await tester.pumpAndSettle();
    expect(find.text('Log in'), findsOneWidget);
  });

  testWidgets('cycle validation and ISO dates on save', (tester) async {
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileSetupScreen(
          onSave: (json) async {
            saved = json;
          },
          onExpired: () {},
          onLogout: () {},
        ),
      ),
    );
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '1000');
    await tester.enterText(fields.at(1), '400');
    await tester.enterText(fields.at(4), '500');
    final button = find.text('Save and continue');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.textContaining('Savings cannot'), findsOneWidget);
    await tester.enterText(fields.at(4), '50');
    await tester.ensureVisible(fields.at(3));
    await tester.tap(fields.at(3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(saved?['opening_balance'], '400');
    expect(saved?['start_date'], iso(todayMY()));
  });

  testWidgets('signed-in user can edit without creating a replacement cycle', (
    tester,
  ) async {
    final sample = sampleProfile();
    var edited = false;
    final service = ApiService(
      client: MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/auth/login')) {
          expect(req.headers['Authorization'], isNull);
          return http.Response('{"access_token":"test"}', 200);
        }
        expect(req.headers['Authorization'], 'Bearer test');
        if (path.endsWith('/settings/logout')) return http.Response('{}', 200);
        if (path.endsWith('/auth/me')) {
          return http.Response('{"display_name":"Sam"}', 200);
        }
        if (path.endsWith('/profile/cycle/9')) {
          expect(req.method, 'PUT');
          expect(jsonDecode(req.body)['opening_balance'], '400');
          edited = true;
          return http.Response('{}', 200);
        }
        expect(path, '/api/v1/insights');
        return http.Response(
          jsonEncode({
            'cycle': {
              ...sample.cycle,
              'opening_balance': 400,
              'income_amount': 300,
              'cycle_id': 9,
            },
            'forecast_inputs': sample.inputs,
            'weekly_trend': sample.trend,
            'by_category': sample.categories,
            'upcoming_bills': sample.bills,
            'forecast': null,
            'spending_type': null,
            'safe_daily_limit_cents': 3015,
            'spent_today_cents': 900,
            'spendable_cents': 30150,
          }),
          200,
        );
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(MaterialApp(home: SessionScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'sam@example.org');
    await tester.enterText(find.byType(TextFormField).last, 'password');
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Hi, Sam'), findsOneWidget);
    expect(
      find.text('Forecasting is unavailable on this server.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Pay cycle options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit pay cycle'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(edited, isTrue);
    expect(find.text('Hi, Sam'), findsOneWidget);
    await tester.tap(find.byTooltip('Profile & settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Sign out'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(await service.restore(), isFalse);
  });

  testWidgets('expired tokens are cleared rather than replaced by demo data', (
    tester,
  ) async {
    final service = ApiService(
      client: MockClient(
        (req) async => req.url.path.endsWith('/register')
            ? http.Response('{"access_token":"old"}', 201)
            : http.Response('{}', 401),
      ),
    );
    addTearDown(service.close);
    await service.authenticate('Alex', 'a@example.org', 'password');
    await tester.pumpWidget(MaterialApp(home: SessionScreen(service: service)));
    await tester.pumpAndSettle();
    expect(find.text('Please sign in again.'), findsOneWidget);
    expect(await service.restore(), isFalse);
  });

  testWidgets(
    'unreachable API offers retry and never silently shows mock balances',
    (tester) async {
      tester.view.physicalSize = const Size(480, 135);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = ApiService(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/login')) {
            return http.Response('{"access_token":"valid"}', 200);
          }
          throw http.ClientException('offline');
        }),
      );
      addTearDown(service.close);
      await service.authenticate(null, 'a@example.org', 'test-password');
      await tester.pumpWidget(
        MaterialApp(home: SessionScreen(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      expect(find.text('Read-only sample data'), findsNothing);
      expect(await service.restore(), isTrue);
    },
  );

  testWidgets('registration routes a missing cycle to setup', (tester) async {
    final service = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/register')) {
          expect(jsonDecode(req.body)['display_name'], 'Alex');
          return http.Response('{"access_token":"valid"}', 201);
        }
        if (req.url.path.endsWith('/me')) {
          return http.Response('{"display_name":"Alex"}', 200);
        }
        return http.Response('{"detail":"No active pay cycle found."}', 404);
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(MaterialApp(home: SessionScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No account? Register'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Alex');
    await tester.enterText(fields.at(1), 'a@example.org');
    await tester.enterText(fields.at(2), 'test-password');
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Set up your allowance'), findsOneWidget);
  });

  testWidgets(
    'careful, normal and excessive balances use sen and a shortfall is visible',
    (tester) async {
      final sample = sampleProfile();
      final data = Profile.fromJson({
        'cycle': sample.cycle,
        'forecast_inputs': sample.inputs,
        'weekly_trend': sample.trend,
        'by_category': sample.categories,
        'upcoming_bills': sample.bills,
        'spending_type': 'balanced',
        'safe_daily_limit_cents': 3015,
        'spent_today_cents': 900,
        'spendable_cents': 30150,
        'forecast': {
          'will_last': false,
          'confidence': 0.45,
          'projected_balance_cents': 3021,
          'scenarios': {
            'careful': {'projected_balance_cents': 9050},
            'normal': {'projected_balance_cents': 3021},
            'excessive': {'projected_balance_cents': -4120},
          },
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(data: data, name: 'Test', onLogout: () {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -290));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Possible shortfall by payday'));
      await tester.pumpAndSettle();
      for (final value in ['RM 90.50', 'RM 30.21', 'RM -41.20']) {
        expect(find.text(value), findsOneWidget);
      }
    },
  );
}
