import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;

import 'receipt_screen.dart';
import '../profiling/api_service.dart';
import 'budget_dialog.dart';
import 'alert_history.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../profiling/profile.dart';

class DashboardScreen extends StatefulWidget {
  final Profile data;
  final ApiService? api;
  final String name;
  final int? userId;
  final int alertOpens;
  final VoidCallback onLogout;
  final VoidCallback? onEdit, onNew, onRefresh;
  const DashboardScreen({
    super.key,
    required this.data,
    this.api,
    required this.name,
    this.userId,
    this.alertOpens = 0,
    required this.onLogout,
    this.onEdit,
    this.onNew,
    this.onRefresh,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late int tab;
  Future<List<Json>>? history;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    tab = widget.alertOpens > 0 ? 4 : 0;
    lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void didUpdateWidget(DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.alertOpens != widget.alertOpens) {
      tab = 4;
      _check();
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<List<Json>> _fetch(ApiService api, int uid) async {
    try {
      await api.checkAlerts(uid);
    } on ApiError catch (error) {
      if (error.status == 401) rethrow;
      // Historical alerts can still be read if generation is temporarily unavailable.
    }
    return api.history(uid);
  }

  void _check() {
    final api = widget.api;
    final uid = widget.userId;
    if (api == null || uid == null || !mounted) return;
    final result = _fetch(api, uid);
    // Checks also run on Home, before the history widget subscribes.
    result.ignore();
    setState(() {
      history = result;
    });
  }

  Future<void> entry([Json? payment]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BudgetDialog(
        api: widget.api!,
        profile: widget.data,
        bill: tab == 2,
        payment: payment,
      ),
    );
    if (mounted && saved == true) widget.onRefresh?.call();
  }

  static const tabs = [
    ('Home', Icons.home_outlined, Icons.home),
    ('Expenses', Icons.receipt_long_outlined, Icons.receipt_long),
    ('Bills', Icons.event_note_outlined, Icons.event_note),
    ('Insights', Icons.insights_outlined, Icons.insights),
    ('Alerts', Icons.notifications_outlined, Icons.notifications),
  ];

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final demo = widget.onRefresh == null;
    final text = Theme.of(context).textTheme;
    final title = tabs[tab].$1;
    return Scaffold(
      appBar: AppBar(
        title: Text(demo ? 'Demo · $title' : title),
        actions: [
          if (!demo)
            IconButton(
              tooltip: 'Refresh',
              onPressed: widget.onRefresh,
              icon: const Icon(Icons.refresh),
            ),
          if (!demo)
            PopupMenuButton<String>(
              tooltip: 'Pay cycle options',
              onSelected: (action) =>
                  action == 'edit' ? widget.onEdit!() : widget.onNew!(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit pay cycle')),
                PopupMenuItem(value: 'new', child: Text('Start new pay cycle')),
              ],
            ),
          IconButton(
            tooltip: demo ? 'Exit demo' : 'Sign out',
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 550),
            child: ListView(
              key: ValueKey(tab),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (demo)
                  const Text(
                    'Read-only sample data',
                    textAlign: TextAlign.center,
                  ),
                if (tab == 0) ...[
                  Text(
                    'Hi, ${widget.name}',
                    style: text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _Plan(data),
                  const SizedBox(height: 18),
                  _Forecast(data),
                  const SizedBox(height: 12),
                  _Week(data),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.insights),
                    title: Text('Spending profile · ${data.label}'),
                    trailing: const Icon(Icons.arrow_forward),
                    onTap: () => setState(() => tab = 3),
                  ),
                ],
                if (widget.api != null && (tab == 1 || tab == 2))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: FilledButton.icon(
                      onPressed: () => entry(),
                      icon: const Icon(Icons.add),
                      label: Text(tab == 1 ? 'Add expense' : 'Add bill'),
                    ),
                  ),
                if (tab == 1 &&
                    widget.api != null &&
                    !kIsWeb &&
                    (defaultTargetPlatform == TargetPlatform.iOS ||
                        defaultTargetPlatform == TargetPlatform.android))
                  TextButton.icon(
                    icon: const Icon(Icons.mail_outline),
                    label: const Text('Review email receipts'),
                    onPressed: () async {
                      final saved = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ReceiptScreen(
                            widget.api!,
                            data.cycle['cycle_id'],
                          ),
                        ),
                      );
                      if (mounted && saved == true) widget.onRefresh?.call();
                      if (mounted && saved == false) widget.onLogout();
                    },
                  ),
                if (tab == 1 || tab == 3) ...[
                  if (tab == 3) ...[
                    Text(data.label, style: text.headlineSmall),
                    const SizedBox(height: 6),
                    Text(data.insight),
                    const SizedBox(height: 6),
                    Text(
                      'Experimental K-Means profile based on synthetic examples.',
                      style: text.bodySmall,
                    ),
                    const SizedBox(height: 18),
                  ],
                  _Week(data),
                  const SizedBox(height: 20),
                  Text('This cycle by category', style: text.titleLarge),
                  const SizedBox(height: 12),
                  if (data.categories.isEmpty)
                    const Text('No expenses recorded for this cycle.'),
                  for (final c in data.categories)
                    _Amount(c['category'], rm(c['amount_cents'])),
                ],
                if (tab == 2) ...[
                  Text('Unpaid before payday', style: text.titleLarge),
                  const SizedBox(height: 10),
                  Text(
                    '${rm(data.inputs['upcoming_bills_cents'])} reserved through ${formatDate(data.payday.subtract(const Duration(days: 1)))}.',
                  ),
                  if (data.bills.isEmpty)
                    const ListTile(title: Text('No bills due before payday.')),
                  for (final b in data.bills)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(b['name']),
                      subtitle: Text(formatDate(DateTime.parse(b['due_date']))),
                      trailing: Text(rm(b['amount_cents'])),
                      leading: widget.api != null && b['bill_id'] != null
                          ? IconButton(
                              tooltip: 'Mark paid',
                              icon: const Icon(Icons.check_circle_outline),
                              onPressed: () => entry(b),
                            )
                          : null,
                    ),
                ],
                if (tab == 4) ...[
                  if (history != null)
                    AlertHistory(
                      future: history!,
                      api: widget.api!,
                      uid: widget.userId!,
                      refresh: _check,
                    ),
                  Text('Cycle reminders', style: text.titleLarge),
                  const SizedBox(height: 12),
                  if (data.spendable == 0)
                    const ListTile(
                      leading: Icon(Icons.warning_amber),
                      title: Text(
                        'No spendable balance remains after your reserves.',
                      ),
                    ),
                  if (data.forecast?['will_last'] == false)
                    const ListTile(
                      leading: Icon(Icons.trending_down),
                      title: Text(
                        'Your projected balance falls below protected savings.',
                      ),
                    ),
                  for (final b in data.bills.take(3))
                    ListTile(
                      leading: const Icon(Icons.event_note),
                      title: Text('${b['name']} · ${rm(b['amount_cents'])}'),
                      subtitle: Text(
                        'Due ${formatDate(DateTime.parse(b['due_date']))}',
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.calendar_today),
                    title: Text('Next payday in ${data.days} days'),
                    subtitle: Text(formatDate(data.payday)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) {
          setState(() => tab = i);
          if (i == 4) _check();
        },
        labelBehavior:
            MediaQuery.sizeOf(context).width < 380 ||
                MediaQuery.textScalerOf(context).scale(12) > 15
            ? NavigationDestinationLabelBehavior.onlyShowSelected
            : NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          for (final item in tabs)
            NavigationDestination(
              icon: Icon(item.$2),
              selectedIcon: Icon(item.$3),
              label: item.$1,
            ),
        ],
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.name, this.amount);
  final String name, amount;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: MediaQuery.textScalerOf(context).scale(12) > 16
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name),
              Text(amount, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          )
        : Row(
            children: [
              Expanded(child: Text(name)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  amount,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
  );
}

class _Plan extends StatelessWidget {
  const _Plan(this.data);
  final Profile data;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final used =
        data.spent / (data.spent + data.daily).clamp(1, double.infinity);
    return Container(
      decoration: BoxDecoration(
        color: colors.primary,
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(22),
      child: DefaultTextStyle(
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(color: colors.onPrimary),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Daily limit from now'),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                rm(data.daily),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 36,
                ),
              ),
            ),
            Text('${data.days} days to payday · ${formatDate(data.payday)}'),
            const SizedBox(height: 20),
            LinearProgressIndicator(
              value: used,
              minHeight: 7,
              borderRadius: BorderRadius.circular(6),
              color: colors.onPrimary,
              backgroundColor: colors.onPrimary.withValues(alpha: 0.24),
            ),
            const SizedBox(height: 8),
            _Amount('Spent today', rm(data.spent)),
            if (data.remaining != null)
              _Amount(
                data.remaining! < 0 ? 'Over today' : 'Remaining today',
                rm(data.remaining!.abs()),
              ),
            if (data.shortfall)
              const Text('Balance falls short of bills and protected savings.'),
            const Divider(color: Colors.white38),
            _Amount('Current balance', rm(data.balance)),
            _Amount(
              'Protected savings',
              rm(data.inputs['protected_savings_cents']),
            ),
            _Amount('Bills due', rm(data.inputs['upcoming_bills_cents'])),
            _Amount(
              'After ${data.cycle['buffer_pct']}% buffer',
              rm(data.spendable),
            ),
          ],
        ),
      ),
    );
  }
}

class _Forecast extends StatelessWidget {
  const _Forecast(this.data);
  final Profile data;
  @override
  Widget build(BuildContext context) {
    final f = data.forecast;
    if (f == null) {
      final history = data.inputs['daily_spending_cents'] as List;
      return Card(
        child: ListTile(
          leading: const Icon(Icons.timeline),
          title: const Text('Payday forecast'),
          subtitle: Text(
            history.any((x) => x > 0)
                ? 'Forecasting is unavailable on this server.'
                : 'Waiting for spending history from completed days.',
          ),
        ),
      );
    }
    return Card(
      child: ExpansionTile(
        title: Text(
          f['will_last']
              ? 'On track to payday'
              : 'Possible shortfall by payday',
        ),
        subtitle: Text(
          'Projected balance ${rm(f['projected_balance_cents'])}\nHistory confidence ${(f['confidence'] * 100).round()}%',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          for (final scenario in ['careful', 'normal', 'excessive'])
            _Amount(
              scenario,
              rm(f['scenarios'][scenario]['projected_balance_cents']),
            ),
          const Text(
            'Confidence reflects history length, not the probability of reaching payday.',
          ),
        ],
      ),
    );
  }
}

class _Week extends StatelessWidget {
  const _Week(this.data);
  final Profile data;
  static const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final values = [
      for (final point in data.trend) (point['amount_cents'] as int) / 100,
    ];
    final large =
        MediaQuery.textScalerOf(context).scale(12) > 16 ||
        MediaQuery.sizeOf(context).width < 350;
    final peak = values.reduce((a, b) => a > b ? a : b);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Last 7 days', style: Theme.of(context).textTheme.titleMedium),
            Text(
              rm(
                data.trend.fold<int>(
                  0,
                  (total, d) => total + (d['amount_cents'] as int),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (peak == 0)
              const Text('No spending recorded this week.')
            else if (large)
              for (var i = 0; i < values.length; i++) ...[
                _Amount(
                  days[DateTime.parse(data.trend[i]['date']).weekday - 1],
                  rm(data.trend[i]['amount_cents']),
                ),
                LinearProgressIndicator(value: values[i] / peak),
                const SizedBox(height: 8),
              ]
            else
              SizedBox(
                height: 145,
                child: BarChart(
                  BarChartData(
                    maxY: peak * 1.2,
                    gridData: const FlGridData(show: false),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      leftTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 30,
                          getTitlesWidget: (value, meta) {
                            final d = DateTime.parse(
                              data.trend[value.toInt()]['date'],
                            );
                            return Text(
                              days[d.weekday - 1],
                              style: Theme.of(context).textTheme.bodySmall,
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: [
                      for (var i = 0; i < values.length; i++)
                        BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: values[i],
                              width: 14,
                              borderRadius: BorderRadius.circular(5),
                              color: i == 6
                                  ? colors.primary
                                  : colors.primary.withValues(alpha: .38),
                            ),
                          ],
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
}
