import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Ryt search keeps the filter when paging and resets for a full scan',
    () {
      final first = receiptQuery(true, null);
      expect(first['q'], contains('rytbank.my'));
      expect(first.containsKey('pageToken'), false);
      expect(receiptQuery(true, 'next'), {...first, 'pageToken': 'next'});
      expect(receiptQuery(false, null)['q'], contains('invoice'));
    },
  );
  test('review explains the specific reason', () {
    expect(
      parseReceipt('Income RM10 25 Dec 2026 pending')!['reason'],
      contains('pending'),
    );
    expect(
      parseReceipt('Receipt MYR8.90 MYR12 19 Dec 2026')!['reason'],
      contains('2 amounts'),
    );
    expect(
      parseReceipt('Transaction RM8.90 19 Dec 2026')!['reason'],
      contains('completed payment'),
    );
  });
  test('forwarded Ryt completed card payment with CREDIT in descriptor', () {
    const msg =
        'Fwd: Card payment completed! Received 25 Dec 2026\nRM91.80 was paid at OPENAI* CHATGPT CREDIT\nusing your Main Account on 23/12/2026, 2:39 PM (GMT+8).';
    final row = parseReceipt(msg)!;
    expect(row['merchant'], 'OPENAI* CHATGPT CREDIT');
    expect(row['date'], '2026-12-23');
    expect(row['amount'], '91.80');
    expect(row['direction'], 'expense');
    expect(row['eligible'], true);
    final line = msg.split('\n').skip(1).join(' ');
    expect(parseReceipt('$msg $line')!['eligible'], true);
    expect(
      parseReceipt('$msg ${line.replaceFirst("2:39", "2:40")}')!['eligible'],
      false,
    );
    expect(
      parseReceipt(msg.replaceFirst('91.80', '91.\n80'))!['eligible'],
      true,
    );
    for (final header in [
      'Fwd: Card payment completed! RM91.80',
      'Subject: MYR 91.80\nPayment amount RM91.8',
    ]) {
      final repeated = parseReceipt('$header\n$msg')!;
      expect(repeated['eligible'], true);
      expect(repeated['amount'], '91.80');
      expect(repeated['merchant'], row['merchant']);
    }
    for (final unsafe in [
      msg.replaceFirst('OPENAI* CHATGPT CREDIT', 'Another Merchant'),
      msg.replaceFirst('2:39 PM', '3:21 PM'),
      'You paid RM91.80 to Example on 23/12/2026',
      'RM91.81',
      'Payment failed',
      'Refund issued',
      'pending',
      'reversed',
      msg,
      'RM10',
    ]) {
      expect(parseReceipt('$msg $unsafe')!['eligible'], false);
    }
    expect(parseReceipt(msg.replaceFirst('RM91', '-RM91'))!['eligible'], false);
  });

  test('Gmail heading, hidden preview, and repeated Grab merchant', () {
    final row = parseReceipt(
      receiptHtml('''<div style="display:none">Payment summary</div>
    <p>You made a payment to Sample</p><p>You made a payment to Sample</p>
    <div>11 Dec 2026 Payment summary Order amount RM50.00 Offer applied -RM0.00</div>
    <table><tr><th>Total (MYR)</th><td>RM50.00</td></tr></table>
    Payment to Sample Payment method GrabPay'''),
    )!;
    expect(row['eligible'], true, reason: row.toString());
    expect(row['amount'], '50.00');
    expect(
      parseReceipt(
        'You made a payment to Example Payment summary Total (MYR50.00) 11 Dec 2026',
      )!['eligible'],
      false,
    );
  });
  test('Apple support links, tax reconciliation and real refunds', () {
    const invoice =
        'Invoice Apple Account Invoice Date 3 Dec 2026 Billed to App Store RM0.90 Subtotal RM0.83 SST (8%) RM0.07';
    expect(parseReceipt('$invoice Request a refund')!['eligible'], true);
    expect(parseReceipt('$invoice Refund issued')!['eligible'], false);
    expect(
      parseReceipt(invoice.replaceFirst('0.83', '0.84'))!['eligible'],
      false,
    );
    expect(
      parseReceipt('$invoice Total RM1.20 Amount paid RM0.90')!['eligible'],
      false,
    );
    const cloud =
        'Invoice 8 December 2026 Apple Account iCloud Monthly RM11.90 Renews 8 January 2027 RM0.88 Billing and Payment Subtotal RM11.02 SST charged at 8% RM0.88 Cancellation policy';
    expect(parseReceipt(cloud)!['eligible'], true);
    expect(parseReceipt('$cloud Payment failed')!['eligible'], false);
    expect(parseReceipt('$cloud Payment in USD10')!['eligible'], false);
    expect(parseReceipt('Transfer RM91.80 23 Dec 2026')!['eligible'], false);
  });

  for (final (message, merchant, amount, day) in [
    (
      'Your payment of MYR 120.00 to Example Homes has been successful. Payment Receipt Transaction Date Wed, Dec 23, 2026 Amount MYR 120.00 Merchant Name Example Homes',
      'Example Homes',
      '120.00',
      '2026-12-23',
    ),
    (
      "You've paid RM18.00 to Sample\nStore on 6/12/2026, 11:15 PM using your Ryt Credit.",
      'Sample Store',
      '18.00',
      '2026-12-06',
    ),
    (
      'Successful DuitNow QR for RM 20.91 to Sample Payee on 01-Dec-2026, 14:49',
      'Sample Payee',
      '20.91',
      '2026-12-01',
    ),
    (
      'Receipt from Example RM23.90 Paid on December 16, 2026 Dec 15, 2026-Jan 15, 2027 Total excluding tax RM22.13 Tax RM1.77 Total RM23.90 Amount paid RM23.90',
      'Example',
      '23.90',
      '2026-12-16',
    ),
    (
      'Receipt MYR 20.00 PAID on 16 Dec 2026 Payment for Sample Payment abc',
      'Sample',
      '20.00',
      '2026-12-16',
    ),
    (
      'RM4.00 Paid Successfully Paid On 14 Dec, 2026 reach out to Example Sdn. Bhd.',
      'Example Sdn. Bhd.',
      '4.00',
      '2026-12-14',
    ),
    (
      'Invoice Apple Account Invoice Date 3 Dec 2026 Billed to App Store RM0.90 Subtotal RM0.83 SST RM0.07 TOTAL RM0.90',
      'Apple App Store',
      '0.90',
      '2026-12-03',
    ),
    (
      'Invoice 8 December 2026 Apple Account iCloud Monthly RM11.90 Renews 8 January 2027 RM0.88 Billing and Payment Subtotal RM11.02 SST RM0.88',
      'iCloud',
      '11.90',
      '2026-12-08',
    ),
    (
      "Your online payment via ADAPTIS has been successful. Date/Time : 19-Dec-2026 Amount : MYR 62.90 Merchant support contact details Merchant's Name : Example Cinemas Merchant's phone",
      'Example Cinemas',
      '62.90',
      '2026-12-19',
    ),
  ]) {
    test('confirmed $merchant', () {
      final row = parseReceipt(message)!;
      expect(row['eligible'], true, reason: row.toString());
      expect(row['merchant'], merchant);
      expect(row['date'], day);
      expect(row['amount'], amount);
    });
  }
  test('missing date, zero total, cancellation and conflicting figures', () {
    final grab = parseReceipt(
      "You've made a payment to Example Payment summary Order amount RM50.00 Offer applied -RM0.00 Total RM50.00 Payment to Example Payment method GrabPay",
    )!;
    expect(grab['needsDate'], true);
    expect(grab['eligible'], false);
    expect(grab['merchant'], 'Example');
    final zero = parseReceipt(
      'Subscription Order date Dec 23, 2026 Plan RM92.50 Discount -RM92.50 Total: RM0.00',
    )!;
    expect(zero['amount'], '0.00');
    expect(zero['eligible'], false);
    for (final msg in [
      'Subscription renewal cancellation purchase RM23.90 expires January 15, 2027',
      'Your payment of MYR20 to Example has been successful Amount MYR25 1 Dec 2026',
      'You paid RM20 to Example on 01-Dec-2026 reversed',
      'Receipt from Test RM20 Paid on December 16, 2026 Total RM20 Amount paid RM10',
      'You paid RM20 to Example on 01-Dec-2026 You paid RM20 to Example on 02-Dec-2026',
    ]) {
      expect(parseReceipt(msg)?['eligible'], isNot(true));
    }
  });
}
