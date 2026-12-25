import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:duitsense/profiling/api_service.dart';
import 'package:duitsense/profiling/profile.dart';
import 'package:duitsense/screens/receipt_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf/widgets.dart' as pw;

Future<Uint8List> receiptImage(String date) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final paragraph =
      (ui.ParagraphBuilder(
              ui.ParagraphStyle(
                fontFamily: 'Roboto',
                fontSize: 48,
                height: 1.6,
              ),
            )
            ..pushStyle(ui.TextStyle(color: const ui.Color(0xff000000)))
            ..addText(
              'DuitSense test receipt\nMerchant: Petronas\nDate: $date\nPayment: RM 50.00\nSynthetic test data',
            ))
          .build();
  paragraph.layout(const ui.ParagraphConstraints(width: 1020));
  canvas.drawParagraph(paragraph, const ui.Offset(40, 30));
  final picture = recorder.endRecording();
  final image = await picture.toImage(1100, 500);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  paragraph.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Native receipt OCR and duplicate expense and income protection',
    (_) async {
      const base = String.fromEnvironment('DUITSENSE_API_URL');
      expect(
        base,
        'http://10.0.2.2:18080/api/v1',
        reason: 'Run the isolated Android QA runner',
      );
      final today = todayMY();
      final date = iso(today);
      final png = await receiptImage(date);
      final pdf = pw.Document();
      pdf.addPage(pw.Page(build: (_) => pw.Image(pw.MemoryImage(png))));
      final rows = <Json>[];
      for (final (mime, bytes) in [
        ('image/png', png),
        ('application/pdf', await pdf.save()),
      ]) {
        final text = await receiptBody({
          'mimeType': mime,
          'body': {'size': bytes.length, 'attachmentId': 'fixture'},
        }, attachment: (_) async => {'data': base64Url.encode(bytes)});
        final row = parseReceipt(text);
        expect(row?['eligible'], true, reason: '$mime OCR: $text');
        expect(row?['merchant'], 'Petronas');
        expect(row?['category'], 'Transport');
        expect(row?['date'], date);
        expect(row?['amount'], '50.00');
        expect(row?['direction'], 'expense');
        rows.add(row!);
      }
      final api = ApiService(base: base);
      addTearDown(api.close);
      final random = Random.secure();
      final password = base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      await api.authenticate(
        'Receipt QA',
        'receipt${today.microsecondsSinceEpoch}@example.org',
        password,
      );
      addTearDown(api.logout);
      final cycle = await api.saveCycle({
        'income_amount': 590,
        'opening_balance': 590,
        'protected_savings': 100,
        'start_date': iso(today.subtract(const Duration(days: 1))),
        'next_payday': iso(today.add(const Duration(days: 19))),
      });
      Future<void> verifyBalance(int cash, int received) async {
        final profile = Profile.fromJson(await api.insights());
        expect(profile.balance, cash);
        expect(profile.received, received);
      }

      final conflict = throwsA(
        isA<ApiError>().having((e) => e.status, 'status', 409),
      );
      // Two representations of the same message share one fingerprint.
      Future<Json> expense(Json row) => api.budget('receipts', {
        'cycle_id': cycle['cycle_id'],
        'fingerprint': 'a' * 64,
        'expense_date': row['date'],
        'category': row['category'],
        'amount': row['amount'],
      });
      await verifyBalance(59000, 0);
      await expense(rows.first);
      await verifyBalance(54000, 0);
      await expectLater(expense(rows.last), conflict);
      await verifyBalance(54000, 0);
      final credit = parseReceipt(
        'Payment received RM 10.25\nPayer: Campus\n$date',
      )!;
      expect(credit['eligible'], true);
      expect(credit['direction'], 'income');
      Future<Json> income() => api.budget('income', {
        'cycle_id': cycle['cycle_id'],
        'fingerprint': 'b' * 64,
        'received_on': credit['date'],
        'payer': credit['merchant'],
        'amount': credit['amount'],
      });
      await income();
      await verifyBalance(55025, 1025);
      await expectLater(income(), conflict);
      await verifyBalance(55025, 1025);
    },
  );
}
