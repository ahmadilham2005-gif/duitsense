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
    const email = String.fromEnvironment('QA_EMAIL', defaultValue: 'qa@example.org');
    final random = Random.secure();
    final pw = 'Qa7!'+List.generate(18, (_) => random.nextInt(10)).join();
    Future<void> waitFor(Finder f, String label) async {
      for (var n=0;n<180;n++) {
        await t.pump(const Duration(milliseconds:150));
        if (f.evaluate().isNotEmpty) {
          await t.pump(const Duration(milliseconds:450));
          if (f.evaluate().isNotEmpty) return;
        }
      }
      fail('Timed out at $label');
    }
    Future<void> tap(Finder f, String label) async {
      await waitFor(f,label);
      await t.ensureVisible(f.first);
      await t.pump(const Duration(milliseconds:250));
      await t.tap(f.first);
      await t.pump();
      await t.pump(const Duration(milliseconds:450));
    }
    Future<void> press(String s) => tap(find.text(s),s);
    Finder field(int i) => find.byType(TextFormField).at(i);
    Future<void> fill(int i,String value) async {
      await t.ensureVisible(field(i));
      await t.pump();
      await t.enterText(field(i), value);
      await t.pump();
    }
    Future<void> home(int cash,int daily,int left) async {
      final screen=find.byType(DashboardScreen);
      await waitFor(screen,'Dashboard');
      final d=t.widget<DashboardScreen>(screen).data;
      expect(d.balance,cash);
      expect(d.daily,daily);
      expect(d.remaining,left);
      expect(d.trend.length,7);
      expect(find.text(rm(daily)),findsWidgets);
      debugPrint('QA PASS Home cash=$cash daily=$daily left=$left sen');
    }
    Future<void> tab(int i) => tap(find.byType(NavigationDestination).at(i),'tab $i');
    await t.pumpWidget(const DuitSenseApp());
    await press('No account? Register');
    await fill(0,'DuitSense Admin');
    await fill(1,email);
    await fill(2,pw);
    await press('Create account');
    await waitFor(find.text('Set up your allowance'),'registration');
    debugPrint('QA PASS registration');
    await fill(0,'590');
    await fill(1,'590');
    await fill(4,'100');
    await fill(5,'5');
    await tap(field(3),'payday');
    final picker=find.byType(DatePickerDialog);
    await waitFor(picker,'calendar');
    Navigator.of(t.element(picker)).pop(todayMY().add(const Duration(days:19)));
    await t.pumpAndSettle();
    await press('Save and continue');
    await home(59000,2450,2450);
    await tab(2);
    await press('Add bill');
    await fill(0,'Rent');
    await fill(1,'50');
    await press('Save');
    await home(59000,2200,2200);
    await tab(2);
    await tap(find.byTooltip('Mark paid'),'Rent payment');
    await press('Mark paid');
    await home(54000,2200,2200);
    await tab(1);
    await press('Add expense');
    await fill(0,'Food');
    await fill(1,'2');
    await press('Save');
    await home(53800,2190,1990);
    await tab(1);
    expect(t.widget<DashboardScreen>(find.byType(DashboardScreen)).data.categories.any((c)=>c['category']=='Food' && c['amount_cents']==200),isTrue);
    await tab(3);
    await waitFor(find.text('Experimental K-Means profile based on synthetic examples.'),'Insights');
    await tab(4);
    await waitFor(find.text('Cycle reminders'),'Alerts');
    await tab(0);
    await tap(find.byTooltip('Sign out'),'logout');
    await waitFor(find.text('Log in'),'login form');
    await fill(0,email);
    await fill(1,pw);
    await press('Log in');
    await home(53800,2190,1990);
    debugPrint('QA PASS logout and re-login');
  },timeout: const Timeout(Duration(minutes:5)));
}
