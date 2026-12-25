import 'dart:math';

import 'package:integration_test/integration_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:duitsense/main.dart' show DuitSenseApp;
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('DuitSense local Android journey', (t) async {
    expect(
      const String.fromEnvironment('DUITSENSE_API_URL'),
      'http://10.0.2.2:18080/api/v1',
      reason: 'Use the disposable Android QA runner',
    );
    const email = String.fromEnvironment(
      'QA_EMAIL',
      defaultValue: 'qa@example.org',
    );
    final random = Random.secure();
    final pw = 'Qa7!${List.generate(18, (_) => random.nextInt(10)).join()}';
    Future<void> waitFor(Finder f, String label) async {
      for (var n = 0; n < 180; n++) {
        await t.pump(const Duration(milliseconds: 150));
        if (label == 'registration') {
          for (final hint in [
            'Cannot reach DuitSense',
            'Request timed out',
            'This email is already registered',
            'Check the values you entered',
            'Could not load DuitSense',
            'Could not open your profile',
          ]) {
            if (find.textContaining(hint).evaluate().isNotEmpty) {
              fail('Registration failed: $hint');
            }
          }
        }
        if (f.evaluate().isNotEmpty) {
          await t.pump(const Duration(milliseconds: 450));
          if (f.evaluate().isNotEmpty) return;
        }
      }
      fail('Timed out at $label');
    }

    Future<void> tap(Finder f, String label) async {
      await waitFor(f, label);
      await t.ensureVisible(f.first);
      await t.pump(const Duration(milliseconds: 250));
      await t.tap(f.first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
    }

    Future<void> press(String s) => tap(find.text(s), s);
    Finder field(int i) => find.byType(TextFormField).at(i);
    Future<void> fill(int i, String value) async {
      await t.ensureVisible(field(i));
      await t.pump();
      await t.enterText(field(i), value);
      await t.pump();
    }

    Future<void> home(int cash, int daily, int left) async {
      final screen = find.byType(DashboardScreen);
      // A fast refresh may preserve the current tab, and a slow one may
      // still have the previous profile while the dialog is dismissing.
      for (var attempt = 0; attempt < 150; attempt++) {
        await t.pump(const Duration(milliseconds: 150));
        if (screen.evaluate().length != 1) continue;
        final current = t.widget<DashboardScreen>(screen).data;
        if (current.balance == cash &&
            current.daily == daily &&
            current.remaining == left) {
          break;
        }
      }
      await waitFor(screen, 'Dashboard after update');
      final d = t.widget<DashboardScreen>(screen).data;
      expect(d.modern, isTrue);
      expect(d.balance, cash);
      expect(d.daily, daily);
      expect(d.remaining, left);
      expect(d.trend.length, 7);
      final bar = find.byType(NavigationBar);
      await waitFor(bar, 'bottom navigation');
      final selected = t.widget<NavigationBar>(bar).selectedIndex;
      debugPrint(
        'QA model cash=$cash daily=$daily left=$left sen, tab=$selected',
      );
      if (selected != 0) {
        await tap(find.byType(NavigationDestination).first, 'Home');
      }
      expect(t.widget<NavigationBar>(bar).selectedIndex, 0);
      await waitFor(
        find.text('Available to spend today'),
        'Home remaining allowance heading',
      );
      final amount = find.descendant(
        of: find.byType(FittedBox),
        matching: find.text(rm(left)),
      );
      await waitFor(amount, 'Home remaining allowance ${rm(left)}');
      expect(amount, findsWidgets);
      debugPrint('QA PASS Home cash=$cash daily=$daily left=$left sen');
    }

    Future<void> tab(String label) => tap(
      find.byWidgetPredicate(
        (widget) => widget is NavigationDestination && widget.label == label,
      ),
      label,
    );
    await t.pumpWidget(const DuitSenseApp());
    await press('No account? Register');
    await fill(0, 'DuitSense Admin');
    await fill(1, email);
    await fill(2, pw);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await press('Create account');
    await waitFor(find.text('Set up your allowance'), 'registration');
    debugPrint('QA PASS registration');
    await fill(0, '590');
    await fill(1, '590');
    await fill(4, '100');
    await fill(5, '5');
    await tap(field(3), 'payday');
    final picker = find.byType(DatePickerDialog);
    await waitFor(picker, 'calendar');
    Navigator.of(t.element(picker))
        .pop(todayMY().add(const Duration(days: 19)));
    await t.pumpAndSettle();
    await press('Save and continue');
    await home(59000, 2450, 2450);
    await press('Balance');
    await waitFor(find.text('Current balance'), 'Balance card');
    await press('Payday');
    await waitFor(find.text('Expected payday balance'), 'Payday card');
    await press('Today');
    await tab('Bills');
    await press('Add bill');
    await fill(0, 'Rent');
    await fill(1, '50');
    await press('Save');
    await home(59000, 2200, 2200);
    await tab('Bills');
    await tap(find.byTooltip('Mark paid'), 'Rent payment');
    await press('Mark paid');
    await home(54000, 2200, 2200);
    await tab('Flow');
    await press('Add expense');
    await fill(1, 'Food');
    await fill(2, '2');
    await press('Save');
    await home(53800, 2190, 2000);
    await press('Available to spend today');
    await waitFor(find.text('Daily limit from now'), 'daily limit details');
    expect(find.text(rm(2190)), findsWidgets);
    Navigator.of(t.element(find.text('Daily limit from now'))).pop();
    await t.pumpAndSettle();
    await tab('Flow');
    expect(
      t
          .widget<DashboardScreen>(find.byType(DashboardScreen))
          .data
          .categories
          .any((c) => c['category'] == 'Food' && c['amount_cents'] == 200),
      isTrue,
    );
    await tab('Insights');
    await waitFor(find.text('Spending'), 'Insights');
    await tap(find.byTooltip('Alerts'), 'Alerts');
    await waitFor(find.text('Cycle reminders'), 'Alerts');
    await tab('Home');
    await tab('Profile');
    await t.scrollUntilVisible(
      find.text('Sign out'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await press('Sign out');
    await waitFor(find.text('Log in'), 'login form');
    await fill(0, email);
    await fill(1, pw);
    await press('Log in');
    await home(53800, 2190, 2000);
    debugPrint('QA PASS logout and re-login');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(const DuitSenseApp());
    await home(53800, 2190, 2000);
    debugPrint('QA PASS session restoration after widget restart');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
