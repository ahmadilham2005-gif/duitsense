import 'dart:convert';

import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['read', 'empty', 'error']) {
    test('Petronas PNG with $mode OCR response', () async {
      const channel = MethodChannel('duitsense/receipts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'image');
        if (mode == 'error') throw PlatformException(code: 'unreadable');
        return mode == 'empty'
            ? ''
            : 'DuitSense test receipt\nMerchant: Petronas\nDate: 2026-12-24\nPayment: RM 50.00\nSynthetic test data';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var skipped = 0;
      final sources = <String>{};
      final text = await receiptBody(
        {
          'mimeType': 'multipart/mixed',
          'parts': [
            {
              'mimeType': 'text/plain',
              'body': {
                'data': base64Url.encode(
                  utf8.encode('Synthetic image receipt attached.'),
                ),
              },
            },
            {
              'mimeType': 'image/png',
              'filename': 'Petronas-test.png',
              'body': {'attachmentId': 'img', 'size': 46502},
            },
          ],
        },
        attachment: (id) async => {'data': 'AQID'},
        sources: sources,
        onImageSkipped: () => skipped++,
      );
      final row = parseReceipt('[DuitSense TEST 8] Petronas receipt\n$text');
      if (mode == 'read') {
        expect(skipped, 0);
        expect(sources.single, 'Image OCR');
        expect(row?['merchant'], 'Petronas');
        expect(row?['category'], 'Transport');
        expect(row?['amount'], '50.00');
        expect(row?['eligible'], true);
      } else {
        expect(skipped, 1);
        expect(row, isNull);
      }
    });
  }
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
    test('Read image without dropping email receipt ($mime)', () async {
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
      }, attachment: (_) async => {'data': ''});
      expect(parseReceipt(text)?['amount'], '18.50');
    });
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
  test('Inline image OCR can identify salary', () async {
    const channel = MethodChannel('duitsense/receipts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'image');
      return 'Salary credited RM500 2026-12-12';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final text = await receiptBody({
      'mimeType': 'image/jpeg',
      'body': {'data': 'AQID'},
    }, attachment: (_) async => fail('unexpected fetch'));
    expect(parseReceipt(text)?['direction'], 'income');
    expect(parseReceipt(text)?['eligible'], true);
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
