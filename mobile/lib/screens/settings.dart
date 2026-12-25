import '../profiling/profile.dart';
import '../language.dart';

import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'account_tools.dart';

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;

import 'receipt_screen.dart';
import '../brand.dart';

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../glass.dart';
import '../preferences.dart';
import '../profiling/api_service.dart';
import 'alert_history.dart';
import 'dashboard_screen.dart';

class Initials extends StatelessWidget {
  const Initials(this.name, this.radius, {super.key, this.avatar});
  final String? avatar;
  final String name;
  final double radius;
  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: const Color(0xff42f0c1),
    backgroundImage: avatar == null ? null : MemoryImage(base64Decode(avatar!)),
    child: avatar != null
        ? null
        : Text(
            name
                .trim()
                .split(RegExp(r'\s+'))
                .where((s) => s.isNotEmpty)
                .take(2)
                .map((s) => s.characters.first)
                .join()
                .toUpperCase(),
            style: TextStyle(
              color: const Color(0xff101936),
              fontWeight: FontWeight.w800,
              fontSize: radius * .76,
            ),
          ),
  );
}

class Settings extends StatelessWidget {
  const Settings(this.home, {super.key, this.refreshAlerts});
  final VoidCallback? refreshAlerts;
  final DashboardScreen home;

  Widget page(String title, List<Widget> Function(BuildContext) content) =>
      Scaffold(
        appBar: AppBar(
          title: ListenableBuilder(
            listenable: display,
            builder: (_, child) => Text(tr(title)),
          ),
        ),
        body: Aurora(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListenableBuilder(
                  listenable: display,
                  builder: (context, _) => ListView(
                    padding: const EdgeInsets.all(18),
                    children: content(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final api = home.api;
    final uid = home.userId;
    void finish(String action) => Navigator.pop(context, action);
    void open(String title, List<Widget> Function(BuildContext) content) =>
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => page(title, content)),
        );
    Widget row(
      IconData icon,
      String title,
      VoidCallback tap, [
      String? detail,
    ]) => Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(tr(title)),
        subtitle: detail == null ? null : Text(tr(detail)),
        trailing: const Icon(Icons.chevron_right),
        onTap: tap,
      ),
    );
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 22, 0, 6),
      child: Text(
        tr(title),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget toggle(
      BuildContext ctx,
      String title,
      String key,
      bool value, [
      String? note,
    ]) => Card(
      child: SwitchListTile(
        title: Text(tr(title)),
        subtitle: note == null ? null : Text(tr(note)),
        value: value,
        onChanged: (v) => display.change(ctx, key, v),
      ),
    );
    Widget choices(
      BuildContext ctx,
      String key,
      String value,
      Map<String, String> options,
    ) => Card(
      child: Column(
        children: [
          for (final item in options.entries)
            ListTile(
              title: Text(tr(item.value)),
              selected: value == item.key,
              trailing: value == item.key
                  ? const Icon(Icons.check_circle_outline)
                  : null,
              onTap: () => display.change(ctx, key, item.key),
            ),
        ],
      ),
    );
    return page(
      'Settings',
      (_) => [
        GlassPanel(
          deep: true,
          child: CustomPaint(
            painter: const BrandWaves(),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Initials(home.name, 34, avatar: home.account['avatar']),
                  const SizedBox(height: 10),
                  Text(
                    home.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    home.account['email'] ??
                        tr('Read-only demo · temporary preferences'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  if (api != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xff42f0c1),
                      ),
                      onPressed: () async {
                        final saved = await Navigator.push<bool>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => EditProfile(api, home.account),
                          ),
                        );
                        if (saved == true && context.mounted) finish('refresh');
                      },
                      child: Text(tr('Edit profile & password')),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (api != null) ...[
          section('Account'),
          row(
            Icons.shield_outlined,
            'Privacy & security',
            () => tools(context, home, 'security'),
          ),
        ],
        section('Financial settings'),
        if (api != null) ...[
          row(
            Icons.calendar_month_outlined,
            'Edit pay cycle',
            () => finish('edit'),
            'Income, dates, protected savings and safety buffer · MYR',
          ),
          row(
            Icons.add_circle_outline,
            'Start new pay cycle',
            () => finish('new'),
          ),
          row(
            Icons.category_outlined,
            'Manage categories',
            () => tools(context, home, 'categories'),
          ),
          row(
            Icons.wallet_outlined,
            'Default payment method',
            () => open(
              'Default payment method',
              (ctx) => [
                choices(ctx, 'payment', display.values['payment'] ?? '', {
                  '': 'Unspecified',
                  'Cash': 'Cash',
                  'Card': 'Card',
                  'E-wallet': 'E-wallet',
                  'Bank transfer': 'Bank transfer',
                }),
              ],
            ),
            display.values['payment'] ?? 'Unspecified',
          ),
        ],
        row(
          Icons.timeline,
          'Payday forecast',
          () => open(
            'Payday forecast',
            (ctx) => [
              Text(
                tr(
                  'DuitSense averages up to seven completed days of spending. It subtracts projected spending and upcoming bills from your balance, then checks whether you can keep your protected savings. Careful assumes 20% less spending and excessive assumes 25% more.',
                ),
              ),
              section('Forecast period'),
              choices(ctx, 'period', display.values['period'] ?? 'payday', {
                'payday': 'Until payday',
                for (final days in [7, 14, 30, 90]) '$days': '$days days',
              }),
              Text(
                tr(
                  'Forecasts stop at payday because the next cycle’s income and bills are unknown.',
                ),
              ),
              section('Dashboard scenario'),
              choices(ctx, 'scenario', display.scenario, {
                'careful': 'Careful',
                'normal': 'Normal',
                'excessive': 'Excessive',
              }),
              Text(
                tr(
                  'This changes the dashboard estimate. Alerts still use normal spending.',
                ),
              ),
              toggle(
                ctx,
                'Include recurring bills',
                'recurring',
                display.values['recurring'] != false,
                'One-time bills always count.',
              ),
              if (api != null)
                row(
                  Icons.payments_outlined,
                  'Expected income',
                  () => editIncome(ctx),
                  incomeSummary(),
                ),
              toggle(
                ctx,
                'Spending profile tips',
                'tips',
                display.recommendations,
              ),
            ],
          ),
        ),
        if (api != null && uid != null)
          row(
            Icons.notifications_outlined,
            'Notifications & quiet hours',
            () => AlertHistory.preferences(
              context,
              api,
              uid,
              refreshAlerts ?? () {},
            ),
          ),
        section('App preferences'),
        row(
          Icons.language,
          'Language',
          () => open(
            'Language',
            (ctx) => [
              choices(ctx, 'language', display.values['language'] ?? 'en', {
                'en': 'English',
                'ms': 'Bahasa Melayu',
              }),
            ],
          ),
          display.values['language'] == 'ms' ? 'Bahasa Melayu' : 'English',
        ),
        toggle(
          context,
          'Hide amounts',
          'hidden',
          display.hidden,
          'Conceal dashboard amounts and financial summaries across tabs.',
        ),
        row(
          Icons.palette_outlined,
          'Appearance',
          () => open(
            'Appearance',
            (ctx) => [
              section('Theme'),
              choices(ctx, 'theme', display.mode.name, {
                'system': 'Follow system',
                'light': 'Light',
                'dark': 'Dark',
              }),
              toggle(
                ctx,
                'Round dashboard amounts',
                'whole',
                display.values['whole'] == true,
                'Show whole ringgit. Calculations still use sen.',
              ),
              section('Accessibility'),
              toggle(ctx, 'Larger text', 'large', display.larger),
              toggle(ctx, 'Reduce motion', 'motion', display.reduced),
            ],
          ),
          display.mode.name,
        ),
        section('Data & support'),
        if (api != null)
          row(
            Icons.folder_outlined,
            'Data management',
            () => tools(context, home, 'data'),
            'PDF, CSV, backup and restore',
          ),
        if (api != null)
          row(
            Icons.chat_bubble_outline,
            'Send feedback',
            () => tools(context, home, 'feedback'),
          ),
        if (api != null &&
            !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.android))
          row(Icons.mail_outline, 'Review email receipts', () async {
            final saved = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => ReceiptScreen(api, home.data.cycle['cycle_id'],cycleStart:home.data.cycle['start_date']),
              ),
            );
            if (saved == true && context.mounted) finish('refresh');
            if (saved == false && context.mounted) finish('logout');
          }),
        if (api != null)
          row(
            Icons.copy_outlined,
            'Export expenses',
            () => export(context, api),
            'Copy CSV for all pay cycles',
          ),
        row(
          Icons.help_outline,
          'Help & about',
          () => open(
            'Help & about',
            (_) => [
              for (final item in {
                'How do I set my budget?': 'Edit your pay cycle to set the opening balance, dates, protected savings and buffer. The daily limit adjusts as you spend.',
                'How do I record spending?': 'Use Expense for purchases. Add upcoming commitments under Bills and mark them paid there. On Android and iOS, review email receipts in the expenses tab before saving.',
                'What does confidence mean?': 'The forecast uses up to seven completed days of spending. Confidence reflects history length, not the probability of reaching payday.',
                'Where are my settings saved?': 'Account details, pay cycles and alert preferences are on the server. Display preferences are stored on this device for each account.',
                'How do I report a problem?': 'Use Send feedback with the app version and steps to reproduce the problem. Keep financial details and passwords private.',
              }.entries)
                Card(
                  child: ExpansionTile(
                    title: Text(tr(item.key)),
                    childrenPadding: const EdgeInsets.all(16),
                    children: [Text(tr(item.value))],
                  ),
                ),
              const SizedBox(height: 20),
              FutureBuilder(
                future: PackageInfo.fromPlatform(),
                builder: (ctx, s) => Center(
                  child: Text(
                    s.hasData
                        ? 'DuitSense · ${s.data!.version} (${s.data!.buildNumber})'
                        : 'DuitSense',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () => finish('logout'),
          icon: const Icon(Icons.logout),
          label: Text(tr(api == null ? 'Exit demo' : 'Sign out')),
        ),
      ],
    );
  }

  String incomeSummary() {
    final expected = display.values['expected'];
    final date = DateTime.tryParse(expected?['day'] ?? '');
    if (date == null ||
        expected['cycle'] != home.data.cycle['cycle_id'] ||
        !date.isAfter(todayMY()) ||
        !date.isBefore(home.data.payday)) {
      return 'Forecast only. Expires on the selected date.';
    }
    return "${display.hidden ? '••••' : rm(expected['amount'])} · ${iso(date)}";
  }

  Future<void> editIncome(BuildContext ctx) async {
    String amount = '';
    final tomorrow = todayMY().add(const Duration(days: 1));
    if (!tomorrow.isBefore(home.data.payday)) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(content: Text(tr('No future dates before payday.'))),
      );
      return;
    }
    final value = await showDialog<int>(
      context: ctx,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          title: Text(tr('Expected income')),
          content: TextField(
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Amount (RM)')),
            onChanged: (v) => update(() => amount = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, 0),
              child: Text(tr('Remove')),
            ),
            TextButton(
              onPressed:
                  RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(amount) &&
                      double.parse(amount) > 0
                  ? () => Navigator.pop(
                      dialog,
                      (double.parse(amount) * 100).round(),
                    )
                  : null,
              child: Text(tr('Choose date')),
            ),
          ],
        ),
      ),
    );
    if (!ctx.mounted || value == null) return;
    if (value == 0) {
      await display.change(ctx, 'expected', {});
      return;
    }
    final date = await showDatePicker(
      context: ctx,
      firstDate: tomorrow,
      lastDate: home.data.payday.subtract(const Duration(days: 1)),
      initialDate: tomorrow,
    );
    if (date != null && ctx.mounted) {
      await display.change(ctx, 'expected', {
        'cycle': home.data.cycle['cycle_id'],
        'day': iso(date),
        'amount': value,
      });
    }
  }

  Future<void> export(BuildContext context, ApiService api) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Copy private data?')),
        content: Text(
          tr(
            'Other apps may read your clipboard. This includes dates, amounts, categories, merchants and sources.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Copy CSV')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    var message = 'Expenses copied as CSV.';
    try {
      final result = await api.expenses();
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
      await Clipboard.setData(ClipboardData(text: result['csv']));
    } catch (e) {
      message = e is ApiError ? e.message : 'Could not copy expenses.';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr(message))));
    }
  }
}

class EditProfile extends StatefulWidget {
  const EditProfile(this.api, this.account, {super.key});
  final ApiService api;
  final Json account;
  @override
  State<EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<EditProfile> {
  final form = GlobalKey<FormState>();
  final data = <String, dynamic>{};
  String? error;
  bool busy = false;
  Future<void> choosePhoto() async {
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (image == null) return;
      final bytes = await image.readAsBytes();
      if (bytes.length > 1500000) throw const FormatException();
      if (mounted) setState(() => data['avatar'] = base64Encode(bytes));
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Choose a smaller JPEG or PNG image.');
      }
    }
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    form.currentState!.save();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.updateProfile(data);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Profile updated'))));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'Could not save profile.';
        });
      }
    }
  }

  Widget field(String key, String title, int limit, {bool optional = false}) {
    final secret = key.endsWith('password');
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        enabled: !busy,
        initialValue: secret ? '' : widget.account[key] ?? '',
        maxLength: limit,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: !secret,
        keyboardType: key == 'email'
            ? TextInputType.emailAddress
            : key == 'phone'
            ? TextInputType.phone
            : TextInputType.text,
        decoration: InputDecoration(labelText: tr(title), counterText: ''),
        validator: (raw) {
          final v = secret ? raw! : raw!.trim();
          if (v.isEmpty) return optional ? null : 'Required';
          if (key == 'email' &&
              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
            return tr('Enter a valid email');
          }
          if (key == 'phone' &&
              !RegExp(r'^\+?[0-9][0-9 ()-]{5,22}$').hasMatch(v)) {
            return tr('Check your phone number');
          }
          if (secret && utf8.encode(v).length > 72) {
            return tr('Use at most 72 bytes');
          }
          if (key == 'new_password' && v.length < 8) {
            return tr('Use at least 8 characters');
          }
          return null;
        },
        onSaved: (v) {
          if (key == 'new_password' && v!.isEmpty) {
            data.remove(key);
          } else {
            data[key] = secret ? v : v!.trim();
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: Text(tr('Edit profile'))),
      body: Aurora(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Form(
                key: form,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Center(
                      child: Initials(
                        widget.account['display_name'] ?? '',
                        32,
                        avatar: data.containsKey('avatar')
                            ? data['avatar']
                            : widget.account['avatar'],
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        TextButton(
                          onPressed: busy ? null : choosePhoto,
                          child: Text(tr('Choose photo')),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => setState(() => data['avatar'] = null),
                          child: Text(tr('Remove photo')),
                        ),
                      ],
                    ),
                    field('display_name', 'Full name', 100),
                    field('email', 'Email', 254),
                    field('phone', 'Phone (optional)', 24, optional: true),
                    field(
                      'occupation',
                      'Occupation (optional)',
                      80,
                      optional: true,
                    ),
                    field(
                      'new_password',
                      'New password (optional)',
                      72,
                      optional: true,
                    ),
                    field('password', 'Current password', 72),
                    if (error != null)
                      Text(
                        tr(error!),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    FilledButton(
                      onPressed: busy ? null : save,
                      child: Text(busy ? tr('Saving…') : tr('Save changes')),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      child: Text(tr('Cancel')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
