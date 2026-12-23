import '../language.dart';

import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

class AlertHistory extends StatelessWidget {
  const AlertHistory({
    super.key,
    required this.future,
    required this.api,
    required this.uid,
    required this.refresh,
  });

  final Future<List<Json>> future;
  final ApiService api;
  final int uid;
  final VoidCallback refresh;

  static Future<void> preferences(
    BuildContext context,
    ApiService api,
    int uid,
    VoidCallback refresh,
  ) async {
    try {
      final settings = await api.preferences(uid);
      if (!context.mounted) return;
      final changes = await showDialog<Json>(
        context: context,
        builder: (_) => _Preferences(settings: settings),
      );
      if (changes == null || !context.mounted) return;
      await api.updatePreferences(uid, changes);
      refresh();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Notification settings saved'))),
        );
      }
    } on ApiError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr(e.message))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('Alert history'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            _SettingsButton(
              open: () => preferences(context, api, uid, refresh),
            ),
          ],
        ),
        FutureBuilder<List<Json>>(
          future: future,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return TextButton(
                onPressed: refresh,
                child: Text(tr('Could not load alerts. Retry')),
              );
            }
            if (snapshot.connectionState == ConnectionState.waiting ||
                !snapshot.hasData) {
              return Center(child: Orbit(label: 'Loading alerts'));
            }
            if (snapshot.data!.isEmpty) return Text(tr('No alerts yet.'));
            return Column(
              children: [
                for (final alert in snapshot.data!)
                  ListTile(
                    contentPadding: const EdgeInsets.all(12),
                    leading: Icon(
                      alert['priority'] == 'urgent'
                          ? Icons.warning_amber
                          : Icons.notifications_outlined,
                    ),
                    title: Text(alert['message'] as String),
                    subtitle: Text(
                      formatDate(
                        DateTime.parse(alert['sent_at'] as String)
                            .toUtc()
                            .add(const Duration(hours: 8)),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const Divider(height: 32),
      ],
    );
  }
}

class _Preferences extends StatefulWidget {
  const _Preferences({required this.settings});
  final Json settings;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  static const titles = {
    'limit': 'Daily limit and reserves',
    'bills': 'Bills',
    'forecast': 'Payday forecast',
    'anomaly': 'Unusual spending',
    'weekly': 'Weekly spending summary',
    'monthly': 'Monthly spending summary',
    'savings': 'Savings reminder before payday',
  };

  Future<void> _pick(String key) async {
    final current = widget.settings[key] as String;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(current.substring(0, 2)),
        minute: int.parse(current.substring(3, 5)),
      ),
    );
    if (time == null || !mounted) return;
    setState(() {
      widget.settings[key] =
          '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    settings.putIfAbsent('summary_time', () => '09:00');
    final enabled = settings['enabled'] != false;
    final quiet = settings['quiet_start'] != null;
    return AlertDialog(
      title: Text(tr('Notification settings')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              title: Text(tr('Enable alerts')),
              value: enabled,
              onChanged: (v) => setState(() => settings['enabled'] = v),
            ),
            for (final entry in titles.entries)
              SwitchListTile(
                title: Text(tr(entry.value)),
                value: settings[entry.key] == true,
                onChanged: !enabled
                    ? null
                    : (value) => setState(() => settings[entry.key] = value),
              ),
            if (enabled)
              TextButton(
                onPressed: () => _pick('summary_time'),
                child: Text(
                  tr("Summary time (MYT) · ${settings['summary_time']}"),
                ),
              ),
            for (final option in [
              (
                'warning_percent',
                'Daily limit warning',
                80,
                [50, 70, 80, 90, 100],
              ),
              (
                'bill_days',
                'Bill reminder (days before)',
                3,
                [0, 1, 2, 3, 5, 7, 14],
              ),
              (
                'low_balance_rm',
                'Spendable balance warning',
                0,
                [0, 20, 50, 100, 200, 500],
              ),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DropdownButtonFormField<int>(
                  decoration: InputDecoration(labelText: tr(option.$2)),
                  isExpanded: true,
                  initialValue: settings[option.$1] ?? option.$3,
                  items: [
                    for (final n in {
                      ...option.$4,
                      if (settings[option.$1] != null)
                        settings[option.$1] as int,
                    })
                      DropdownMenuItem(
                        value: n,
                        child: Text(switch (option.$1) {
                          'warning_percent' => '$n%',
                          'bill_days' => n == 0 ? 'Due date' : '$n',
                          _ => n == 0 ? 'Off' : 'RM $n',
                        }),
                      ),
                  ],
                  onChanged:
                      !enabled ||
                          option.$1 == 'warning_percent' &&
                              settings['limit'] == false ||
                          option.$1 == 'bill_days' && settings['bills'] == false
                      ? null
                      : (v) => setState(() => settings[option.$1] = v),
                ),
              ),
            SwitchListTile(
              title: Text(tr('Quiet hours (MYT)')),
              subtitle: Text(tr('Urgent alerts still arrive.')),
              value: quiet,
              onChanged: !enabled
                  ? null
                  : (value) => setState(() {
                      settings['quiet_start'] = value ? '22:00' : null;
                      settings['quiet_end'] = value ? '07:00' : null;
                    }),
            ),
            if (enabled && quiet)
              for (final key in ['quiet_start', 'quiet_end'])
                TextButton(
                  onPressed: () => _pick(key),
                  child: Text(
                    tr(
                      "${key == 'quiet_start' ? 'From' : 'Until'} ${(settings[key] as String).substring(0, 5)}",
                    ),
                  ),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, settings),
          child: Text(tr('Save')),
        ),
      ],
    );
  }
}

class _SettingsButton extends StatefulWidget {
  const _SettingsButton({required this.open});
  final Future<void> Function() open;
  @override
  State<_SettingsButton> createState() => _SettingsButtonState();
}

class _SettingsButtonState extends State<_SettingsButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Notification settings'),
    icon: busy
        ? const Orbit(label: 'Notification settings')
        : const Icon(Icons.tune),
    onPressed: busy
        ? null
        : () async {
            setState(() => busy = true);
            try {
              await widget.open();
            } finally {
              if (mounted) setState(() => busy = false);
            }
          },
  );
}
