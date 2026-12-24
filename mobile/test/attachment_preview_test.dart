import 'dart:convert';

import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (mime, filename) in [
    ('image/png', 'logo.PNG'),
    ('image/x-png', 'logo.png'),
    ('image/jpeg', 'receipt.jpg'),
    ('image/jpg', 'receipt.jpg'),
    ('image/webp', 'receipt.webp'),
    ('image/gif', 'logo.gif'),
    ('application/octet-stream', 'receipt.JPEG'),
    ('', 'receipt.webp'),
  ]) {
    test(
      'Skip image before fetching, preserve email receipt ($mime)',
      () async {
        final text = await receiptBody({
          'mimeType': 'multipart/mixed',
          'parts': [
            {
              'mimeType': mime,
              'filename': filename,
              'body': {'attachmentId': 'ignored'},
            },
            {
              'mimeType': 'text/plain',
              'body': {
                'data': base64Url.encode(
                  utf8.encode('Payment: RM18.50 2026-12-24'),
                ),
              },
            },
          ],
        }, attachment: (_) async => fail('Image should not be downloaded'));
        expect(parseReceipt(text)?['amount'], '18.50');
      },
    );
  }
  const sample =
      'DuitSense test receipt\nMerchant: Test Shop\nDate: 2026-01-01\nPayment: RM45.00';
  test('Android PDF extraction and merchant selection', () async {
    const channel = MethodChannel('duitsense/receipts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pdf');
      expect(call.arguments, [1, 2, 3]);
      return sample;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final sources = <String>{};
    final text = await receiptBody(
      {
        'mimeType': 'multipart/mixed',
        'parts': [
          {
            'mimeType': 'text/plain',
            'body': {
              'data': base64Url.encode(
                utf8.encode(
                  'Synthetic online shop receipt attached. No real payment.',
                ),
              ),
            },
          },
          {
            'mimeType': 'application/pdf',
            'body': {'attachmentId': 'fixture'},
          },
        ],
      },
      sources: sources,
      attachment: (id) async => {'data': 'AQID'},
    );
    final row = parseReceipt(text)!;
    expect(row['merchant'], 'Test Shop');
    expect(row['eligible'], true);
    expect(row['amount'], '45.00');
    expect(sources.single, 'PDF');
  });
  test('Inline image-only email does not trigger native extraction', () async {
    final text = await receiptBody({
      'mimeType': 'image/jpeg',
      'body': {'data': 'AQID'},
    }, attachment: (_) async => fail('unexpected fetch'));
    expect(text, isEmpty);
    expect(parseReceipt(text), isNull);
  });
  testWidgets('preview edits do not save until confirmation', (tester) async {
    final row = parseReceipt(sample)!..['fingerprint'] = 'original';
    final saved = <Map>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptPreview(
            key: const ValueKey('receipt'),
            row: row,
            busy: false,
            save: (r) async {
              saved.add(r);
            },
          ),
        ),
      ),
    );
    expect(find.text('RM 45.00'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.text('Edit details'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '42.00');
    await tester.tap(find.text('Review changes'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.text('RM 42.00'), findsOneWidget);
    await tester.tap(find.text('Confirm and save expense'));
    expect(saved.single['amount'], '42.00');
    expect(saved.single['fingerprint'], 'original');
  });
}
