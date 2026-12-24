import 'dart:typed_data';

import '../language.dart';

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../device_lock.dart';
import '../glass.dart';
import '../preferences.dart';
import '../profiling/api_service.dart';
import '../profiling/profile.dart';
import 'dashboard_screen.dart';

Future<void> tools(
  BuildContext context,
  DashboardScreen home,
  String section,
) async {
  final result = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (_) =>
          AccountTools(home.api!, home.account, section, profile: home.data),
    ),
  );
  if (result != null && context.mounted) Navigator.pop(context, result);
}

class AccountTools extends StatefulWidget {
  const AccountTools(
    this.api,
    this.account,
    this.section, {
    super.key,
    this.profile,
  });
  final ApiService api;
  final Json account;
  final Profile? profile;
  final String section;
  @override
  State<AccountTools> createState() => _AccountToolsState();
}

const categoryIcons = [
  Icons.category_outlined,
  Icons.restaurant,
  Icons.directions_bus,
  Icons.shopping_bag_outlined,
  Icons.school_outlined,
  Icons.home_outlined,
];
const categoryColours = [
  Colors.teal,
  Colors.indigo,
  Colors.orange,
  Colors.purple,
  Colors.blue,
  Colors.pink,
];

class _AccountToolsState extends State<AccountTools> {
  ApiService get api => widget.api;
  bool get mfa => widget.account['mfa'] == true;
  final message = TextEditingController();
  bool busy = false;
  bool changed = false;
  List<Json> items = [];
  String? error;
  @override
  void initState() {
    super.initState();
    if (['categories', 'security'].contains(widget.section)) run(reload);
  }

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final result = await api.settings(
      widget.section == 'categories' ? 'categories' : 'sessions',
    );
    items = (result['items'] as List).cast<Json>();
  }

  void done(String value) {
    if (mounted) Navigator.pop(context, value);
  }

  void notify(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr(value))));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        error = e is ApiError ? e.message : 'Could not complete this action. Check the file or device settings.';
        notify(error!);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String detail, String button) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr(title)),
            content: SingleChildScrollView(child: Text(tr(detail))),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Cancel')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr(button)),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<Json?> approval(
    String title, {
    bool otp = false,
    String? setup,
    String? phrase,
  }) async {
    if (!mounted) return null;
    String password = '', code = '', typed = '';
    return showDialog<Json>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(tr(title)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (setup != null) ...[
                  Text(
                    tr(
                      'Enter this key in your authenticator. Keep it private and store it securely for recovery.',
                    ),
                  ),
                  SelectableText(setup),
                  const SizedBox(height: 12),
                ],
                TextField(
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: tr('Current password'),
                  ),
                  onChanged: (v) => update(() => password = v),
                ),
                if (otp)
                  TextField(
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: InputDecoration(
                      labelText: tr('Authenticator code'),
                    ),
                    onChanged: (v) => update(() => code = v),
                  ),
                if (phrase != null)
                  TextField(
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: tr('Type $phrase to confirm'),
                    ),
                    onChanged: (v) => update(() => typed = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed:
                  password.isEmpty ||
                      otp && code.length != 6 ||
                      phrase != null && typed != phrase
                  ? null
                  : () => Navigator.pop(ctx, {
                      'password': password,
                      if (otp) 'code': code,
                    }),
              child: Text(tr('Confirm')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> factor() async {
    final credentials = await approval(
      mfa ? 'Disable two-factor sign-in' : 'Set up two-factor sign-in',
      otp: mfa,
    );
    if (credentials == null) return;
    if (mfa) {
      await api.settings('factor/disable', body: credentials);
    } else {
      final result = await api.settings('factor/start', body: credentials);
      final verify = await approval(
        'Verify your authenticator',
        otp: true,
        setup: result['key'],
      );
      if (verify == null) return;
      await api.settings('factor/enable', body: verify);
    }
    done('refresh');
  }

  Future<void> erase(String action, String title, String detail) async {
    if (!await confirm(title, detail, 'Continue')) return;
    final credentials = await approval(
      title,
      otp: mfa,
      phrase: action.toUpperCase(),
    );
    if (credentials == null) return;
    await api.settings('erase', body: {...credentials, 'confirm': action});
    if (action == 'account') {
      try {
        final key = display.key;
        if (key != null) {
          await (await SharedPreferences.getInstance()).remove(key);
        }
      } finally {
        done('logout');
      }
    } else {
      done('refresh');
    }
  }

  Future<void> backup() async {
    final credentials = await approval('Create encrypted backup');
    if (credentials == null) return;
    final result = await api.settings('backup', body: credentials);
    if (!mounted) return;
    final saved = await FilePicker.saveFile(
      fileName: 'DuitSense-${iso(todayMY())}.dsbackup',
      bytes: utf8.encode(result['file']),
    );
    if (saved != null) notify('Backup saved');
  }

  Future<void> readFile(bool restore) async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || !mounted) return;
    final file = files.single;
    if ((await file.length() ?? 0) > (restore ? 12000000 : 1000000)) {
      throw const ApiError('File too large.');
    }
    final payload = {
      'file': utf8.decode(await file.readAsBytes()),
      if (!restore) 'cycle_id': widget.profile!.cycle['cycle_id'],
    };
    final path = restore ? 'restore' : 'import';
    final result = await api.settings(path, body: payload);
    if (restore) {
      if (!await confirm(
        'Replace financial data?',
        "${result['date']} · ${result['cycles']} cycles · ${result['expenses']} expenses · ${result['bills']} bills\n\nYour existing cycles, bills, categories and expenses will be replaced. Alert history will be cleared. This cannot be undone.",
        'Continue',
      )) {
        return;
      }
      final credentials = await approval(
        'Restore backup',
        otp: mfa,
        phrase: 'RESTORE',
      );
      if (credentials == null) return;
      await api.settings(path, body: {...payload, 'approval': credentials});
    } else {
      if (result['count'] == 0) {
        notify('No new expenses in the current cycle.');
        return;
      }
      if (!await confirm(
        'Import expenses?',
        "${result['count']} new · RM ${result['total']}\n${result['skipped']} skipped (duplicates, bills or outside this cycle)\n\n${(result['preview'] as List).join('\n')}",
        'Import',
      )) {
        return;
      }
      await api.settings(path, body: {...payload, 'confirm': true});
    }
    done('refresh');
  }

  Future<void> report() async {
    final bytes = await financialReport(widget.profile!);
    if (mounted) {
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'DuitSense-${iso(todayMY())}.pdf',
      );
    }
  }

  Future<void> edit([Json? old]) async {
    var name = old?['name'] as String? ?? '';
    int icon = old?['icon'] ?? 0, colour = old?['colour'] ?? 0;
    final result = await showDialog<Json>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(old == null ? tr('Add category') : tr('Edit category')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 50,
                  onChanged: (v) => update(() => name = v.trim()),
                  decoration: InputDecoration(labelText: tr('Name')),
                ),
                Wrap(
                  children: [
                    for (var i = 0; i < 6; i++)
                      IconButton(
                        tooltip: [
                          'General',
                          'Food',
                          'Travel',
                          'Shopping',
                          'Study',
                          'Home',
                        ][i],
                        onPressed: () => update(() => icon = i),
                        icon: Icon(
                          categoryIcons[i],
                          color: i == icon ? categoryColours[colour] : null,
                        ),
                        isSelected: i == icon,
                      ),
                  ],
                ),
                Wrap(
                  children: [
                    for (var i = 0; i < 6; i++)
                      IconButton(
                        tooltip: [
                          'Teal',
                          'Indigo',
                          'Orange',
                          'Purple',
                          'Blue',
                          'Pink',
                        ][i],
                        onPressed: () => update(() => colour = i),
                        icon: Icon(
                          i == colour ? Icons.check_circle : Icons.circle,
                          color: categoryColours[i],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: name.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, {
                      ...?old,
                      'name': name,
                      'icon': icon,
                      'colour': colour,
                    }),
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
    if (result != null) await saveCategory(result);
  }

  Future<void> saveCategory(Json value) async {
    await api.settings('categories', body: value);
    changed = true;
    await reload();
  }

  Widget tile(
    IconData icon,
    String title,
    Future<void> Function() action, {
    String? detail,
    bool danger = false,
  }) {
    final colour = danger ? Theme.of(context).colorScheme.error : null;
    return Card(
      child: ListTile(
        leading: Icon(icon, color: colour),
        title: Text(tr(title), style: TextStyle(color: colour)),
        subtitle: detail == null ? null : Text(tr(detail)),
        trailing: const Icon(Icons.chevron_right),
        onTap: busy ? null : () => run(action),
      ),
    );
  }

  List<Widget> security() => [
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: DropdownButtonFormField<int>(
        decoration: InputDecoration(
          labelText: tr('Lock after leaving the app'),
        ),
        initialValue: display.values['lock'] ?? -1,
        key: ValueKey((display.values['lock'], busy)),
        isExpanded: true,
        items: [
          for (final entry in {
            -1: 'Never',
            0: 'Immediately',
            1: '1 minute',
            5: '5 minutes',
            15: '15 minutes',
          }.entries)
            DropdownMenuItem(value: entry.key, child: Text(tr(entry.value))),
        ],
        onChanged: busy
            ? null
            : (v) => run(() async {
                if (!await verifyDevice()) {
                  throw const ApiError(
                    'Device authentication unavailable or cancelled.',
                  );
                }
                if (mounted) await display.change(context, 'lock', v!);
              }),
      ),
    ),
    Text(
      tr(
        'Uses your device passcode or biometrics. Enabled locks also apply when the app restarts.',
      ),
    ),
    tile(
      Icons.security,
      mfa ? 'Disable two-factor sign-in' : 'Set up two-factor sign-in',
      factor,
      detail:
          'Uses an authenticator app. Changing this signs out other sessions.',
    ),
    const SizedBox(height: 18),
    Text(tr('Active sessions'), style: Theme.of(context).textTheme.titleMedium),
    for (final item in items)
      Card(
        child: ListTile(
          leading: const Icon(Icons.devices),
          title: Text(
            item['current'] ? tr('This device') : tr('Other session'),
          ),
          subtitle: Text(
            DateTime.parse(item['created'])
                .toLocal()
                .toString()
                .split('.')
                .first,
          ),
          trailing: item['current']
              ? null
              : IconButton(
                  tooltip: tr('Sign out session'),
                  icon: const Icon(Icons.logout),
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          if (await confirm(
                            'Sign out session?',
                            'This session will lose API access.',
                            'Sign out',
                          )) {
                            await api.settings(
                              "sessions/${item['id']}",
                              method: 'DELETE',
                            );
                            await reload();
                          }
                        }),
                ),
        ),
      ),
    tile(
      Icons.person_remove_outlined,
      'Delete account',
      () => erase(
        'account',
        'Delete account?',
        'Permanently delete your profile, sessions, feedback, alert preferences, bills, categories, cycles and expenses. Copies previously exported remain outside DuitSense.',
      ),
      danger: true,
    ),
  ];
  List<Widget> data() => [
    if (widget.profile != null) ...[
      tile(
        Icons.picture_as_pdf_outlined,
        'Export PDF report',
        report,
        detail: 'Share a private summary of the current cycle.',
      ),
      tile(
        Icons.upload_file,
        'Import CSV',
        () => readFile(false),
        detail: 'UTF-8 with Date (YYYY-MM-DD), MYR, Category and optional Merchant. Up to 2,000 rows.',
      ),
    ],
    tile(
      Icons.lock_outline,
      'Create encrypted backup',
      backup,
      detail: 'Includes pay cycles, bills, payments, expenses, categories and receipt fingerprints. Keep the file for this account and server.',
    ),
    tile(Icons.restore, 'Restore backup', () => readFile(true)),
    const SizedBox(height: 20),
    Text(tr('Danger zone'), style: Theme.of(context).textTheme.titleMedium),
    tile(
      Icons.delete_outline,
      'Clear transaction history',
      () => erase(
        'history',
        'Clear transaction history?',
        'Delete all expenses, additional income, savings transactions, receipt import history, alerts and forecasts. Bill payments will return to unpaid. Your pay cycles and categories stay.',
      ),
      danger: true,
    ),
    tile(
      Icons.restart_alt,
      'Reset financial data',
      () => erase(
        'reset',
        'Reset financial data?',
        'Permanently delete all cycles, income, savings goals and contributions, categories, bills, payments, expenses, receipt history, alerts and forecasts. Keep your profile and alert settings.',
      ),
      danger: true,
    ),
  ];
  @override
  Widget build(BuildContext context) {
    final title = {
      'data': 'Data management',
      'feedback': 'Send feedback',
      'categories': 'Manage categories',
      'security': 'Privacy & security',
    }[widget.section]!;
    return PopScope(
      canPop: !busy && !changed,
      onPopInvokedWithResult: (popped, result) {
        if (!popped && !busy && changed) done('refresh');
      },
      child: Scaffold(
        appBar: AppBar(title: Text(tr(title))),
        body: Aurora(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    if (busy && ModalRoute.isCurrentOf(context) == true)
                      const LinearProgressIndicator(),
                    if (error != null)
                      Text(
                        tr(error!),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (widget.section == 'security') ...security(),
                    if (widget.section == 'data') ...data(),
                    if (widget.section == 'categories') ...[
                      tile(Icons.add, 'Add category', edit),
                      Text(
                        tr('Archived categories keep historical transactions.'),
                      ),
                      for (final item in items)
                        Card(
                          child: ListTile(
                            onTap: busy ? null : () => run(() => edit(item)),
                            leading: Icon(
                              categoryIcons[item['icon']],
                              color: categoryColours[item['colour']],
                            ),
                            title: Text(item['name']),
                            subtitle: item['archived']
                                ? Text(tr('Archived'))
                                : null,
                            trailing: IconButton(
                              tooltip: item['archived']
                                  ? tr('Restore')
                                  : tr('Archive'),
                              icon: Icon(
                                item['archived']
                                    ? Icons.unarchive_outlined
                                    : Icons.archive_outlined,
                              ),
                              onPressed: busy
                                  ? null
                                  : () => run(
                                      () => saveCategory({
                                        ...item,
                                        'archived': !item['archived'],
                                      }),
                                    ),
                            ),
                          ),
                        ),
                    ],
                    if (widget.section == 'feedback') ...[
                      TextField(
                        controller: message,
                        maxLength: 2000,
                        maxLines: 6,
                        decoration: InputDecoration(
                          labelText: tr('Feedback or problem report'),
                        ),
                      ),
                      Text(
                        tr(
                          'Saved with your account for the project team. Do not include passwords or private financial details.',
                        ),
                      ),
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => run(() async {
                                if (message.text.trim().isEmpty) return;
                                await api.settings(
                                  'feedback',
                                  body: {'message': message.text.trim()},
                                );
                                notify('Feedback sent');
                                if (context.mounted) Navigator.pop(context);
                              }),
                        child: Text(tr('Send feedback')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<Uint8List> financialReport(Profile data) async {
  final doc = pw.Document();

  doc.addPage(
    pw.MultiPage(
      build: (_) => [
        pw.Text(
          'DuitSense',
          style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          "${tr('Financial report')} | ${iso(todayMY())} | ${tr('Payday')} ${iso(data.payday)}",
        ),
        pw.SizedBox(height: 24),
        for (final item in {
          'Current balance': data.balance,
          'Spendable': data.spendable,
          'Safe daily limit': data.daily,
          'Protected savings': data.inputs['protected_savings_cents'],
          'Outstanding bills': data.inputs['upcoming_bills_cents'],
          if (data.forecast != null)
            'Normal payday estimate': data.forecast!['projected_balance_cents'],
        }.entries)
          pw.Padding(
            padding: const pw.EdgeInsets.all(5),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [pw.Text(tr(item.key)), pw.Text(rm(item.value))],
            ),
          ),
        pw.SizedBox(height: 18),
        pw.Text(tr('Spending by category')),
        for (final row in data.categories)
          pw.Padding(
            padding: const pw.EdgeInsets.all(5),
            child: pw.Text("${row['category']}   ${rm(row['amount_cents'])}"),
          ),
      ],
    ),
  );
  return doc.save();
}
