import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Merchant model and incoming transfer review', () {
    expect(
      parseReceipt('Receipt Merchant: TNB\nRM30 2026-12-13')?['category'],
      'Bills & Utilities',
    );
    expect(
      parseReceipt(
        'Receipt Merchant: ShopeeFood\nRM30 2026-12-13',
      )?['category'],
      'Food & Drinks',
    );
    final credit = parseReceipt('Transfer received from Ali\nRM20 2026-12-13')!;
    expect(credit['direction'], 'income');
    expect(credit['eligible'], true);
    expect(
      parseReceipt('Salary credited RM20 RM50 2026-12-13')?['eligible'],
      false,
    );
  });
  test('bank receipt requires visible confirmation fields', () {
    expect(
      parseReceipt('Payment receipt\nMerchant: Test Cafe\n2026-12-13 RM12.50'),
      {
        'merchant': 'Test Cafe',
        'date': '2026-12-13',
        'amount': '12.50',
        'currency': 'RM',
        'direction': 'expense',
        'category': 'Food',
        'eligible': true,
      },
    );
  });
  test('wallet HTML and plain text extracted from a shop receipt', () {
    final receipt = parseReceipt(
      receiptHtml(
        '<p>Payment</p><p>Merchant: Test Bus</p><p>2026-12-14 MYR 3.00</p>',
      ),
    );
    expect(receipt?['merchant'], 'Test Bus');
    expect(receipt?['category'], 'Transport');
    expect(
      parseReceipt(
        'Receipt\nMerchant: Test Shop\n2026-12-15 RM45',
      )?['category'],
      'Shopping',
    );
  });
  test(
    'non-receipts, ambiguous totals and credits are never debit candidates',
    () {
      expect(parseReceipt('Newsletter RM10 sale'), isNull);
      for (final text in [
        'Refund RM45',
        'Salary credited RM500 pending',
        'Transfer RM50',
        'Payment USD10',
        'Receipt RM1 RM2',
      ]) {
        expect(parseReceipt('2026-12-15 $text')?['eligible'], false);
      }
    },
  );
}
