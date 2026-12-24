import 'dart:convert';

import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final date in [
    '2026-12-23',
    '23/12/2026',
    '23-12-2026',
    '23 Dec 2026',
    'December 23, 2026',
  ]) {
    test('dated Malaysian receipt $date', () {
      final row = parseReceipt(
        'Payment successful\nMerchant: Example Cafe\n$date MYR 1,250.50',
      );
      expect(row?['date'], '2026-12-23');
      expect(row?['category'], 'Food');
      expect(row?['amount'], '1250.50');
      expect(row?['eligible'], true);
    });
  }

  for (final text in [
    'Refund RM2',
    'Transfer RM2',
    'Payment failed RM2',
    'Pending payment RM2',
    'Cancelled payment RM2',
    'Payment reversed RM2',
    'Payment OTP RM2',
    'Promotion receipt RM2',
    'Payment RM2 balance RM50',
    'Payment RM0',
    'Payment -RM2',
    'Payment USD2',
    'Payment RM2 RM3',
    'Payment RM1.222',
    'Payment RM2 2026-12-22',
    'Payment',
    'Payment RM-2',
    'Bill payment RM2',
    'Transaction RM2',
  ]) {
    test('no eligible debit for $text', () {
      expect(parseReceipt('2026-12-23 $text')?['eligible'], isNot(true));
    });
  }

  for (final text in ['Income RM2', 'Credited RM2', 'Payment received RM2']) {
    test('credit can only be reviewed as income: $text', () {
      final row = parseReceipt('2026-12-23 $text');
      expect(row?['direction'], 'income');
      expect(row?['eligible'], true);
    });
  }

  test('invalid and missing dates', () {
    expect(receiptDay('31/02/2026'), isNull);
    expect(receiptDay('2026-02-29'), isNull);
    expect(parseReceipt('Receipt RM2')?['eligible'], false);
  });

  test('review field validation', () {
    for (final value in ['0.00', '-1', 'NaN', '1e3', '1.001', '']) {
      expect(validReceiptAmount(value), false);
    }
    expect(validReceiptAmount('0.01'), true);
  });

  Future<Json> unexpected(String _) => throw StateError('Unexpected fetch');
  String encode(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');

  test('nested alternatives only count the amount once', () async {
    final body = await receiptBody(
      {
        'mimeType': 'multipart/mixed',
        'parts': [
          {
            'mimeType': 'multipart/alternative',
            'parts': [
              {
                'mimeType': 'text/plain',
                'body': {'data': encode('Receipt RM2 2026-12-23')},
              },
              {
                'mimeType': 'text/html',
                'body': {'attachmentId': 'fixture'},
              },
            ],
          },
        ],
      },
      attachment: (id) async {
        expect(id, 'fixture');
        return {
          'data': encode('<script>RM99</script><p>Receipt RM2 2026-12-23</p>'),
        };
      },
    );
    expect(parseReceipt(body)?['eligible'], true);
  });

  test('empty and oversized parts do not fetch attachments', () async {
    for (final data in <Json>[
      {},
      {'size': 2000001, 'attachmentId': 'large'},
    ]) {
      expect(
        await receiptBody({
          'mimeType': 'text/plain',
          'body': data,
        }, attachment: unexpected),
        isEmpty,
      );
    }
  });
}
