import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Local account, expense, income, goal and simulator', (t) async {
    const base = String.fromEnvironment('TEST_LOCAL_API');
    expect(Uri.parse(base).host, anyOf('127.0.0.1', '10.0.2.2'));
    final api = ApiService(base: base);
    addTearDown(api.close);
    final now = DateTime.now().microsecondsSinceEpoch;
    await api.authenticate(
      'Preview',
      'preview$now@example.org',
      'Local-only-$now',
    );
    addTearDown(api.logout);
    final cycle = await api.saveCycle({
      'income_amount': 2000,
      'opening_balance': 1200,
      'protected_savings': 300,
      'start_date': iso(todayMY().subtract(const Duration(days: 32))),
      'next_payday': iso(todayMY().add(const Duration(days: 10))),
    });
    final key = {'cycle_id': cycle['cycle_id']};
    for (final i in [0, 1, 2, 3, 5, 6, 7, 9, 12, 14, 17, 19, 23]) {
      await api.budget('expenses', {
        ...key,
        'category': i.isEven ? 'Food' : 'Transport',
        'amount': i + 10,
        'expense_date': iso(todayMY().subtract(Duration(days: i))),
      });
    }
    await api.budget('bills', {
      ...key,
      'name': 'Internet',
      'amount': 89,
      'due_date': iso(todayMY().add(const Duration(days: 2))),
    });
    await api.finance('income', {...key, 'amount': 50, 'name': 'Allowance'});
    await api.finance('goal', {...key, 'amount': 500, 'name': 'Trip'});
    final g = (await api.insights())['goals'][0];
    await api.finance('deposit', {...key, 'amount': 125, 'goal_id': g['id']});
    final d = Profile.fromJson(await api.insights());
    expect(d.rows('goals').first['saved'], 12500);
    await t.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          data: d,
          name: 'Ammar',
          api: api,
          onLogout: () {},
          onRefresh: () {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Available to spend today'), findsOneWidget);
    for (final name in ['Balance', 'Payday', 'Today']) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }
    await t.tap(find.byIcon(Icons.insights_outlined));
    await t.pumpAndSettle();
    for (final section in ['Spending', 'Savings', 'Forecast']) {
      await t.tap(find.text(section).first);
      await t.pumpAndSettle();
    }
    await t.ensureVisible(find.byType(Slider).first);
    await t.pumpAndSettle();
    await t.drag(find.byType(Slider).first, const Offset(45, 0));
    await t.pumpAndSettle();
    expect((await api.insights())['forecast'], d.forecast);
    expect(t.takeException(), isNull);
  });
}
