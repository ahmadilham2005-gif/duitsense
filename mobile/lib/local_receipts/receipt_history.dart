import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../device_lock.dart';
import '../language.dart';
import '../profiling/api_service.dart';
import 'phone_receipts.dart';
import 'photo_input.dart';

void _message(BuildContext context, String text) {
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr(text))));
  }
}

Future<void> openOfflineHistory(BuildContext context, ApiService api) async {
  try {
    final user = await api.offlineOwner();
    if (!context.mounted) return;
    if (user == null) {
      _message(context, 'Sign in once on this phone to use offline receipts.');
      return;
    }
    if (!await verifyDevice()) {
      if (context.mounted) {
        _message(context, 'Unlock this device to view receipts.');
      }
      return;
    }
    if (await api.offlineOwner() != user || !context.mounted) return;
    await openHistory(context, api, user, offline: true);
  } catch (_) {
    if (context.mounted) _message(context, 'Could not unlock receipts.');
  }
}

Future<void> openHistory(
  BuildContext context,
  ApiService api,
  int user, {
  bool offline = false,
}) async {
  await Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => _History(api, user, offline)));
}

class _History extends StatefulWidget {
  final ApiService api;
  final int user;
  final bool offline;
  const _History(this.api, this.user, this.offline);
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  PhoneReceipts? db;
  List<PhotoRecord> photos = [];
  List<Json> history = [];
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final store = await PhoneReceipts.open(widget.api.base, widget.user);
      final local = await store.records();
      if (!mounted) return;
      setState(() {
        db = store;
        photos = local;
        busy = false;
        error = null;
      });
      if (widget.offline) return;
      final data = await widget.api.manualHistory();
      if (!mounted || busy) return;
      final remote = (data['items'] as List).cast<Json>();
      setState(() => history = remote);
      final links = {
        for (final e in remote)
          if (e['request_id'] != null) e['request_id']: e['expense_id'],
      };
      // Recover a lost POST response without posting another expense.
      await perform((s) async {
        for (final row in photos) {
          final expense = links[row.fields['request_id']];
          if (row.expense == null && expense is int) {
            await s.put(
              {...row.fields, 'expense_id': expense},
              await s.image(row),
              id: row.id,
            );
          }
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = db == null
              ? 'Could not open phone storage.'
              : 'Offline. Showing receipts on this phone.';
        });
      }
    }
  }

  Future<void> perform(Future<void> Function(PhoneReceipts) action) async {
    final store = db;
    if (busy || store == null) return;
    setState(() => busy = true);
    try {
      await action(store);
      final entries = await store.records();
      if (mounted) setState(() => photos = entries);
    } catch (e) {
      if (mounted) {
        _message(
          context,
          e is ReceiptError ? e.message : 'Could not complete operation. Check the file, passphrase and phone storage.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> password(bool writing) async {
    final form = GlobalKey<FormState>();
    String value = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Receipt backup')),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr(
                    'Choose a local folder outside DuitSense. Keep your passphrase safe. It cannot be reset.',
                  ),
                ),
                TextFormField(
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: tr('Backup passphrase'),
                  ),
                  onChanged: (s) => value = s,
                  validator: (s) => value.trim().length < 12
                      ? tr('Use at least 12 characters.')
                      : null,
                ),
                if (writing)
                  TextFormField(
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: tr('Repeat passphrase'),
                    ),
                    validator: (s) =>
                        s != value ? tr('Passphrases differ.') : null,
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, value);
            },
            child: Text(tr(writing ? 'Export' : 'Restore')),
          ),
        ],
      ),
    );
  }

  Future<void> backup(PhoneReceipts store) async {
    final groups = <List<PhotoRecord>>[];
    int size = 0;
    for (final r in photos) {
      if (groups.isEmpty || size + r.size + 65544 > backupLimit) {
        groups.add([]);
        size = 0;
      }
      groups.last.add(r);
      size += r.size + 65544;
    }
    int? selected = 0;
    if (groups.length > 1) {
      selected = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(tr('Export each part separately')),
          children: [
            for (var i = 0; i < groups.length; i++)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, i),
                child: Text(
                  '${i + 1}/${groups.length} · ${groups[i].first.fields["date"]} · ${groups[i].length}',
                ),
              ),
          ],
        ),
      );
    }
    if (selected == null || !mounted) return;
    final pass = await password(true);
    if (pass == null) return;
    final bytes = await store.export(groups[selected], pass);
    if (!mounted) return;
    final ok = await receiptChannel.invokeMethod<bool>('export', {
      'data': bytes,
    });
    if (mounted && ok == true) _message(context, 'Encrypted backup saved.');
  }

  Future<void> restore(PhoneReceipts store) async {
    final data = await receiptChannel.invokeMethod<Uint8List>('import');
    if (data == null || !mounted) return;
    final pass = await password(false);
    if (pass == null) return;
    final count = await store.restore(data, pass);
    if (mounted) _message(context, '${tr("Receipts restored")}: $count');
  }

  Future<void> edit(PhoneReceipts store, Json details, PhotoRecord? old) async {
    Uint8List? photo;
    bool picking = false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, rebuild) => PopScope(
          canPop: !picking,
          child: AlertDialog(
            title: Text(tr(old == null ? 'Attach receipt' : 'Replace receipt')),
            content: SingleChildScrollView(
              child: PhotoInput(
                value: photo,
                disabled: picking,
                onBusy: (v) => rebuild(() => picking = v),
                onChanged: (v) => rebuild(() => photo = v),
              ),
            ),
            actions: [
              TextButton(
                onPressed: picking ? null : () => Navigator.pop(ctx),
                child: Text(tr('Cancel')),
              ),
              FilledButton(
                onPressed: picking || photo == null
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(tr('Save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true && photo != null) {
      await store.put(details, photo!, id: old?.id);
    }
  }

  Future<void> remove(PhoneReceipts store, PhotoRecord row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Remove receipt?')),
        content: Text(
          tr(
            'Only the phone copy will be deleted. The expense stays unchanged.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Remove')),
          ),
        ],
      ),
    );
    if (ok == true) await store.remove(row);
  }

  Widget tile(Json details, PhotoRecord? row) {
    final title = details['merchant'] ?? details['category'];
    final amount =
        double.tryParse(details['amount'].toString())?.toStringAsFixed(2) ??
        '—';
    final subtitle = '${details["date"]} · RM $amount\n${details["category"]}';
    return ListTile(
      leading: Icon(row == null ? Icons.receipt_outlined : Icons.attachment),
      title: Text(title),
      subtitle: Text(
        details['expense_id'] == null
            ? '$subtitle · ${tr("Awaiting expense link")}'
            : subtitle,
      ),
      onTap: busy
          ? null
          : () => perform((s) async {
              if (row == null) {
                await edit(s, details, null);
                return;
              }
              final data = await s.image(row);
              if (mounted) await zoomPhoto(context, data);
            }),
      trailing: row == null
          ? IconButton(
              tooltip: tr('Attach receipt'),
              icon: const Icon(Icons.add_a_photo_outlined),
              onPressed: busy
                  ? null
                  : () => perform((s) => edit(s, details, null)),
            )
          : PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (op) => perform(
                (s) => op == 'replace' ? edit(s, details, row) : remove(s, row),
              ),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'replace',
                  child: Text(tr('Replace receipt')),
                ),
                PopupMenuItem(
                  value: 'remove',
                  child: Text(tr('Remove receipt')),
                ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final byRequest = {
      for (final e in history)
        if (e['request_id'] != null) e['request_id']: e['expense_id'],
    };
    final linked = {
      for (final p in photos) p.expense ?? byRequest[p.fields['request_id']],
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr(
            widget.offline ? 'Offline receipts' : 'Expense history & receipts',
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              tr(
                'Receipt photos stay on this device. Select a receipt to zoom.',
              ),
            ),
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: busy || photos.isEmpty
                      ? null
                      : () => perform(backup),
                  icon: const Icon(Icons.save_alt),
                  label: Text(tr('Export encrypted backup')),
                ),
                TextButton.icon(
                  onPressed: busy || db == null ? null : () => perform(restore),
                  icon: const Icon(Icons.restore),
                  label: Text(tr('Restore backup')),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null) Text(tr(error!)),
            if ((db?.unreadable ?? 0) > 0)
              Text(tr('Some receipts are unreadable and have been preserved.')),
            if (photos.isEmpty && !busy)
              Text(tr('No receipts saved on this phone.')),
            for (final p in photos)
              tile({
                ...p.fields,
                'expense_id': p.expense ?? byRequest[p.fields['request_id']],
              }, p),
            if (history.any((e) => !linked.contains(e['expense_id']))) ...[
              const Divider(),
              Text(
                tr('Expenses without a receipt'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final e in history)
                if (!linked.contains(e['expense_id']))
                  tile({
                    'expense_id': e['expense_id'],
                    'date': e['expense_date'],
                    'merchant': e['merchant'],
                    'category': e['category'],
                    'amount': e['amount'],
                    'request_id': e['request_id'],
                  }, null),
            ],
          ],
        ),
      ),
    );
  }
}
