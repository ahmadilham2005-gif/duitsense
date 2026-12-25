import 'dart:convert';

import 'package:duitsense/screens/receipt_screen.dart';
import 'package:duitsense/profiling/api_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class Capture extends ApiService {
  String? path;
  Json payload = {};
  @override
  Future<Json> budget(String p, Json body) async {
    path = p;
    payload = body;
    if (p == 'subscriptions/cancellation')
      return body.containsKey('bill_id')
          ? {'cancelled': true}
          : {'bill_id': 55, 'name': 'Roblox', 'next_due_date': '2027-01-16'};
    return {};
  }
}

void main() {
  const transfer =
      "Fwd: Nice! Transfer settled!\nYou've sent RM60.00 to SAMPLE PERSON on 25/11/2026, 2:29 PM (GMT+8) using your Main Account.";
  test('outgoing transfer requires a complete payment statement', () {
    for (final phrase in [
      "You've sent",
      "You\u2019ve transferred",
      "You have transferred",
      "You sent",
    ]) {
      final row = parseReceipt(
        transfer
            .replaceFirst("You've sent", phrase)
            .replaceFirst('RM60', 'MYR 60'),
      )!;
      expect(row['merchant'], 'SAMPLE PERSON');
      expect(row['direction'], 'expense');
      expect(row['eligible'], true);
    }
    for (final extra in [
      'pending',
      'failed',
      'reversed',
      'refund',
      'Incoming transfer RM60.00',
      'RM61.00',
      transfer,
    ]) {
      expect(parseReceipt('$transfer $extra')?['eligible'], isNot(true));
    }
    expect(
      parseReceipt('Transfer RM60.00 25/11/2026')?['eligible'],
      isNot(true),
    );
    expect(
      parseReceipt(
        'Transfer received from Sample RM60.00 25/11/2026',
      )?['direction'],
      'income',
    );
  });
  testWidgets('Ryt transfer posts as an expense only after confirmation', (
    t,
  ) async {
    final api = Capture();
    await t.pumpWidget(
      MaterialApp(home: ReceiptScreen(api, 7, cycleStart: '2026-12-25')),
    );
    final dynamic state = t.state(find.byType(ReceiptScreen));
    final row = parseReceipt(transfer)!..['fingerprint'] = '1' * 64;
    state.setState(() {
      state.rows.add(row);
    });
    await t.pumpAndSettle();
    final button = find.text('Confirm and save expense');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    expect(api.path, isNull);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(api.path, 'receipts');
    expect(api.payload['expense_date'], '2026-11-25');
    expect(api.payload['amount'], '60.00');
  });

  const cancellation =
      'Subscription Renewal Cancellation\nThis email confirms that your subscription has been canceled.\nSubscription Roblox Plus\nPrice RM23.90/month\nExpires on Friday, January 15, 2027';
  testWidgets(
    'Roblox cancellation requires a matching bill and confirmation, never an expense',
    (t) async {
      final api = Capture();
      await t.pumpWidget(MaterialApp(home: ReceiptScreen(api, 7)));
      final dynamic state = t.state(find.byType(ReceiptScreen));
      final row = parseReceipt(cancellation)!..['fingerprint'] = 'f' * 64;
      expect(row['merchant'], 'Roblox Plus');
      expect(row['amount'], '23.90');
      expect(row['date'], '2027-01-15');
      state.setState(() {
        state.rows.add(row);
      });
      await t.pumpAndSettle();
      expect(find.text('Confirm and save expense'), findsNothing);
      expect(api.path, isNull);
      for (final label in ['Check matching bill', 'Confirm cancellation']) {
        final button = find.text(label);
        await t.ensureVisible(button);
        await t.pumpAndSettle();
        await t.tap(button);
        await t.pumpAndSettle();
        expect(api.path, 'subscriptions/cancellation');
        expect(
          api.payload['bill_id'],
          label == 'Check matching bill' ? null : 55,
        );
      }
      expect(state.rows, isEmpty);
    },
  );
  test('pending cancellations cannot change a bill and a paid receipt stays an expense', () {
    expect(parseReceipt('$cancellation Pending')!['canCheck'], false);
    expect(
      parseReceipt(
        'Receipt from Roblox RM23.90 Paid on December 16, 2026 Roblox Plus Amount paid RM23.90',
      )!['direction'],
      'expense',
    );
  });

  test('only the payment or credit is counted, in either order', () {
    const info =
        'Available balance RM300.00\nDaily transaction limit RM5,000.00\nPIDM protection RM250,000.00';
    const date = '2026-12-23';
    expect(parseReceipt('Transaction notification\n$info\n$date'), isNull);
    for (final currency in ['RM', 'MYR']) {
      final payment = 'Payment to OpenAI ' + currency + '91.80';
      for (final text in ['$payment\n$info\n$date', '$info\n$payment\n$date']) {
        final row = parseReceipt(text)!;
        expect(row['eligible'], true, reason: row.toString());
        expect(row['merchant'], 'OpenAI');
        expect(row['direction'], 'expense');
        expect(row['amount'], '91.80');
      }
      final credit = parseReceipt(
        '$info\nPayment received ' + currency + '10.00\n$date',
      )!;
      expect(credit['direction'], 'income');
      expect(credit['amount'], '10.00');
      expect(credit['eligible'], true);
    }
  });

  testWidgets('confirm the Ryt card amount once for a historical expense', (
    t,
  ) async {
    final api = Capture();
    await t.pumpWidget(
      MaterialApp(home: ReceiptScreen(api, 7, cycleStart: '2026-12-24')),
    );
    final dynamic state = t.state(find.byType(ReceiptScreen));
    final row = parseReceipt(
      'MYR 91.80 was paid at OPENAI* CHATGPT CREDIT using your Main Account '
      'on 23/12/2026, 2:39 PM (GMT+8). Available balance RM300.00\nDaily transaction limit RM5,000.00\nPIDM protection RM250,000.00',
    )!..['fingerprint'] = 'c' * 64;
    state.setState(() {
      state.rows.add(row);
    });
    await t.pumpAndSettle();
    final button = find.text('Confirm and save expense');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    expect(api.path, isNull);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(api.path, 'receipts');
    expect(api.payload['amount'], '91.80');
    expect(api.payload['expense_date'], '2026-12-23');
    expect(find.text('Confirm and save expense'), findsNothing);
  });

  test('income distinguishes labelled balances and ambiguous payments', () {
    Json read(String body) => parseReceipt('$body\n2026-12-25')!;
    expect(
      read('Available balance RM200.00 Payment received RM10.00')['amount'],
      '10.00',
    );
    expect(
      read('Payment received RM10.00 Current balance MYR200')['eligible'],
      true,
    );
    expect(read('Payment received RM10.00 Amount RM20.00')['eligible'], false);
    expect(read('Payment received RM10.00 Amount MYR10')['eligible'], true);
    expect(read('Payment received RM250,000.00')['eligible'], true);
    expect(
      read('Payment received RM10.00 Payment received RM10.00')['eligible'],
      false,
    );
    expect(
      read(
        'Protected by PIDM up to RM250,000 per depositor. Payment received RM10.00',
      )['amount'],
      '10.00',
    );
    for (final extra in [
      'pending',
      'OTP',
      'refund',
      'Payment received RM20',
      'failed',
    ]) {
      final row = parseReceipt(
        'Payment received RM10 Amount RM10 $extra 2026-12-25',
      );
      expect(row?['eligible'], isNot(true));
    }
  });
  testWidgets('confirm only the payment, excluding PIDM coverage', (t) async {
    final api = Capture();
    await t.pumpWidget(MaterialApp(home: ReceiptScreen(api, 7)));
    final dynamic state = t.state(find.byType(ReceiptScreen));
    final row = parseReceipt(
      'Payment received RM10.00\nProtected by PIDM up to RM250,000 per depositor\n2026-12-25',
    )!..['fingerprint'] = 'd' * 64;
    state.setState(() {
      state.rows.add(row);
    });
    await t.pumpAndSettle();
    expect(find.textContaining('250000'), findsNothing);
    expect(find.textContaining('I received'), findsNothing);
    final button = find.text('Confirm and save income');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    expect(api.path, isNull);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(api.path, 'income');
    expect(api.payload['amount'], '10.00');
  });

  testWidgets(
    'older receipt posts the original date without a recurring schedule',
    (t) async {
      final api = Capture();
      await t.pumpWidget(
        MaterialApp(home: ReceiptScreen(api, 7, cycleStart: '2026-12-20')),
      );
      final dynamic state = t.state(find.byType(ReceiptScreen));
      final row = parseReceipt('Payment MYR62.90 19 Dec 2026')!
        ..['fingerprint'] = 'a' * 64;
      state.rows.add(row);
      await state.save({
        ...row,
        'recurring': {'name': 'Cinema'},
      });
      await t.pump();
      expect(api.path, 'receipts');
      expect(api.payload['expense_date'], '2026-12-19');
      expect(api.payload.containsKey('recurring'), false);
      expect(api.payload['cycle_id'], 7);
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  const day = '2026-12-24';
  for (final entry in {
    'Salary credited RM1,550.00': '1550.00',
    'Transfer received from Amir\nMYR 67.00': '67.00',
    'Deposit RM100': '100',
    'Cashback RM5': '5',
    'Incoming transfer RM30': '30',
    'You received RM50': '50',
    'Payment received RM15': '15',
    'RM15 received from Adam': '15',
    'Your account has been credited MYR100.00': '100.00',
    'DuitNow transfer received RM23': '23',
    'Wang diterima RM30': '30',
    'Payment received: RM15': '15',
    'RM100 has been credited to your account': '100',
  }.entries) {
    test('income ${entry.key.replaceAll('\n', ' ')}', () {
      final r = parseReceipt('$day\n${entry.key}');
      expect(r?['direction'], 'income');
      expect(r?['amount'], entry.value);
      expect(r?['eligible'], true);
    });
  }
  for (final e in {
    'TNB': 'Bills & Utilities',
    'ShopeeFood': 'Food & Drinks',
    'CelcomDigi': 'Bills & Utilities',
    'Spotify': 'Subscriptions',
    'Guardian': 'Health',
    'Unknown vendor': 'Other',
    'Petronas': 'Transport',
    'Uniqlo': 'Shopping',
    'GSC Cinema': 'Entertainment',
    'Bookstore': 'Education',
    'ASB': 'Savings',
  }.entries) {
    test('expense ${e.key}', () {
      final r = parseReceipt(
        'Payment receipt\nMerchant: ${e.key}\n$day\nMYR 42.25',
      );
      expect(r?['merchant'], e.key);
      expect(r?['category'], e.value);
      expect(r?['direction'], 'expense');
      expect(r?['eligible'], true);
    });
  }
  for (final s in [
    'Refund RM30',
    'Transfer RM5',
    'Transfer sent RM5',
    'Payment failed RM20',
    'Payment pending RM99',
    'Payment declined RM1',
    'OTP payment RM1',
    'Receipt USD1',
    'Transaction SGD20',
    'Payment RM0',
    'Payment RM-2',
    'Payment RM1.999',
    'Payment RM1 RM2',
    'Payment RM1 2026-12-23',
    'Salary credited RM2 balance RM30',
    'Salary not credited RM1',
    'Salary will be credited RM5',
    'Reversed payment RM30',
    'Payment due RM1',
    'Bill payment RM30',
    'Newsletter RM9',
    'Payment cancelled RM2',
    'Payment requested RM30',
    'Payment reminder RM40',
    'Payment unsuccessful RM30',
    'Payment not completed RM30',
    'Payment of RM40 was not processed',
    'Payment receipt RM20 cashback RM1',
    'Salary debited RM10',
    'Payment to merchant RM10 cashback available',
    'Your account was not debited RM40',
    'Payment invoice RM20 unpaid',
    'Salary credit pending RM30',
    'Payment RM10,00',
    'Payment RM1,23.00',
    'Payment RM2.00abc',
  ]) {
    test('block $s', () {
      expect(parseReceipt('$day\n$s')?['eligible'], isNot(true));
    });
  }
  for (final s in [
    'Payment RM20',
    'Payment RM2 31/02/2026',
    'Payment RM2 2026-13-01',
    'Payment receipt without amount',
  ]) {
    test('invalid $s', () {
      expect(parseReceipt(s)?['eligible'], isNot(true));
    });
  }
  for (final date in [
    '24/12/2026',
    '24 Dec 2026',
    'December 24, 2026',
    '24-12-2026',
  ]) {
    test('date $date', () {
      expect(receiptDay(date), day);
    });
  }
  Json body(String s) => {'data': base64Url.encode(utf8.encode(s))};
  Future<String> read(Json part) =>
      receiptBody(part, attachment: (_) async => fail('unexpected fetch'));
  test('Gmail HTML alternative', () async {
    final t = await read({
      'mimeType': 'multipart/alternative',
      'parts': [
        {'mimeType': 'text/plain', 'body': body('Payment RM40 $day')},
        {
          'mimeType': 'text/html; charset=utf-8',
          'body': body(
            '<style>RM60</style><p>Salary credited</p><p>RM40</p><p>$day</p><script>RM99</script>',
          ),
        },
      ],
    });
    expect(parseReceipt(t)?['direction'], 'income');
    expect(parseReceipt(t)?['eligible'], true);
  });
  test('oversize', () async {
    expect(
      await read({
        'mimeType': 'image/png',
        'body': {'size': 2000001, 'attachmentId': 'bad'},
      }),
      '',
    );
  });
  test('malformed base64', () async {
    await expectLater(
      read({
        'mimeType': 'text/plain',
        'body': {'data': '%%%'},
      }),
      throwsFormatException,
    );
  });
  test('nest limit', () async {
    Json p = {};
    for (var i = 0; i < 14; i++) {
      p = {
        'parts': [p],
      };
    }
    await expectLater(read(p), throwsFormatException);
  });
  for (final name in [
    'receipt.png',
    'receipt.jpg',
    'receipt.jpeg',
    'receipt.webp',
    'receipt.heic',
    'receipt.pdf',
  ]) {
    test('mock attachment $name', () async {
      const channel = MethodChannel('duitsense/receipts');
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final pdf = name.endsWith('.pdf');
      m.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, pdf ? 'pdf' : 'image');
        return 'Salary credited RM350 $day';
      });
      addTearDown(() => m.setMockMethodCallHandler(channel, null));
      final sources = <String>{};
      final text = await receiptBody(
        {
          'mimeType': 'multipart/mixed',
          'parts': [
            {
              'mimeType': 'application/octet-stream',
              'filename': name,
              'body': {'attachmentId': 'one'},
            },
          ],
        },
        sources: sources,
        attachment: (id) async {
          expect(id, 'one');
          return body('sample');
        },
      );
      expect(sources.single, pdf ? 'PDF' : 'Image OCR');
      expect(parseReceipt(text)?['eligible'], true);
    });
  }
  for (final income in [true, false]) {
    testWidgets('confirm route income=$income', (t) async {
      final api = Capture();
      await t.pumpWidget(MaterialApp(home: ReceiptScreen(api, 7)));
      final dynamic state = t.state(find.byType(ReceiptScreen));
      final row = parseReceipt(
        income
            ? 'Salary credited RM250.50\nEmployer: Test\n$day'
            : 'Payment RM25\nMerchant: TNB\n$day',
      )!;
      row['fingerprint'] = 'a' * 64;
      state.setState(() {
        state.rows.add(row);
      });
      await t.pump();
      expect(api.path, isNull);
      final label = find.text(
        income ? 'Confirm and save income' : 'Confirm and save expense',
      );
      await t.ensureVisible(label);
      await t.pumpAndSettle();
      await t.tap(label);
      await t.pump();
      expect(api.path, income ? 'income' : 'receipts');
      expect(api.payload['cycle_id'], 7);
      expect(
        api.payload['recurring'],
        income ? null : {'name': 'TNB', 'frequency': 'MONTHLY'},
      );
      expect(api.payload['fingerprint'], 'a' * 64);
      expect(
        api.payload[income ? 'payer' : 'category'],
        income ? 'Test' : 'Bills & Utilities',
      );
      expect(api.payload[income ? 'received_on' : 'expense_date'], day);
    });
  }

  testWidgets('Save expense and income consecutively then go back once', (
    t,
  ) async {
    final api = Capture();
    final session = ReceiptSession();
    var count = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<bool>(
                  builder: (_) => ReceiptScreen(
                    api,
                    7,
                    session: session,
                    onSaved: () => count++,
                  ),
                ),
              ),
              child: const Text('Flow'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Flow'));
    await t.pumpAndSettle();
    final dynamic state = t.state(find.byType(ReceiptScreen));
    final expense = parseReceipt('Payment RM25\nMerchant: TNB\n2026-12-24')!
      ..['fingerprint'] = 'a' * 64;
    final income = parseReceipt(
      'Salary credited RM50\nEmployer: Test\n2026-12-24',
    )!..['fingerprint'] = 'b' * 64;
    state.setState(() {
      state.rows.addAll([expense, income]);
    });
    await t.pump();
    for (final type in ['expense', 'income']) {
      final button = find.text('Confirm and save $type');
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.byType(ReceiptScreen), findsOneWidget);
      expect(find.text('Flow'), findsNothing);
      expect(button, findsNothing);
      expect(api.path, type == 'expense' ? 'receipts' : 'income');
      expect(state.busy, false);
    }
    expect(count, 2);
    expect(session.saved, {'a' * 64, 'b' * 64});
    await state.save(expense);
    expect(count, 2);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Flow'), findsOneWidget);
    session.clear();
    expect(session.saved, isEmpty);
  });
}
