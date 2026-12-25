import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../profiling/api_service.dart';

const receiptChannel = MethodChannel('duitsense/local-receipts');
const maxPhoto = 6 * 1024 * 1024;
const backupLimit = 16 * 1024 * 1024;
Uint8List randomBytes(int length) {
  final rng = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
}

String newRequest() =>
    randomBytes(16).map((v) => v.toRadixString(16).padLeft(2, '0')).join();

class ReceiptError implements Exception {
  final String message;
  const ReceiptError(this.message);
}

class PhotoRecord {
  final Json fields;
  PhotoRecord(this.fields);
  String get id => fields['id'];
  int? get expense => fields['expense_id'];
  String get title => fields['merchant'] ?? fields['category'];
  int get size => fields['size'];
}

Uint8List _frame(Uint8List bytes) {
  final prefix = ByteData(4)..setUint32(0, bytes.length);
  return (BytesBuilder(copy: false)
        ..add(prefix.buffer.asUint8List())
        ..add(bytes))
      .takeBytes();
}

class _Reader {
  final Uint8List data;
  int offset = 0;
  _Reader(this.data);
  Uint8List read(int max) {
    if (offset + 4 > data.length) throw const FormatException();
    final count = ByteData.sublistView(data).getUint32(offset);
    offset += 4;
    if (count == 0 || count > max || offset + count > data.length) {
      throw const FormatException();
    }
    offset += count;
    return Uint8List.sublistView(data, offset - count, offset);
  }
}

// A document database with one atomically replaced file per receipt.
// The encrypted header can be read without loading the photo into memory.
// Neither the filename nor the directory contains a readable expense ID.
class PhoneReceipts {
  final Directory directory;
  final String owner;
  final Uint8List _key;
  PhoneReceipts(this.directory, this.owner, this._key);
  static const _secrets = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static Future<PhoneReceipts> open(String base, int user) async {
    final scope = sha256.convert(utf8.encode('v1/$base/$user')).toString();
    final root = await receiptChannel.invokeMethod<String>('directory');
    if (root == null) throw const ReceiptError('Phone storage unavailable.');
    final dir = await Directory('$root/$scope').create(recursive: true);
    final name = 'receipt.key.$scope';
    var stored = await _secrets.read(key: name);
    if (stored == null) {
      if (await dir.list().any((f) => f.path.endsWith('.dsr'))) {
        throw const ReceiptError(
          'Device key unavailable. Keep your encrypted backup.',
        );
      }
      stored = base64Encode(randomBytes(32));
      await _secrets.write(key: name, value: stored);
      if (await _secrets.read(key: name) != stored) {
        throw const ReceiptError('Could not protect receipts.');
      }
    }
    return PhoneReceipts(dir, scope, base64Decode(stored));
  }

  File _file(String id) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) throw const FormatException();
    return File('${directory.path}/$id.dsr');
  }

  Future<void> checkSpace(int bytes) async {
    final free = await receiptChannel.invokeMethod<int>('free');
    if (free == null || free < bytes + 2 * 1024 * 1024) {
      throw const ReceiptError(
        'Not enough phone storage. Free space and retry.',
      );
    }
  }

  Future<Uint8List> _crypt(
    String method,
    Uint8List input,
    String purpose, [
    Uint8List? key,
  ]) async {
    final result = await receiptChannel.invokeMethod<Uint8List>(method, {
      'key': key ?? _key,
      'data': input,
      'aad': 'duitsense/v1/$owner/$purpose',
    });
    if (result == null) throw const FormatException();
    return result;
  }

  Future<PhotoRecord> _header(File file) async {
    final h = await file.open();
    try {
      final size = ByteData.sublistView(await h.read(4)).getUint32(0);
      if (size < 28 || size > 65536) throw const FormatException();
      final id = file.uri.pathSegments.last.split('.').first;
      final bytes = await _crypt('open', await h.read(size), 'metadata/$id');
      final row = PhotoRecord(jsonDecode(utf8.decode(bytes)) as Json);
      if (row.id != id ||
          row.fields['owner'] != owner ||
          await h.length() != 4 + size + row.size + 28) {
        throw const FormatException();
      }
      return row;
    } finally {
      await h.close();
    }
  }

  int unreadable = 0;
  Future<List<PhotoRecord>> records() async {
    final result = <PhotoRecord>[];
    unreadable = 0;
    await for (final f in directory.list(followLinks: false)) {
      if (f is File && f.path.endsWith('.dsr')) {
        try {
          result.add(await _header(f));
        } catch (_) {
          unreadable++;
        }
      }
    }
    return result
      ..sort((a, b) => b.fields['date'].toString().compareTo(a.fields['date']));
  }

  Future<Uint8List> image(PhotoRecord row) async {
    final f = _file(row.id);
    if (await f.length() > maxPhoto + 65568) throw const FormatException();
    final bytes = await f.readAsBytes();
    final reader = _Reader(bytes)..read(65536);
    final raw = await _crypt(
      'open',
      Uint8List.sublistView(bytes, reader.offset),
      'photo/${row.id}',
    );
    if (raw.length != row.size ||
        sha256.convert(raw).toString() != row.fields['hash']) {
      throw const FormatException();
    }
    return raw;
  }

  Future<PhotoRecord> put(Json details, Uint8List jpeg, {String? id}) async {
    if (jpeg.length < 4 ||
        jpeg.length > maxPhoto ||
        jpeg.first != 255 ||
        jpeg[1] != 216 ||
        jpeg.last != 217) {
      throw const ReceiptError('Choose a readable photo under 6 MB.');
    }
    await checkSpace(jpeg.length + 65568);
    final key = id ?? newRequest();
    final now = DateTime.now().toUtc().toIso8601String();
    final row = PhotoRecord({
      ...details,
      'id': key,
      'owner': owner,
      'size': jpeg.length,
      'type': 'image/jpeg',
      'hash': sha256.convert(jpeg).toString(),
      'created': details['created'] ?? now,
      'updated': now,
    });
    final header = await _crypt(
      'seal',
      utf8.encode(jsonEncode(row.fields)),
      'metadata/$key',
    );
    if (header.length > 65536) throw const FormatException();
    final photo = await _crypt('seal', jpeg, 'photo/$key');
    final target = _file(key);
    final temp = File('${target.path}.${newRequest()}.tmp');
    try {
      final data =
          (BytesBuilder(copy: false)
                ..add(_frame(header))
                ..add(photo))
              .takeBytes();
      await temp.writeAsBytes(data, flush: true);
      if (sha256.convert(await temp.readAsBytes()) != sha256.convert(data)) {
        throw const FormatException();
      }
      await temp.rename(target.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
    return row;
  }

  Future<void> remove(PhotoRecord row) async {
    await _file(row.id).delete();
  }

  Future<Uint8List> _derive(String password, Uint8List salt) async {
    if (password.length < 12) {
      throw const ReceiptError('Use at least 12 characters.');
    }
    return (await receiptChannel.invokeMethod<Uint8List>('derive', {
      'password': password,
      'salt': salt,
    }))!;
  }

  // DSR1 + salt + AES-GCM encrypted, length-prefixed metadata and JPEG pairs.
  Future<Uint8List> export(List<PhotoRecord> rows, String password) async {
    final salt = randomBytes(16);
    final key = await _derive(password, salt);
    final body = BytesBuilder(copy: false);
    for (final row in rows) {
      if (body.length + row.size + 65544 > backupLimit) {
        throw const ReceiptError('Select fewer receipts for this backup.');
      }
      body.add(_frame(utf8.encode(jsonEncode(row.fields))));
      body.add(_frame(await image(row)));
    }
    final sealed = await _crypt('seal', body.takeBytes(), 'backup', key);
    return (BytesBuilder(copy: false)
          ..add(ascii.encode('DSR1'))
          ..add(salt)
          ..add(sealed))
        .takeBytes();
  }

  Future<int> restore(Uint8List data, String password) async {
    if (data.length < 49 ||
        data.length > backupLimit + 48 ||
        ascii.decode(data.sublist(0, 4)) != 'DSR1') {
      throw const FormatException();
    }
    final key = await _derive(password, data.sublist(4, 20));
    final plain = await _crypt(
      'open',
      Uint8List.sublistView(data, 20),
      'backup',
      key,
    );
    final reader = _Reader(plain);
    final existing = await records();
    if (unreadable > 0) {
      throw const ReceiptError(
        'Some local records are unreadable. Restore stopped.',
      );
    }
    final ids = existing.map((r) => r.id).toSet();
    final expenses = existing.map((r) => r.expense).whereType<int>().toSet();
    final requests = existing
        .map((r) => r.fields['request_id'])
        .whereType<String>()
        .toSet();
    final pending = <(PhotoRecord, Uint8List)>[];
    while (reader.offset < plain.length) {
      final row = PhotoRecord(
        jsonDecode(utf8.decode(reader.read(65536))) as Json,
      );
      final jpeg = reader.read(maxPhoto);
      _file(row.id);
      if (row.fields['owner'] != owner ||
          row.size != jpeg.length ||
          row.fields['hash'] != sha256.convert(jpeg).toString()) {
        throw const FormatException();
      }
      final request = row.fields['request_id'];
      if (!ids.add(row.id) ||
          (row.expense != null && !expenses.add(row.expense!)) ||
          (request != null && !requests.add(request))) {
        continue;
      }
      pending.add((row, jpeg));
    }
    await checkSpace(pending.fold<int>(0, (n, e) => n + e.$2.length + 65568));
    for (final (row, jpeg) in pending) {
      await put(row.fields, jpeg, id: row.id);
    }
    return pending.length;
  }
}
