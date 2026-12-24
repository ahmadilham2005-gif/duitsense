import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:duitsense/local_receipts/phone_receipts.dart';
import 'package:image/image.dart' as img;

import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/budget_dialog.dart';
import 'package:material_ui/material_ui.dart';

class RetryApi extends ApiService {
  final calls = <Json>[];
  @override
  Future<Json> budget(String path, Json data) async {
    calls.add({...data});
    if (calls.length == 1) throw const ApiError('Timed out');
    return {'expense_id': 1};
  }
}

void main() {
  testWidgets(
    'attachment is optional and retries reuse the financial request',
    (tester) async {
      final api = RetryApi();
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => BudgetDialog(
                    api: api,
                    profile: sampleProfile(),
                    bill: false,
                    userId: 9,
                  ),
                ),
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(find.text('Attach receipt (optional)'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category'),
        'Food',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount (RM)'),
        '3.25',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(api.calls.length, 2);
      expect(api.calls.last, api.calls.first);
      expect(
        api.calls.first.keys,
        unorderedEquals([
          'amount',
          'category',
          'expense_date',
          'cycle_id',
          'request_id',
        ]),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  test('receipt persistence, failed replacement, recovery, isolation and duplicates', () async {
    final folder = await Directory.systemTemp.createTemp();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(receiptChannel, null);
      await folder.delete(recursive: true);
    });
    // Stand in for the platform channel using opaque handles, not real encryption.
    final handles = <String, Uint8List>{};
    var free = 100000000;
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      if (call.method == 'free') return free;
      final args = call.arguments;
      if (call.method == 'derive') return utf8.encode(args['password']);
      final raw = args['data'] as Uint8List;
      String handle(Uint8List v) => jsonEncode([args['aad'], args['key'], v]);
      if (call.method == 'seal') {
        final opaque = randomBytes(raw.length + 28);
        handles[handle(opaque)] = raw;
        return opaque;
      }
      return handles[handle(raw)];
    });
    final key = randomBytes(32);
    final db = PhoneReceipts(folder, 'one', key);
    final jpeg = img.encodeJpg(img.Image(width: 10, height: 12));
    final row = await db.put({'expense_id': 4, 'merchant': 'Bus'}, jpeg);
    final reopened = PhoneReceipts(folder, 'one', key);
    expect((await reopened.records()).single.expense, 4);
    expect(await reopened.image(row), jpeg);
    free = 0;
    await expectLater(
      db.put({}, jpeg, id: row.id),
      throwsA(isA<ReceiptError>()),
    );
    expect(await db.image(row), jpeg);
    free = 100000000;
    const secret = 'long passphrase';
    final backup = await db.export([row], secret);
    await db.remove(row);
    final fresh = PhoneReceipts(folder, 'one', randomBytes(32));
    await expectLater(
      fresh.restore(backup, 'incorrect secret'),
      throwsFormatException,
    );
    await expectLater(
      PhoneReceipts(folder, 'two', key).restore(backup, secret),
      throwsFormatException,
    );
    expect(await fresh.restore(backup, secret), 1);
    expect(await fresh.restore(backup, secret), 0);
    expect(await fresh.image((await fresh.records()).single), jpeg);
    final file = await folder.list().single as File;
    await file.writeAsBytes([1]);
    expect(await fresh.records(), isEmpty);
    expect(fresh.unreadable, 1);
    expect(await file.exists(), true);
  });
}
