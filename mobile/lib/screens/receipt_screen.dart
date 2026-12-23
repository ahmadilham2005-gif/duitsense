import '../language.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

const _channel = MethodChannel('duitsense/receipts');
const _scopes = ['https://www.googleapis.com/auth/gmail.readonly'];
Future<void>? _initialization;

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
      extract(r'(?:merchant|paid to|shop|vendor)\s*:?\s*([^\n|]{1,60})') ??
      'Unknown merchant';
  final category =
      RegExp(
        'cafe|restaurant|food|coffee',
        caseSensitive: false,
      ).hasMatch(merchant)
      ? 'Food'
      : RegExp('bus|train|taxi', caseSensitive: false).hasMatch(merchant)
      ? 'Transport'
      : RegExp('shop|store', caseSensitive: false).hasMatch(merchant)
      ? 'Shopping'
      : 'Other';
  final day = extract(r'\b(\d{4}-\d\d-\d\d)\b');
  final valid =
      day != null &&
      DateTime.tryParse(day) != null &&
      iso(DateTime.parse(day)) == day;
  return {
    'merchant': merchant,
    'amount': amount[2]!.replaceAll(',', ''),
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
  doc.querySelectorAll('script,style').forEach((element) => element.remove());
  for (final e in doc.querySelectorAll('br,p,div,tr')) {
    e.append(html.parseFragment('\n'));
  }
  return doc.body?.text ?? '';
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
  String notice =
      'Use a dedicated test Gmail inbox. Read-only access checks up to ten matching messages. Only confirmed expense fields and a duplicate check ID leave this device for DuitSense.';
  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  Future<Json> _fetch(
    String path,
    Map<String, String> headers, [
    Map<String, String>? query,
  ]) async {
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
    if (r.statusCode == 401) {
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

  Future<String> _body(
    Json part,
    String id,
    Map<String, String> headers,
  ) async {
    final type = part['mimeType'];
    if (type == 'application/pdf' ||
        type == 'text/plain' ||
        type == 'text/html') {
      Json body = part['body'];
      if ((body['size'] ?? 0) > 2000000) return '';
      if (body['attachmentId'] != null) {
        body = await _fetch(
          '/$id/attachments/${body['attachmentId']}',
          headers,
        );
      }
      final bytes = base64Url.decode(base64Url.normalize(body['data'] ?? ''));
      if (type == 'application/pdf') {
        return await _channel.invokeMethod<String>('pdf', bytes) ?? '';
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      return type == 'text/html' ? receiptHtml(text) : text;
    }
    final parts = <String>[];
    for (final child in part['parts'] ?? []) {
      final text = await _body(child, id, headers);
      if (text.trim().isNotEmpty) parts.add(text);
    }
    return type == 'multipart/alternative' && parts.isNotEmpty
        ? parts.last
        : parts.join('\n');
  }

  Future<void> connect() async {
    setState(() {
      busy = true;
      rows.clear();
      notice = 'Checking receipts…';
    });
    try {
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
        throw const ApiError(
          'Receipt import is currently available on configured iPhones.',
        );
      }
      final clientId = await _channel.invokeMethod<String>('clientId');
      if (clientId == null ||
          !clientId.endsWith('.apps.googleusercontent.com')) {
        throw const ApiError(
          'Set the iOS Google OAuth client and callback scheme first.',
        );
      }
      final google = GoogleSignIn.instance;
      await (_initialization ??= google.initialize(clientId: clientId));
      final user = await google.authenticate();
      if (!mounted) return;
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
        await google.signOut();
        throw const ApiError('Mailbox check cancelled.');
      }
      final headers = await user.authorizationClient.authorizationHeaders(
        _scopes,
        promptIfNecessary: true,
      );
      if (headers == null) throw const ApiError('Gmail access was declined.');
      final page = await _fetch('', headers, {
        'q': 'newer_than:30d {receipt transaction payment refund transfer credited}',
        'maxResults': '10',
      });
      for (final message in page['messages'] ?? []) {
        if (!mounted) return;
        final id = message['id'] as String;
        final full = await _fetch('/$id', headers, {'format': 'full'});
        final row = parseReceipt(await _body(full['payload'], id, headers));
        if (row != null) {
          rows.add({
            ...row,
            'fingerprint': sha256
                .convert(utf8.encode('${user.id}/$id'))
                .toString(),
          });
        }
      }
      notice = rows.isEmpty ? 'No supported receipts found.' : 'Verify all fields before saving. Only single-amount MYR expenses with an ISO date can be saved.';
    } on GoogleSignInException catch (e) {
      rows.clear();
      notice =
          'Google sign-in could not finish (${e.code.name}). Check the invited test account and try again.';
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
    setState(() => busy = true);
    try {
      await widget.api.budget('receipts', {
        'cycle_id': widget.cycle,
        'fingerprint': row['fingerprint'],
        'expense_date': row['date'],
        'category': row['category'],
        'amount': row['amount'],
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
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
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : connect,
              child: Text(tr('Connect test Gmail')),
            ),
            for (final row in rows)
              GlassPanel(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row['merchant'],
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        tr(
                          "${row['currency']} ${row['amount']} · ${row['date'] ?? 'Unknown date'}",
                        ),
                      ),
                      Text(tr("${row['category']} · ${row['direction']}")),
                      if (row['eligible'])
                        OutlinedButton(
                          onPressed: busy ? null : () => save(row),
                          child: Text(tr('Confirm and save expense')),
                        )
                      else
                        Text(tr('Review only · no debit')),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
