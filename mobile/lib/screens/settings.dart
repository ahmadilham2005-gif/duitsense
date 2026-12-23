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
  const Initials(this.name, this.radius, {super.key});
  final String name;
  final double radius;
  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: const Color(0xff42f0c1),
    child: Text(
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
        appBar: AppBar(title: Text(title)),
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
        title: Text(title),
        subtitle: detail == null ? null : Text(detail),
        trailing: const Icon(Icons.chevron_right),
        onTap: tap,
      ),
    );
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 22, 0, 6),
      child: Text(
        title,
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
        title: Text(title),
        subtitle: note == null ? null : Text(note),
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
              title: Text(item.value),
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
                  Initials(home.name, 34),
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
                        'Read-only demo · temporary preferences',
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
                      child: const Text('Edit profile & password'),
                    ),
                ],
              ),
            ),
          ),
        ),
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
        ],
        row(
          Icons.timeline,
          'Payday forecast',
          () => open(
            'Payday forecast',
            (ctx) => [
              const Text(
                'DuitSense averages up to seven completed days of spending. It subtracts projected spending and upcoming bills from your balance, then checks whether you can keep your protected savings. Careful assumes 20% less spending and excessive assumes 25% more.',
              ),
              section('Forecast period'),
              choices(ctx, 'period', display.values['period'] ?? 'payday', {
                'payday': 'Until payday',
                for (final days in [7, 14, 30, 90]) '$days': '$days days',
              }),
              const Text(
                'Forecasts stop at payday because the next cycle’s income and bills are unknown.',
              ),
              section('Dashboard scenario'),
              choices(ctx, 'scenario', display.scenario, {
                'careful': 'Careful',
                'normal': 'Normal',
                'excessive': 'Excessive',
              }),
              const Text(
                'This changes the dashboard estimate. Alerts still use normal spending.',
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
        if (api != null &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.iOS)
          row(Icons.mail_outline, 'Review email receipts', () async {
            final saved = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => ReceiptScreen(api, home.data.cycle['cycle_id']),
              ),
            );
            if (saved == true && context.mounted) finish('refresh');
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
                'How do I record spending?': 'Use Expense for purchases. Add upcoming commitments under Bills and mark them paid there. On iOS, review email receipts in the expenses tab before saving.',
                'What does confidence mean?': 'The forecast uses up to seven completed days of spending. Confidence reflects history length, not the probability of reaching payday.',
                'Where are my settings saved?': 'Account details, pay cycles and alert preferences are on the server. Display preferences are stored on this device for each account.',
                'How do I report a problem?': 'Contact your DuitSense project administrator with the app version and steps to reproduce the problem. Keep financial details and passwords private.',
              }.entries)
                Card(
                  child: ExpansionTile(
                    title: Text(item.key),
                    childrenPadding: const EdgeInsets.all(16),
                    children: [Text(item.value)],
                  ),
                ),
              const SizedBox(height: 20),
              const Center(child: Text('DuitSense · 1.0.2 (3)')),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () => finish('logout'),
          icon: const Icon(Icons.logout),
          label: Text(api == null ? 'Exit demo' : 'Sign out'),
        ),
      ],
    );
  }

  Future<void> export(BuildContext context, ApiService api) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Copy private data?'),
        content: const Text(
          'Other apps may read your clipboard. This includes dates, amounts, categories, merchants and sources.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Copy CSV'),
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
          .showSnackBar(SnackBar(content: Text(message)));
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
          .showSnackBar(const SnackBar(content: Text('Profile updated')));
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
        decoration: InputDecoration(labelText: title, counterText: ''),
        validator: (raw) {
          final v = secret ? raw! : raw!.trim();
          if (v.isEmpty) return optional ? null : 'Required';
          if (key == 'email' &&
              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
            return 'Enter a valid email';
          }
          if (key == 'phone' &&
              !RegExp(r'^\+?[0-9][0-9 ()-]{5,22}$').hasMatch(v)) {
            return 'Check your phone number';
          }
          if (secret && utf8.encode(v).length > 72) {
            return 'Use at most 72 bytes';
          }
          if (key == 'new_password' && v.length < 8) {
            return 'Use at least 8 characters';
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
      appBar: AppBar(title: const Text('Edit profile')),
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
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    FilledButton(
                      onPressed: busy ? null : save,
                      child: Text(busy ? 'Saving…' : 'Save changes'),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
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
