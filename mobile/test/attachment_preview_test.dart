import 'dart:convert';

import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Gmail generic PNG attachment with spaced OCR currency', () async {
    const channel = MethodChannel('duitsense/receipts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'image');
      return 'PAYMENT RECEIPT\nMerchant: Sample Cafe\nDate: 2026-12-24\nPayment: R M18.50';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final scan = ImageScan();
    final text = await receiptBody(
      {
        'mimeType': 'application/octet-stream',
        'filename': 'ocr-test.PNG',
        'body': {'attachmentId': 'test'},
      },
      scan: scan,
      attachment: (_) async => {'data': 'AQID'},
    );
    expect(scan.recognized, 1);
    expect(parseReceipt(text)?['amount'], '18.50');
    expect(parseReceipt(text)?['eligible'], true);
  });
  const sample =
      'DuitSense test receipt\nMerchant: Test Shop\nDate: 2026-01-01\nPayment: RM45.00';
  for (final type in [
    'application/pdf',
    'image/png',
    'image/jpeg',
    'image/webp',
  ]) {
    test('Android $type extraction and merchant selection', () async {
      const channel = MethodChannel('duitsense/receipts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, type == 'application/pdf' ? 'pdf' : 'image');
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
              'mimeType': type,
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
      expect(sources.single, type == 'application/pdf' ? 'PDF' : 'Image OCR');
    });
  }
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
