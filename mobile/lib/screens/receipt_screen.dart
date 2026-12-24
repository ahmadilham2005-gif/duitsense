import 'recurrence.dart';

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../category_model.dart';
import '../language.dart';
import '../glass.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

const _channel = MethodChannel('duitsense/receipts');
const _scopes = ['https://www.googleapis.com/auth/gmail.readonly'];
Future<void>? _initialization;

String? receiptDay(String text) {
  text = text.replaceAllMapped(
    RegExp(r'\b(\d{1,2})[- ]([A-Za-z]{3,9}),?[- ](\d{4})\b'),
    (m) => '${m[1]} ${m[2]} ${m[3]}',
  );
  final matches = RegExp(
    r'\b(?:\d{4}-\d\d-\d\d|\d{1,2}[-/]\d{1,2}[-/]\d{4}|'
    r'\d{1,2} [A-Za-z]{3,9} \d{4}|[A-Za-z]{3,9} \d{1,2}, \d{4})\b',
  ).allMatches(text);
  final days = <String>{};
  for (final match in matches) {
    final parts = match[0]!.replaceAll(',', '').split(RegExp(r'[-/ ]'));
    if (parts.first.length == 4 && int.tryParse(parts.first) != null) {
      days.add(match[0]!);
      continue;
    }
    if (int.tryParse(parts.first) == null) {
      final month = parts.first;
      parts[0] = parts[1];
      parts[1] = month;
    }
    const names = [
      'january',
      'february',
      'march',
      'april',
      'may',
      'june',
      'july',
      'august',
      'september',
      'october',
      'november',
      'december',
    ];
    final name = parts[1].toLowerCase();
    final month =
        int.tryParse(name) ??
        names.indexWhere((m) => m == name || m.substring(0, 3) == name) + 1;
    days.add(
      "${parts[2]}-${month.toString().padLeft(2, '0')}-${parts[0].padLeft(2, '0')}",
    );
  }
  if (days.length != 1) return null;
  final date = DateTime.tryParse(days.single);
  return date != null && iso(date) == days.single ? days.single : null;
}

final receiptCategories = {
  ...learnedCategories,
  'Food',
  'Transport',
  'Shopping',
  'Education',
  'Utilities',
  'Entertainment',
  'Other',
};

bool validReceiptAmount(String value) {
  if (!RegExp(r'^\d{1,8}(?:\.\d{1,2})?$').hasMatch(value)) return false;
  return RegExp('[1-9]').hasMatch(value);
}

// Match a completed payment event, not every currency figure in the message.
Json? _paymentTemplate(String raw) {
  final text = raw
      .replaceAll(RegExp(r'[\u200b-\u200f\u2060\ufeff]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  RegExp pattern(String p) => RegExp(p, caseSensitive: false);
  bool has(String p) => pattern(p).hasMatch(text);
  String? get(String p) => pattern(p).firstMatch(text)?.group(1)?.trim();
  const money =
      r'(?:RM|MYR)\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)(?![\w,]|\.\d)';
  const date =
      r'(\d{4}-\d\d-\d\d|\d{1,2}[-/ ](?:[a-z]{3,9}|\d{1,2}),?[-/ ]\d{4}|[a-z]{3,9} \d{1,2}, \d{4})\b';
  // Ryt card confirmations place the amount before the merchant.
  final card = pattern(
    r'\b' +
        money +
        r'\s+was paid at\s+(.{1,100}?)\s+using your\s+.{1,60}?\s+on\s+' +
        date,
  ).firstMatch(text);
  final direct =
      card ??
      pattern(
        r"\b(?:you['\u2019]ve paid|you paid|successful duitnow qr for)\s+" +
            money +
            r'\s+to\s+(.{1,100}?)\s+on\s+' +
            date,
      ).firstMatch(text);
  final payex = pattern(
    r'your payment of\s+' +
        money +
        r'\s+to\s+(.{1,100}?)\s+has been successful',
  ).firstMatch(text);
  final stripe =
      has(r'receipt from .{1,80}?(?:RM|MYR)\s*\d') && has(r'\bamount paid\b');
  final grab = has(r'made a payment to\b') && has(r'payment summary');
  final apple =
      has(r'\binvoice\b') &&
      has(r'apple account|app store') &&
      has(r'apple pay|billing and payment|billed to');
  final gateway = has(
    r'payment via .{1,45}? has been successful|paid successfully|\breceipt\s+(?:RM|MYR)\s*[\d,.]+\s+paid on',
  );
  final discounted =
      has(r'order date') && has(r'discount') && has(r'subscription');
  if (direct == null &&
      payex == null &&
      !stripe &&
      !grab &&
      !apple &&
      !gateway &&
      !discounted)
    return null;
  final all = pattern(r'\b' + money).allMatches(text).toList();
  if (all.isEmpty) return null;
  final totals = pattern(
    r'\b(?:grand total|total|amount paid)(?:\s*\(MYR\))?\s*[:|]?\s*' + money,
  ).allMatches(text).toList();
  final explicit = get(r'\b(?:transaction amount|amount)\s*:?\s*' + money);
  final value =
      (direct?[1] ??
              payex?[1] ??
              (totals.isNotEmpty ? totals.last[1] : null) ??
              explicit ??
              all.first[1])!
          .replaceAll(',', '');
  final paid = get(
    r'\b(?:paid on|transaction date|invoice(?: date)?|order date|date/time)\s*:?\s*(?:[a-z]{3},\s*)?' +
        date,
  );
  final day = receiptDay(direct?[3] ?? paid ?? text);
  final merchant =
      direct?[2] ??
      payex?[2] ??
      get(
        r"merchant(?:['\u2019]s)? name\s*:?\s*(.{1,90}?)(?= merchant| transaction| reference|$)",
      ) ??
      get(r'receipt from (.{1,70}?)\s*(?=RM\s*\d|MYR\s*\d)') ??
      get(r'payment to\s+(.{1,90}?)\s+payment method') ??
      get(r'payment for\s+(.{1,70}?)\s+payment\b') ??
      get(r'reach out to\s+(.{1,80}?\bsdn\.? bhd\.?)') ??
      (apple
          ? (has(r'icloud') ? 'iCloud' : 'Apple App Store')
          : discounted && has(r'openai|chatgpt')
          ? 'OpenAI'
          : 'Unknown merchant');
  final subscription = has(r'\b(?:monthly|subscription|renews|roblox plus)\b');
  // Ignore known support links, but keep actual refund and cancellation notices blocked.
  final statusText = text.replaceAll(
    pattern(
      r'\b(?:request a refund|refund policy|cancellation policy|refund help)\b',
    ),
    ' ',
  );
  final status = pattern(
    r'\b(?:void|reversal|unsent|overdue|not received|payment due|payment request|not credited|not sent|one.time password|failed|unsuccessful|cancelled|canceled|cancellation|pending|reversed|declined|rejected|refund(?:ed)?|unpaid|scheduled|otp|tac|not paid|not successful|not completed|not processed|not debited|gagal|belum dibayar)\b',
  ).firstMatch(statusText);
  int sen(String number) {
    final parts = number.replaceAll(',', '').split('.');
    return int.parse(parts.first) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  }

  bool same(RegExpMatch m) => sen(m[1]!) == sen(value);
  if (all.any((m) => m[1]!.length > 15)) return null;
  final subtotal = get(r'\bsubtotal\s*:?\s*' + money);
  final tax = get(r'\bSST(?:\s+(?:charged at\s+)?\(?\d+%\)?)?\s*:?\s*' + money);
  final reconciled =
      apple &&
      subtotal != null &&
      tax != null &&
      sen(subtotal) + sen(tax) == sen(value) &&
      same(all.first);
  // Repeated subject lines are not separate payment records.
  final multiple =
      (card != null &&
          pattern(r'\bwas paid at\b').allMatches(text).length > 1) ||
      pattern(
            r"\b(?:you['\u2019]ve paid|you paid|successful duitnow qr for|your payment of)\s+(?:RM|MYR)\s*\d",
          ).allMatches(text).length >
          1 ||
      [
        'transaction id',
        'payment id',
        'invoice date',
        'payment summary',
        'amount paid',
        'paid successfully',
      ].any((marker) => pattern('\\b$marker\\b').allMatches(text).length > 1);
  final reason =
      card != null &&
          has(
            r'[-(]\s*(?:RM|MYR)\s*\d|\b(?:credited|reversal|declined|reversed|chargeback)\b',
          )
      ? 'Check card payment status'
      : !validReceiptAmount(value)
      ? 'No positive payment total'
      : status != null
      ? 'Check payment status (' + status[0]! + ')'
      : has(r'\b(?:USD|SGD|GBP|EUR)\s*[\d$]|\d\s*(?:USD|SGD|GBP|EUR)\b')
      ? 'Another currency appears in this receipt'
      : card != null && !all.every(same)
      ? 'Card receipt contains different amounts'
      : card != null &&
            has(
              r"\b(?:you['\u2019]ve paid|you paid|successful duitnow qr for|your payment of|debited|sent to|paid to|purchase of|made a payment to)\s+(?:RM|MYR)\s*\d",
            )
      ? 'Another payment appears with the card charge'
      : multiple
      ? 'More than one payment or invoice'
      : has(
          r'\b(?:total|amount paid)(?:\s*\(MYR\))?\s*[:|]?\s*[-(]\s*(?:RM|MYR)\s*\d',
        )
      ? 'Negative payment total'
      : totals.any((m) => !same(m)) || (stripe && !same(all.first))
      ? 'Payment totals disagree'
      : (grab && totals.isEmpty) || (apple && totals.isEmpty && !reconciled)
      ? 'Missing final total'
      : !stripe && !grab && !apple && !discounted && !all.every(same)
      ? 'Different amounts found'
      : discounted
      ? 'Check the discounted total'
      : null;
  return {
    'direction': 'expense',
    'amount': value,
    'currency': 'MYR',
    'merchant': merchant.trim(),
    'date': day,
    'category': subscription
        ? 'Subscriptions'
        : suggestCategory(merchant) ?? 'Other',
    'eligible': reason == null && day != null,
    if (reason != null) 'reason': reason,
    if (reason == null && day == null) 'needsDate': true,
  };
}

Json? parseReceipt(String text) {
  final payment = _paymentTemplate(text);
  if (payment != null) return payment;
  String? extract(String p) =>
      RegExp(p, caseSensitive: false).firstMatch(text)?.group(1)?.trim();
  if (!RegExp(
    r'\b(receipt|invoice|transaction|payment|paid|debited|credited|refund|transfer|income|salary|received|deposit|deposited|cashback|total|purchase|wang diterima|bayaran diterima|dikreditkan|gaji diterima)\b',
    caseSensitive: false,
  ).hasMatch(text)) {
    return null;
  }
  final amounts = RegExp(
    r'\b(RM|MYR|USD|SGD|EUR|GBP)\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)(?![\w,]|\.\d)',
    caseSensitive: false,
  ).allMatches(text).toList();
  if (amounts.isEmpty) return null;
  final amount = amounts.first;
  final unsafe = RegExp(
    r'\b(cancellation|failed|unsuccessful|declined|pending|cancelled|canceled|reversed|'
    r'void|otp|tac|promotion|promo|statement|balance|credit|not credited|not received|'
    r'request(?:ed)?|reminder|unpaid|not (?:completed|processed|debited|paid|sent)|'
    r'cashback available|belum dibayar|gagal|tidak dikreditkan|'
    r'not successful|rejected|scheduled|overdue|due|unsent|not paid|bill payment)\b|'
    r'one.time password|[-−(]\s*(?:RM|MYR)|(?:RM|MYR)\s*[-−(]',
    caseSensitive: false,
  ).hasMatch(text);
  final direction =
      RegExp(r'\brefund(?:ed|s)?\b', caseSensitive: false).hasMatch(text)
      ? 'refund'
      : RegExp(
          r'\b(credited|salary|income|deposit(?:ed)?|cashback|money received|payment received|transfer received|wang diterima|bayaran diterima|dikreditkan|gaji diterima|received from|received (?=RM|MYR)|incoming transfer)\b',
          caseSensitive: false,
        ).hasMatch(text)
      ? 'income'
      : RegExp(
          r'\b(transfer(?:red)?|reversal|received)\b',
          caseSensitive: false,
        ).hasMatch(text)
      ? 'transfer'
      : 'expense';
  final currency = amount[1]!.toUpperCase();
  final merchant =
      extract(
        r"(?:merchant(?:['\u2019]s)?(?:\s+name)?|paid to|payer|received from|sender|employer|vendor|shop(?=\s*:))\s*:?\s*([^\n|]{1,60})",
      ) ??
      (direction == 'income' ? 'Gmail income' : 'Unknown merchant');
  final category =
      suggestCategory(merchant) ??
      suggestCategory(text) ??
      (RegExp(
            'cafe|restaurant|food|coffee|mcdonald|kfc',
            caseSensitive: false,
          ).hasMatch(merchant)
          ? 'Food'
          : RegExp(
              'bus|train|taxi|grab|rapid penang|rapid kl|fuel|parking',
              caseSensitive: false,
            ).hasMatch(merchant)
          ? 'Transport'
          : RegExp('shop|store|lazada', caseSensitive: false).hasMatch(merchant)
          ? 'Shopping'
          : RegExp(
              'book|stationery|university',
              caseSensitive: false,
            ).hasMatch(merchant)
          ? 'Education'
          : RegExp(
              'electricity|internet|mobile data|water',
              caseSensitive: false,
            ).hasMatch(merchant)
          ? 'Utilities'
          : RegExp('cinema|streaming', caseSensitive: false).hasMatch(merchant)
          ? 'Entertainment'
          : 'Other');
  final day = receiptDay(text);
  final value = amount[2]!.replaceAll(',', '');
  final valid =
      day != null &&
      !unsafe &&
      validReceiptAmount(value) &&
      (direction == 'income'
          ? !RegExp(
              r'\b(debited|paid to|payment to|purchase|sent to|withdrawal|requested|expected|will be|to be)\b',
              caseSensitive: false,
            ).hasMatch(text)
          : RegExp(
              r'\b(receipt|paid|payment|debited|purchase|total)\b',
              caseSensitive: false,
            ).hasMatch(text));
  return {
    'merchant': merchant,
    'amount': value,
    'date': day,
    'category': category,
    'currency': currency,
    'direction': direction,
    if (direction == 'transfer')
      'reason': 'Transfer direction unclear. Verify who paid whom.',
    'eligible':
        valid &&
        (direction == 'expense' || direction == 'income') &&
        ['RM', 'MYR'].contains(currency) &&
        amounts.length == 1,
  };
}

String receiptHtml(String raw) {
  final doc = html.parse(raw);
  doc
      .querySelectorAll('script,style,noscript,iframe')
      .forEach((element) => element.remove());
  for (final e in doc.querySelectorAll('[hidden], [style]')) {
    if (e.attributes.containsKey('hidden') ||
        RegExp(
          r'(?:^|;)\s*display\s*:\s*none\b',
          caseSensitive: false,
        ).hasMatch(e.attributes['style'] ?? ''))
      e.remove();
  }
  for (final e in doc.querySelectorAll('br,p,div,tr,td,th')) {
    e.append(html.parseFragment('\n'));
  }
  return doc.body?.text ?? '';
}

Future<String> receiptBody(
  Json part, {
  required Future<Json> Function(String) attachment,
  int depth = 0,
  Set<String>? sources,
  void Function()? onImageSkipped,
}) async {
  if (depth > 12) throw const FormatException('MIME nesting limit');
  final type = (part['mimeType'] as String? ?? '')
      .toLowerCase()
      .split(';')
      .first
      .trim();
  final filename = (part['filename'] as String? ?? '').toLowerCase();
  final image =
      type.startsWith('image/') ||
      RegExp(r'\.(png|jpe?g|webp|heic|gif)$').hasMatch(filename);
  final pdf =
      (type == 'application/pdf' || filename.endsWith('.pdf')) &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  if (image || pdf || type == 'text/plain' || type == 'text/html') {
    String skip() {
      if (image) onImageSkipped?.call();
      return '';
    }

    Json body = part['body'] ?? <String, dynamic>{};
    if ((body['size'] ?? 0) > 2000000) return skip();
    if (body['attachmentId'] != null) {
      body = await attachment(body['attachmentId'] as String);
    }
    final encoded = body['data'];
    if (encoded is! String || encoded.length > 2666670) return skip();
    final bytes = base64Url.decode(base64Url.normalize(encoded));
    if (bytes.length > 2000000) return skip();
    if (pdf || image) {
      if (bytes.isEmpty) return skip();
      String text;
      try {
        text =
            await _channel.invokeMethod<String>(
              image ? 'image' : 'pdf',
              bytes,
            ) ??
            '';
      } on PlatformException {
        if (!image) rethrow;
        return skip();
      }
      if (image && text.trim().isEmpty) return skip();
      if (text.trim().isNotEmpty) sources?.add(image ? 'Image OCR' : 'PDF');
      return text;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return type == 'text/html' ? receiptHtml(text) : text;
  }
  final parts = <String>[];
  for (final child in part['parts'] ?? []) {
    final text = await receiptBody(
      child,
      attachment: attachment,
      depth: depth + 1,
      onImageSkipped: onImageSkipped,
      sources: sources,
    );
    if (text.trim().isNotEmpty) parts.add(text);
  }
  return type == 'multipart/alternative' && parts.isNotEmpty
      ? parts.last
      : parts.join('\n');
}

// Only retain a confirmed mailbox in memory for this DuitSense login.
class ReceiptSession {
  GoogleSignInAccount? account;
  final saved = <String>{};

  void clear() {
    account = null;
    saved.clear();
  }
}

class ReceiptScreen extends StatefulWidget {
  final ApiService api;
  final int cycle;
  final ReceiptSession? session;
  final VoidCallback? onSaved;
  const ReceiptScreen(
    this.api,
    this.cycle, {
    super.key,
    this.session,
    this.onSaved,
  });
  @override
  State<ReceiptScreen> createState() => _ReceiptState();
}

class _ReceiptState extends State<ReceiptScreen> {
  final client = http.Client();
  final rows = <Json>[];
  bool busy = false;
  late final session = widget.session ?? ReceiptSession();
  bool get connected => session.account != null;
  bool saving = false;
  static const androidClient = String.fromEnvironment('GMAIL_SERVER_CLIENT_ID');

  Future<void> initialize(GoogleSignIn google) async {
    final android = defaultTargetPlatform == TargetPlatform.android;
    if (kIsWeb || (!android && defaultTargetPlatform != TargetPlatform.iOS)) {
      throw const ApiError('Use Android or iOS to import receipts.');
    }
    final id = android
        ? androidClient.trim()
        : await _channel.invokeMethod<String>('clientId');
    if (id == null || !id.endsWith('.apps.googleusercontent.com')) {
      throw ApiError(
        android
            ? 'Gmail is not configured. Set GMAIL_SERVER_CLIENT_ID to the Web OAuth client ID.'
            : 'Set the iOS Google OAuth client and callback scheme first.',
      );
    }
    try {
      await (_initialization ??= android
          ? google.initialize(serverClientId: id)
          : google.initialize(clientId: id));
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  Future<void> disconnect() async {
    setState(() {
      busy = true;
      rows.clear();
    });
    try {
      session.clear();
      await GoogleSignIn.instance.disconnect();
      notice = 'Gmail disconnected. Previously saved transactions remain.';
    } catch (_) {
      notice = 'Could not revoke access. Retry or remove access in your Google Account.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String notice =
      'Use a dedicated test Gmail inbox. Read-only access checks up to ten matching messages. Only confirmed transaction fields and a duplicate check ID leave this device for DuitSense.';
  @override
  void dispose() {
    rows.clear();
    client.close();
    super.dispose();
  }

  Future<Json> _fetch(
    String path,
    Map<String, String> headers, [
    Map<String, String>? query,
  ]) async {
    if (!mounted) throw const ApiError('Scan cancelled.');
    final r = await client
        .get(
          Uri.https(
            'gmail.googleapis.com',
            '/gmail/v1/users/me/messages$path',
            query,
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 15));
    if (!mounted) throw const ApiError('Scan cancelled.');
    if (r.statusCode == 429) {
      throw const ApiError('Gmail request limit reached. Retry later.');
    }
    if (r.statusCode == 401) {
      session.clear();
      await GoogleSignIn.instance.signOut();
      throw const ApiError(
        'Gmail access expired or was revoked. Reconnect to continue.',
      );
    }
    if (r.statusCode == 403) {
      session.clear();
      throw const ApiError(
        'Gmail access blocked. Check the test user, Gmail API and read-only consent.',
      );
    }
    if (r.statusCode != 200) {
      throw const ApiError(
        'Mailbox unavailable. Check your Gmail access and reconnect.',
      );
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Json;
  }

  Future<void> connect() async {
    if (busy) return;
    setState(() {
      busy = true;
      rows.clear();
      notice = 'Checking receipts…';
    });
    try {
      final google = GoogleSignIn.instance;
      await initialize(google);
      if (!mounted) return;
      final previous = session.account;
      final user = previous ?? await google.authenticate();
      if (!mounted) return;
      if (previous == null) {
        final approved = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Confirm test inbox')),
            content: Text(
              tr(
                'Check up to ten messages from ${user.email}? Only use a dedicated test mailbox.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('Check receipts')),
              ),
            ],
          ),
        );
        if (approved != true || !mounted) {
          session.clear();
          await google.signOut();
          throw const ApiError('Mailbox check cancelled.');
        }
      }
      final headers = await user.authorizationClient.authorizationHeaders(
        _scopes,
        promptIfNecessary: true,
      );
      if (headers == null) {
        session.clear();
        throw const ApiError('Gmail access was declined.');
      }
      if (!mounted) return;
      session.account = user;
      final page = await _fetch('', headers, {
        'q': 'newer_than:30d {receipt invoice duitnow transaction payment refund transfer credited debited salary income deposit received cashback diterima dikreditkan purchase paid filename:pdf filename:jpg filename:jpeg filename:png filename:webp filename:heic}',
        'maxResults': '10',
      });
      var skipped = 0;
      var unreadableImages = 0;
      var unmatchedImages = 0;
      for (final message in (page['messages'] as List? ?? []).take(10)) {
        if (!mounted) return;
        final id = message['id'] as String;
        final full = await _fetch('/$id', headers, {'format': 'full'});
        Json? row;
        try {
          if (full['payload'] is! Json) continue;
          final sources = <String>{};
          final text = await receiptBody(
            full['payload'],
            sources: sources,
            onImageSkipped: () => unreadableImages++,
            attachment: (key) => _fetch('/$id/attachments/$key', headers),
          );
          final headersList = full['payload']['headers'] as List? ?? [];
          final subject = headersList
              .whereType<Json>()
              .where((h) => h['name']?.toString().toLowerCase() == 'subject')
              .map((h) => h['value'])
              .join(' ');
          row = parseReceipt('$subject\n$text');
          if (row == null && sources.contains('Image OCR')) unmatchedImages++;
          if (row != null) {
            row['source'] = sources.isEmpty
                ? 'Email text'
                : sources.join(' + ');
          }
        } on FormatException {
          continue;
        } on PlatformException {
          skipped++;
          continue;
        } on TypeError {
          continue;
        }
        if (!mounted) return;
        if (row != null) {
          final fingerprint = sha256
              .convert(utf8.encode('${user.id}/$id'))
              .toString();
          if (!session.saved.contains(fingerprint)) {
            rows.add({...row, 'fingerprint': fingerprint});
          }
        }
      }
      notice = rows.isEmpty ? 'No new supported receipts found.' : 'Verify all fields before saving. Check the final MYR amount and payment date.';
      if (unreadableImages > 0) {
        notice += ' Images skipped or unreadable: $unreadableImages.';
      }
      if (unmatchedImages > 0) {
        notice +=
            ' Image emails with no matching transaction: $unmatchedImages.';
      }
      if (skipped > 0) notice += ' Some attachments could not be read.';
    } on TimeoutException {
      rows.clear();
      notice = 'Gmail timed out. Check your connection and retry.';
    } on http.ClientException {
      rows.clear();
      notice = 'Cannot reach Gmail. Check your network and retry.';
    } on GoogleSignInException catch (e) {
      session.clear();
      rows.clear();
      notice = e.code.name == 'canceled'
          ? 'Sign-in cancelled. Retry or check the Android signing configuration.'
          : 'Google sign-in could not finish (${e.code.name}). Check the invited test account and try again.';
    } on ApiError catch (e) {
      rows.clear();
      notice = e.message;
    } catch (_) {
      rows.clear();
      notice = 'Could not read receipts. Check access and try again.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> save(Json row) async {
    if (busy || !mounted) return;
    final fingerprint = row['fingerprint'] as String;
    if (session.saved.contains(fingerprint)) return;
    setState(() => saving = busy = true);
    try {
      final income = row['direction'] == 'income';
      await widget.api.budget(income ? 'income' : 'receipts', {
        'cycle_id': widget.cycle,
        'fingerprint': row['fingerprint'],
        if (income) ...{
          'received_on': row['date'],
          'payer': row['merchant'],
        } else ...{
          'expense_date': row['date'],
          if (row['recurring'] != null) 'recurring': row['recurring'],
          'category': row['category'],
        },
        'amount': row['amount'],
      });
      if (mounted) {
        session.saved.add(fingerprint);
        rows.removeWhere((item) => item['fingerprint'] == fingerprint);
        widget.onSaved?.call();
        if (rows.isEmpty) notice = 'No more receipts to review.';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(income ? 'Income saved' : 'Expense saved'),
              duration: const Duration(seconds: 1),
            ),
          );
      }
    } on ApiError catch (e) {
      if (mounted && e.status == 401) {
        rows.clear();
        Navigator.pop(context, false);
        return;
      }
      if (mounted) {
        notice = e.message;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => saving = busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('Review receipts')),
        actions: [
          if (busy)
            Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(child: Orbit(label: 'Processing receipts')),
            ),
        ],
      ),
      body: Aurora(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              GlassPanel(
                child: ListTile(
                  leading: const Icon(Icons.mark_email_read_outlined),
                  title: Text(tr(notice)),
                  subtitle: const Text(
                    'Optional read-only Gmail access reads income, payments, images and PDFs from the last '
                    '30 days. Review before saving. Skip bills already recorded. '
                    'Disconnect here to revoke access or use your Google Account.',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: busy ? null : connect,
                child: Text(
                  tr(connected ? 'Scan again' : 'Connect test Gmail'),
                ),
              ),
              if (connected || _initialization != null)
                TextButton(
                  onPressed: busy ? null : disconnect,
                  child: Text(tr('Disconnect Gmail')),
                ),
              if (connected)
                Text(session.account!.email, textAlign: TextAlign.center),
              for (final row in rows)
                GlassPanel(
                  key: ObjectKey(row),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: ReceiptPreview(
                      key: ObjectKey(row),
                      row: row,
                      busy: busy,
                      save: save,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ReceiptPreview extends StatefulWidget {
  const ReceiptPreview({
    required super.key,
    required this.row,
    required this.busy,
    required this.save,
  });

  final Json row;
  final bool busy;
  final Future<void> Function(Json) save;

  @override
  State<ReceiptPreview> createState() => ReceiptPreviewState();
}

class ReceiptPreviewState extends State<ReceiptPreview> {
  bool get income => widget.row['direction'] == 'income';
  final repeat = RepeatPlan();
  String get providerName => widget.row['merchant'] == 'Unknown merchant'
      ? ''
      : widget.row['merchant'];
  final repeatForm = GlobalKey<FormState>();
  bool editing = false;
  final form = GlobalKey<FormState>();
  late String category = widget.row['category'];
  late String amount = widget.row['amount'];
  late String day = widget.row['date'] ?? '';

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Gmail · ${widget.row['source'] ?? 'Email text'}",
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 8),
        Text(
          widget.row['merchant'],
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (!editing) ...[
          Text(
            "${widget.row['currency']} $amount",
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            "${day.isEmpty ? 'Unknown date' : day} · ${income ? 'Income' : category}",
          ),
          if (widget.row['eligible'] != true && widget.row['needsDate'] != true)
            Text(
              "Review only - ${widget.row['reason'] ?? widget.row['direction'] + ': cannot confirm a single transaction'}",
            )
          else ...[
            if (widget.row['needsDate'] == true && day.isEmpty)
              const Text(
                'Enter the payment date in Edit details before saving.',
              ),
            if (!income && billCategoryName(category))
              Form(
                key: repeatForm,
                child: RepeatFields(
                  repeat,
                  providerName,
                  disabled: widget.busy,
                ),
              ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: widget.busy
                  ? null
                  : () => setState(() => editing = true),
              child: Text(tr('Edit details')),
            ),
            FilledButton(
              onPressed: widget.busy
                  ? null
                  : () {
                      if (receiptDay(day) != day ||
                          DateTime.parse(day).isAfter(todayMY())) {
                        setState(() => editing = true);
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => form.currentState?.validate(),
                        );
                        return;
                      }
                      if (repeatForm.currentState?.validate() == false) return;
                      widget.save({
                        if (!income &&
                            billCategoryName(category) &&
                            repeat.frequency != 'ONCE')
                          'recurring': repeat.fields(providerName),
                        ...widget.row,
                        'category': category,
                        'amount': amount,
                        'date': day,
                      });
                    },
              child: Text(
                tr(
                  income
                      ? 'Confirm and save income'
                      : 'Confirm and save expense',
                ),
              ),
            ),
          ],
        ] else ...[
          TextFormField(
            enabled: !widget.busy,
            initialValue: amount,
            decoration: const InputDecoration(labelText: 'Amount (RM)'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (value) => amount = value.trim(),
            validator: (_) => validReceiptAmount(amount)
                ? null
                : 'Enter a positive amount with up to two decimal places.',
          ),
          TextFormField(
            enabled: !widget.busy,
            initialValue: day,
            decoration: const InputDecoration(labelText: 'Date (YYYY-MM-DD)'),
            onChanged: (value) => day = value.trim(),
            validator: (_) =>
                receiptDay(day) == day &&
                    !DateTime.parse(day).isAfter(todayMY())
                ? null
                : 'Use a valid date through today.',
          ),
          if (!income)
            DropdownButton<String>(
              value: category,
              isExpanded: true,
              items: [
                for (final name in receiptCategories)
                  DropdownMenuItem(value: name, child: Text(name)),
              ],
              onChanged: widget.busy
                  ? null
                  : (value) => setState(() => category = value ?? category),
            ),
          FilledButton(
            onPressed: widget.busy
                ? null
                : () {
                    if (form.currentState!.validate()) {
                      setState(() => editing = false);
                    }
                  },
            child: Text(tr('Review changes')),
          ),
        ],
      ],
    ),
  );
}
