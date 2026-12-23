import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

const _channel = MethodChannel('duitsense/receipts');
const _scopes = ['https://www.googleapis.com/auth/gmail.readonly'];
Future<void>? _initialization;

String? receiptDay(String text) {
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

const receiptCategories = [
  'Food',
  'Transport',
  'Shopping',
  'Education',
  'Utilities',
  'Entertainment',
  'Other',
];

bool validReceiptAmount(String value) {
  if (!RegExp(r'^\d{1,8}(?:\.\d{1,2})?$').hasMatch(value)) return false;
  return RegExp('[1-9]').hasMatch(value);
}

Json? parseReceipt(String text) {
  String? extract(String p) =>
      RegExp(p, caseSensitive: false).firstMatch(text)?.group(1)?.trim();
  if (!RegExp(
    r'\b(receipt|transaction|payment|paid|debited|credited|refund|transfer)\b',
    caseSensitive: false,
  ).hasMatch(text)) {
    return null;
  }
  final amounts = RegExp(
    r'\b(RM|MYR|USD|SGD|EUR|GBP)\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)(?![\d,]|\.\d)',
    caseSensitive: false,
  ).allMatches(text).toList();
  if (amounts.isEmpty) return null;
  final amount = amounts.first;
  final unsafe = RegExp(
    r'\b(failed|unsuccessful|declined|pending|cancelled|canceled|reversed|'
    r'void|otp|tac|promotion|promo|statement|balance|incoming|credit|'
    r'not successful|rejected|scheduled|overdue|due|unsent|not paid|bill payment)\b|'
    r'one.time password|[-−(]\s*(?:RM|MYR)|(?:RM|MYR)\s*[-−(]',
    caseSensitive: false,
  ).hasMatch(text);
  final direction =
      RegExp(r'\brefund(?:ed|s)?\b', caseSensitive: false).hasMatch(text)
      ? 'refund'
      : RegExp(r'\btransfer(?:red)?\b', caseSensitive: false).hasMatch(text)
      ? 'transfer'
      : RegExp(
          r'\b(income|credited|salary|received|deposit|cashback|reversal)\b',
          caseSensitive: false,
        ).hasMatch(text)
      ? 'income'
      : 'expense';
  final currency = amount[1]!.toUpperCase();
  final merchant =
      extract(
        r'(?:merchant|paid to|vendor|shop(?=\s*:))\s*:?\s*([^\n|]{1,60})',
      ) ??
      'Unknown merchant';
  final category =
      RegExp(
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
      : 'Other';
  final day = receiptDay(text);
  final value = amount[2]!.replaceAll(',', '');
  final valid =
      day != null &&
      !unsafe &&
      validReceiptAmount(value) &&
      RegExp(
        r'\b(receipt|paid|payment|debited|purchase)\b',
        caseSensitive: false,
      ).hasMatch(text);
  return {
    'merchant': merchant,
    'amount': value,
    'date': day,
    'category': category,
    'currency': currency,
    'direction': direction,
    'eligible':
        valid &&
        direction == 'expense' &&
        ['RM', 'MYR'].contains(currency) &&
        amounts.length == 1,
  };
}

String receiptHtml(String raw) {
  final doc = html.parse(raw);
  doc
      .querySelectorAll('script,style,noscript,iframe')
      .forEach((element) => element.remove());
  for (final e in doc.querySelectorAll('br,p,div,tr,td')) {
    e.append(html.parseFragment('\n'));
  }
  return doc.body?.text ?? '';
}

class ImageScan {
  int found = 0, attempted = 0, recognized = 0, failed = 0;
  String get summary =>
      'Images found: $found. Text detected: $recognized. No text: ${attempted - recognized - failed}. Failed: $failed. Skipped: ${found - attempted}.';
}

Future<String> receiptBody(
  Json part, {
  required Future<Json> Function(String) attachment,
  int depth = 0,
  ImageScan? scan,
  Set<String>? sources,
}) async {
  if (depth > 12) throw const FormatException('MIME nesting limit');
  final type = (part['mimeType'] as String? ?? '')
      .toLowerCase()
      .split(';')
      .first
      .trim();
  final genericImage =
      (type == 'application/octet-stream' || type.isEmpty) &&
      RegExp(
        r'\.(png|jpe?g|webp)$',
        caseSensitive: false,
      ).hasMatch(part['filename'] as String? ?? '');
  final image =
      defaultTargetPlatform == TargetPlatform.android &&
      (genericImage ||
          const {
            'image/x-png',
            'image/jpeg',
            'image/png',
            'image/webp',
            'image/jpg',
          }.contains(type));
  if (image) scan?.found++;
  final pdf =
      type == 'application/pdf' &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  if (pdf || image || type == 'text/plain' || type == 'text/html') {
    Json body = part['body'] ?? <String, dynamic>{};
    if ((body['size'] ?? 0) > 2000000) return '';
    if (body['attachmentId'] != null) {
      body = await attachment(body['attachmentId'] as String);
    }
    final encoded = body['data'];
    if (encoded is! String || encoded.length > 2666670) return '';
    final bytes = base64Url.decode(base64Url.normalize(encoded));
    if (bytes.length > 2000000) return '';
    if (pdf || image) {
      if (bytes.isEmpty) return '';
      if (pdf) {
        final text = await _channel.invokeMethod<String>('pdf', bytes) ?? '';
        if (text.trim().isNotEmpty) sources?.add('PDF');
        return text;
      }
      scan?.attempted++;
      try {
        final text = await _channel.invokeMethod<String>('image', bytes) ?? '';
        if (text.trim().isNotEmpty) {
          scan?.recognized++;
          sources?.add('Image OCR');
        }
        return text.replaceAll(
          RegExp(r'\bR\s+M(?=\s*\d)', caseSensitive: false),
          'RM',
        );
      } on PlatformException {
        scan?.failed++;
        rethrow;
      }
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
      scan: scan,
      sources: sources,
    );
    if (text.trim().isNotEmpty) parts.add(text);
  }
  return type == 'multipart/alternative' && parts.isNotEmpty
      ? parts.last
      : parts.join('\n');
}

class ReceiptScreen extends StatefulWidget {
  final ApiService api;
  final int cycle;
  const ReceiptScreen(this.api, this.cycle, {super.key});
  @override
  State<ReceiptScreen> createState() => _ReceiptState();
}

class _ReceiptState extends State<ReceiptScreen> {
  final client = http.Client();
  final rows = <Json>[];
  bool busy = false;
  bool connected = false;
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
      await GoogleSignIn.instance.disconnect();
      connected = false;
      notice = 'Gmail disconnected. Previously saved expenses remain.';
    } catch (_) {
      notice = 'Could not revoke access. Retry or remove access in your Google Account.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String notice =
      'Use a dedicated test Gmail inbox. Read-only access checks up to ten matching messages. Only confirmed expense fields and a duplicate check ID leave this device for DuitSense.';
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
      connected = false;
      await GoogleSignIn.instance.signOut();
      throw const ApiError(
        'Gmail access expired or was revoked. Reconnect to continue.',
      );
    }
    if (r.statusCode == 403) {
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
      final user = await google.authenticate();
      if (!mounted) return;
      connected = true;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm test inbox'),
          content: Text(
            'Check up to ten messages from ${user.email}? Only use a dedicated test mailbox.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Check receipts'),
            ),
          ],
        ),
      );
      if (approved != true || !mounted) {
        connected = false;
        await google.signOut();
        throw const ApiError('Mailbox check cancelled.');
      }
      final headers = await user.authorizationClient.authorizationHeaders(
        _scopes,
        promptIfNecessary: true,
      );
      if (headers == null) throw const ApiError('Gmail access was declined.');
      if (!mounted) return;
      final page = await _fetch('', headers, {
        'q': 'newer_than:30d {receipt transaction payment refund transfer credited}',
        'maxResults': '10',
      });
      var skipped = 0;
      var checked = 0;
      final scan = ImageScan();
      for (final message in (page['messages'] as List? ?? []).take(10)) {
        if (!mounted) return;
        final id = message['id'] as String;
        final full = await _fetch('/$id', headers, {'format': 'full'});
        checked++;
        Json? row;
        try {
          if (full['payload'] is! Json) continue;
          final sources = <String>{};
          final text = await receiptBody(
            full['payload'],
            scan: scan,
            sources: sources,
            attachment: (key) => _fetch('/$id/attachments/$key', headers),
          );
          row = parseReceipt(text);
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
          rows.add({
            ...row,
            'fingerprint': sha256
                .convert(utf8.encode('${user.id}/$id'))
                .toString(),
          });
        }
      }
      notice = rows.isEmpty ? 'No supported receipts found.' : 'Verify all fields before saving. Only single-amount MYR expenses with a valid date can be saved.';
      if (defaultTargetPlatform == TargetPlatform.android) {
        notice += '\nMessages checked: $checked. ${scan.summary}';
      }
      if (skipped > 0) notice += ' Some attachments could not be read.';
    } on TimeoutException {
      rows.clear();
      notice = 'Gmail timed out. Check your connection and retry.';
    } on http.ClientException {
      rows.clear();
      notice = 'Cannot reach Gmail. Check your network and retry.';
    } on GoogleSignInException catch (e) {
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
    setState(() => busy = true);
    try {
      await widget.api.budget('receipts', {
        'cycle_id': widget.cycle,
        'fingerprint': row['fingerprint'],
        'expense_date': row['date'],
        'category': row['category'],
        'amount': row['amount'],
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Expense imported')));
        Navigator.pop(context, true);
      }
    } on ApiError catch (e) {
      if (mounted && e.status == 401) {
        rows.clear();
        Navigator.pop(context, false);
        return;
      }
      if (mounted) {
        setState(() {
          busy = false;
          notice = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Review receipts')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Optional read-only Gmail access finds payment emails from the last '
            '30 days. Review before saving. Skip bills already recorded. '
            'Disconnect here to revoke access or use your Google Account.',
          ),
          const SizedBox(height: 12),
          Text(notice),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy ? null : connect,
            child: Text(connected ? 'Scan again' : 'Connect test Gmail'),
          ),
          if (connected || _initialization != null)
            TextButton(
              onPressed: busy ? null : disconnect,
              child: const Text('Disconnect Gmail'),
            ),
          if (busy) const LinearProgressIndicator(),
          for (final row in rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ReceiptPreview(
                      key: ObjectKey(row),
                      row: row,
                      busy: busy,
                      save: save,
                    ),
                  ],
                ),
              ),
            ),
        ],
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
          Text("${day.isEmpty ? 'Unknown date' : day} · $category"),
          if (widget.row['eligible'] != true)
            Text(
              "Review only · ${widget.row['direction']} · cannot confirm a single eligible debit",
            )
          else ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: widget.busy
                  ? null
                  : () => setState(() => editing = true),
              child: const Text('Edit details'),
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
                      widget.save({
                        ...widget.row,
                        'category': category,
                        'amount': amount,
                        'date': day,
                      });
                    },
              child: const Text('Confirm and save expense'),
            ),
          ],
        ] else ...[
          TextFormField(
            enabled: !widget.busy,
            initialValue: amount,
            decoration: const InputDecoration(labelText: 'Expense (RM)'),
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
            child: const Text('Review changes'),
          ),
        ],
      ],
    ),
  );
}
