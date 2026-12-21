import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/dashboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class Recorder extends ApiService {
  final calls = <Json>[];
  @override
  Future<Json> budget(String path, Json data) async {
    calls.add({'path': path, ...data});
    return {};
  }
}

void main() {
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
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);
    await tester.enterText(find.byType(TextFormField).first, 'Food');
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
