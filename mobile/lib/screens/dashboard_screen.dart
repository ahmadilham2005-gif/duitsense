import 'recurrence.dart';
import '../local_receipts/photo_input.dart';
import '../local_receipts/receipt_history.dart';
import '../language.dart';
import '../preferences.dart';
import 'settings.dart';
import '../brand.dart';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;

import 'receipt_screen.dart';
import '../profiling/api_service.dart';
import 'budget_dialog.dart';
import 'alert_history.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/profile.dart';

part 'financial_panels.dart';

String dashboardAmount(int cents) => display.values['whole'] == true
    ? 'RM ${(cents / 100).toStringAsFixed(0)}'
    : rm(cents);

class DashboardScreen extends StatefulWidget {
  final ReceiptSession? receiptSession;
  final Profile data;
  final ApiService? api;
  final String name;
  final Json account;
  final int? userId;
  final int alertOpens;
  final VoidCallback onLogout;
  final Future<void> Function()? pull;
  final VoidCallback? onEdit, onNew, onRefresh, onAccountRefresh;
  const DashboardScreen({
    super.key,
    required this.data,
    this.receiptSession,
    this.api,
    required this.name,
    this.account = const {},
    this.userId,
    this.alertOpens = 0,
    required this.onLogout,
    this.onEdit,
    this.onNew,
    this.onRefresh,
    this.onAccountRefresh,
    this.pull,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late int tab;
  bool expanded = true;
  int insightSection = 0;
  bool get hidden => display.hidden;
  void select(int i) {
    setState(() => tab = i);
    if (i == 4) _check();
  }

  Future<List<Json>>? history;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    tab = widget.alertOpens > 0 ? 4 : 0;
    lifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.pull != null) {
          widget.pull!();
        } else {
          _check();
        }
      },
    );
    _check();
  }

  @override
  void didUpdateWidget(DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _check();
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

  Future<void> entry([Json? payment, bool? isBill, bool income = false]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BudgetDialog(
        userId: widget.userId,
        api: widget.api!,
        profile: widget.data,
        income: income,
        bill: isBill ?? (tab == 2),
        payment: payment,
      ),
    );
    if (mounted && saved == true) widget.onRefresh?.call();
  }

  Future<void> settings() async {
    final action = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => Settings(widget, refreshAlerts: _check),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'logout':
        widget.onLogout();
      case 'refresh':
        (widget.onAccountRefresh ?? widget.onRefresh)?.call();
      case 'edit':
        widget.onEdit?.call();
      case 'new':
        widget.onNew?.call();
    }
  }

  static const tabs = [
    ('Home', Icons.home_outlined, Icons.home),
    ('Flow', Icons.receipt_long_outlined, Icons.receipt_long),
    ('Bills', Icons.event_note_outlined, Icons.event_note),
    ('Insights', Icons.insights_outlined, Icons.insights),
    ('Alerts', Icons.notifications_outlined, Icons.notifications),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: display,
    builder: (context, _) {
      final data = widget.data;
      final demo = widget.onRefresh == null;
      final text = Theme.of(context).textTheme;
      final title = tabs[tab].$1;
      // Keep the existing screen IDs used by shortcuts and notifications.
      const navOrder = [0, 3, 1, 2, 4]; // Home, Insights, Flow, Bills, Profile
      final selectedIndex = data.modern && tab == 4 ? 0 : navOrder.indexOf(tab);
      final nav = [
        for (final id in navOrder.take(4)) tabs[id],
        if (data.modern)
          ('Profile', Icons.person_outline, Icons.person)
        else
          tabs.last,
      ];
      void navigate(int position) {
        final i = navOrder[position];
        if (i == 3) insightSection = 0;
        if (i == 4 && data.modern) {
          settings();
        } else {
          select(i);
        }
      }

      final hour = DateTime.now().toUtc().add(const Duration(hours: 8)).hour;
      final greeting = hour < 12
          ? 'Good morning'
          : hour < 18
          ? 'Good afternoon'
          : 'Good evening';
      final wide = MediaQuery.sizeOf(context).width >= 950;
      return Scaffold(
        appBar: AppBar(
          leading: Center(child: Brand(size: 36)),
          titleSpacing: 0,
          title: Text(tr(demo ? 'Demo · $title' : title)),
          actions: [
            if (data.modern)
              IconButton(
                tooltip: tr('Alerts'),
                icon: const Icon(Icons.notifications_outlined),
                onPressed: () => select(4),
              ),
            if (!data.modern) ...[
              if (!demo)
                IconButton(
                  tooltip: tr('Refresh'),
                  onPressed: widget.onRefresh,
                  icon: const Icon(Icons.refresh),
                ),
              if (!demo)
                PopupMenuButton<String>(
                  tooltip: tr('Pay cycle options'),
                  onSelected: (action) =>
                      action == 'edit' ? widget.onEdit!() : widget.onNew!(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(tr('Edit pay cycle')),
                    ),
                    PopupMenuItem(
                      value: 'new',
                      child: Text(tr('Start new pay cycle')),
                    ),
                  ],
                ),
            ],
            if (!data.modern || demo)
              IconButton(
                tooltip: tr('Profile & settings'),
                icon: Initials(
                  widget.name,
                  16,
                  avatar: widget.account['avatar'],
                ),
                onPressed: settings,
              ),
          ],
        ),
        body: Aurora(
          child: SafeArea(
            child: Row(
              children: [
                if (wide)
                  NavigationRail(
                    extended: expanded,
                    scrollable: true,
                    leading: IconButton(
                      tooltip: tr('Toggle sidebar'),
                      onPressed: () => setState(() => expanded = !expanded),
                      icon: const Icon(Icons.menu),
                    ),
                    selectedIndex: selectedIndex,
                    onDestinationSelected: navigate,
                    destinations: [
                      for (final t in nav)
                        NavigationRailDestination(
                          icon: Icon(t.$2),
                          selectedIcon: Icon(t.$3),
                          label: Text(tr(t.$1)),
                        ),
                    ],
                  ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 1000 : 640),
                      child: RefreshIndicator(
                        onRefresh:
                            widget.pull ??
                            () async {
                              widget.onRefresh?.call();
                            },
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          scrollCacheExtent: const ScrollCacheExtent.pixels(
                            1000,
                          ),
                          key: PageStorageKey(tab),
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                          children: [
                            if (demo)
                              Text(
                                tr('Read-only sample data'),
                                textAlign: TextAlign.center,
                              ),
                            if (tab == 0) ...[
                              Text(
                                tr('Hi, ${widget.name}'),
                                style: text.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.7,
                                ),
                              ),
                              Text(
                                tr(
                                  '${formatDate(todayMY())}  ·  ${tr(greeting)}',
                                ),
                                style: text.bodyMedium,
                              ),
                              const SizedBox(height: 16),
                              LayoutBuilder(
                                builder: (context, box) {
                                  final left = Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _Plan(
                                        data,
                                        hidden,
                                        () => display.change(
                                          context,
                                          'hidden',
                                          !hidden,
                                        ),
                                      ),
                                      if (widget.api != null && data.modern)
                                        _Quick(
                                          widget,
                                          () => entry(null, false),
                                          () => entry(null, true),
                                        ),
                                      if (widget.api != null &&
                                          !data.modern) ...[
                                        const SizedBox(height: 12),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: FilledButton.icon(
                                                onPressed: () =>
                                                    entry(null, false),
                                                icon: const Icon(Icons.add),
                                                label: Text(tr('Expense')),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: FilledButton.icon(
                                                onPressed: () =>
                                                    entry(null, true),
                                                icon: const Icon(Icons.add),
                                                label: Text(tr('Bill')),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  );
                                  final right = Column(
                                    children: [
                                      if (!hidden) ...[
                                        if (!data.modern) _Forecast(data),
                                        if (data.modern)
                                          _Feed(widget, (kind) {
                                            insightSection = switch (kind) {
                                              'risk' => 3,
                                              'goal' => 2,
                                              _ => 1,
                                            };
                                            select(kind == 'bill' ? 2 : 3);
                                          }),
                                        const SizedBox(height: 6),
                                        _Week(data),
                                      ],
                                    ],
                                  );
                                  if (box.maxWidth < 700) {
                                    return Column(
                                      children: [
                                        left,
                                        const SizedBox(height: 10),
                                        right,
                                      ],
                                    );
                                  }
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(child: left),
                                      const SizedBox(width: 20),
                                      Expanded(child: right),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 12),
                              if (data.modern && !hidden) _Recent(data, select),
                              if (!data.modern)
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  leading: const Icon(Icons.insights),
                                  title: Text(
                                    tr('Spending profile · ${data.label}'),
                                  ),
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
                                  label: Text(
                                    tab == 1
                                        ? tr('Add expense')
                                        : tr('Add bill'),
                                  ),
                                ),
                              ),
                            if (widget.api != null && tab == 1)
                              OutlinedButton.icon(
                                onPressed: () => entry(null, false, true),
                                icon: const Icon(Icons.south_west),
                                label: Text(tr('Add income')),
                              ),
                            if (hidden && tab != 0)
                              ListTile(
                                leading: const Icon(
                                  Icons.visibility_off_outlined,
                                ),
                                title: Text(tr("Amounts hidden")),
                                trailing: TextButton(
                                  onPressed: () =>
                                      display.change(context, "hidden", false),
                                  child: Text(tr("Show")),
                                ),
                              )
                            else ...[
                              if (tab == 1 &&
                                  supportsPhotos &&
                                  widget.api != null &&
                                  widget.userId != null)
                                TextButton.icon(
                                  icon: const Icon(Icons.receipt_long_outlined),
                                  label: Text(tr('Expense history & receipts')),
                                  onPressed: () => openHistory(
                                    context,
                                    widget.api!,
                                    widget.userId!,
                                  ),
                                ),
                              if (tab == 1 &&
                                  widget.api != null &&
                                  !kIsWeb &&
                                  (defaultTargetPlatform ==
                                          TargetPlatform.iOS ||
                                      defaultTargetPlatform ==
                                          TargetPlatform.android))
                                TextButton.icon(
                                  icon: const Icon(Icons.mail_outline),
                                  label: Text(tr('Review email receipts')),
                                  onPressed: () =>
                                      reviewReceipts(context, widget),
                                ),
                              if (tab == 1 || tab == 3) ...[
                                if (tab == 1)
                                  _Amount(
                                    'Income received after opening',
                                    dashboardAmount(data.received),
                                  ),
                                if (tab == 3 && !data.modern) _Forecast(data),
                                if (tab == 3 && data.modern)
                                  _Reports(widget, insightSection),
                                if (tab == 3) ...[
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Icon(
                                      Icons.auto_graph_rounded,
                                      size: 38,
                                    ),
                                  ),
                                  Text(
                                    tr(data.label),
                                    style: text.headlineSmall,
                                  ),
                                  const SizedBox(height: 6),
                                  if (display.recommendations)
                                    Text(tr(data.insight)),
                                  const SizedBox(height: 6),
                                  Text(
                                    tr(
                                      'Experimental K-Means profile based on synthetic examples.',
                                    ),
                                    style: text.bodySmall,
                                  ),
                                  const SizedBox(height: 18),
                                ],
                                if (tab == 1) _Week(data),
                                const SizedBox(height: 20),
                                Text(
                                  tr('This cycle by category'),
                                  style: text.titleLarge,
                                ),
                                const SizedBox(height: 12),
                                if (data.categories.isEmpty)
                                  Text(
                                    tr('No expenses recorded for this cycle.'),
                                  )
                                else
                                  _Categories(data),
                              ],
                              if (tab == 2) ...[
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Icon(
                                    Icons.event_available_rounded,
                                    size: 38,
                                  ),
                                ),
                                Text(
                                  tr('Unpaid before payday'),
                                  style: text.titleLarge,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  '${dashboardAmount(data.inputs['upcoming_bills_cents'])} reserved through ${formatDate(data.payday.subtract(const Duration(days: 1)))}.',
                                ),
                                if (data.bills.isEmpty)
                                  ListTile(
                                    title: Text(
                                      tr('No bills due before payday.'),
                                    ),
                                  ),
                                for (final b in data.bills)
                                  ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    title: Text(b['name']),
                                    subtitle: Text(
                                      "${b['category'] ?? 'Bills'} · ${formatDate(DateTime.parse(b['due_date']))}",
                                    ),
                                    trailing: Text(
                                      dashboardAmount(b['amount_cents']),
                                    ),
                                    leading:
                                        widget.api != null &&
                                            b['bill_id'] != null
                                        ? IconButton(
                                            tooltip: tr('Mark paid'),
                                            icon: const Icon(
                                              Icons.check_circle_outline,
                                            ),
                                            onPressed: () => entry(b),
                                          )
                                        : null,
                                  ),
                                if (data.rows('later_bills').isNotEmpty) ...[
                                  const Divider(),
                                  Text(
                                    tr('Recurring after this cycle'),
                                    style: text.titleLarge,
                                  ),
                                  for (final b in data.rows('later_bills'))
                                    ListTile(
                                      title: Text(b['name']),
                                      subtitle: Text(
                                        "${tr(b['frequency'])}  ${formatDate(DateTime.parse(b['due_date']))}",
                                      ),
                                      trailing: Text(
                                        dashboardAmount(b['amount_cents']),
                                      ),
                                    ),
                                ],
                                if (widget.api != null) ...[
                                  const Divider(),
                                  Text(
                                    tr('Track a saved expense'),
                                    style: text.titleLarge,
                                  ),
                                  if (!data.raw.containsKey('bill_candidates'))
                                    Text(
                                      tr(
                                        'Restart the updated receipt API and refresh to load saved expenses.',
                                      ),
                                    )
                                  else if (data
                                      .rows('bill_candidates')
                                      .isEmpty) ...[
                                    Text(
                                      tr(
                                        'No unlinked Bills & Utilities or Subscriptions expenses in this account and pay cycle.',
                                      ),
                                    ),
                                    if (supportsPhotos)
                                      TextButton.icon(
                                        icon: const Icon(Icons.mail_outline),
                                        label: Text(
                                          tr('Review email receipts'),
                                        ),
                                        onPressed: () =>
                                            reviewReceipts(context, widget),
                                      ),
                                  ],
                                  if (widget.onRefresh != null)
                                    TextButton.icon(
                                      onPressed: widget.onRefresh,
                                      icon: const Icon(Icons.refresh),
                                      label: Text(tr('Refresh saved expenses')),
                                    ),
                                  for (final e in data.rows('bill_candidates'))
                                    ListTile(
                                      title: Text(
                                        e['merchant'] ?? e['category'],
                                      ),
                                      subtitle: Text(
                                        "${e['date']}  ${dashboardAmount(e['amount_cents'])}",
                                      ),
                                      trailing: IconButton(
                                        icon: const Icon(Icons.repeat),
                                        tooltip: tr('Track as recurring'),
                                        onPressed: () => linkBill(
                                          context,
                                          widget.api!,
                                          data,
                                          e,
                                          widget.onRefresh,
                                        ),
                                      ),
                                    ),
                                ],
                              ],
                              if (tab == 4) ...[
                                if (history != null)
                                  AlertHistory(
                                    future: history!,
                                    api: widget.api!,
                                    uid: widget.userId!,
                                    refresh: _check,
                                  ),
                                Text(
                                  tr('Cycle reminders'),
                                  style: text.titleLarge,
                                ),
                                const SizedBox(height: 12),
                                if (data.spendable == 0)
                                  ListTile(
                                    leading: Icon(Icons.warning_amber),
                                    title: Text(
                                      tr(
                                        'No spendable balance remains after your reserves.',
                                      ),
                                    ),
                                  ),
                                if (data.forecast?['will_last'] == false)
                                  ListTile(
                                    leading: Icon(Icons.trending_down),
                                    title: Text(
                                      tr(
                                        'Your projected balance falls below protected savings.',
                                      ),
                                    ),
                                  ),
                                for (final b in data.bills.take(3))
                                  ListTile(
                                    leading: const Icon(Icons.event_note),
                                    title: Text(
                                      '${b['name']} · ${dashboardAmount(b['amount_cents'])}',
                                    ),
                                    subtitle: Text(
                                      'Due ${formatDate(DateTime.parse(b['due_date']))}',
                                    ),
                                  ),
                                ListTile(
                                  leading: const Icon(Icons.calendar_today),
                                  title: Text(
                                    tr('Next payday in ${data.days} days'),
                                  ),
                                  subtitle: Text(formatDate(data.payday)),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: navigate,
                labelBehavior:
                    MediaQuery.sizeOf(context).width < 380 ||
                        MediaQuery.textScalerOf(context).scale(12) > 15
                    ? NavigationDestinationLabelBehavior.onlyShowSelected
                    : NavigationDestinationLabelBehavior.alwaysShow,
                destinations: [
                  for (final item in nav)
                    NavigationDestination(
                      icon: Icon(item.$2),
                      selectedIcon: Icon(item.$3),
                      label: tr(item.$1),
                    ),
                ],
              ),
      );
    },
  );
}

class _Amount extends StatelessWidget {
  const _Amount(this.name, this.amount, {this.literal = false});
  final bool literal;
  final String name, amount;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: MediaQuery.textScalerOf(context).scale(12) > 16
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(literal ? name : tr(name)),
              Text(amount, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          )
        : Row(
            children: [
              Expanded(child: Text(literal ? name : tr(name))),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  amount,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
  );
}

class _Forecast extends StatelessWidget {
  const _Forecast(this.data);
  final Profile data;
  @override
  Widget build(BuildContext context) {
    final f = data.projection(
      int.tryParse(display.values['period'] ?? ''),
      display.scenario,
      recurring: display.values["recurring"] != false,
      expected: display.values["expected"],
    );
    if (f == null) {
      final history = data.inputs['daily_spending_cents'] as List;
      return GlassPanel(
        child: ListTile(
          leading: const Icon(Icons.timeline),
          title: Text(tr('Payday forecast')),
          subtitle: Text(
            !data.modern && history.any((x) => x > 0)
                ? tr('Forecasting is unavailable on this server.')
                : tr('Waiting for spending history from completed days.'),
          ),
        ),
      );
    }
    return GlassPanel(
      child: ExpansionTile(
        leading: CircleAvatar(
          backgroundColor: f['will_last']
              ? const Color(0xffb2f6e1)
              : const Color(0xffffdada),
          child: Icon(
            f['will_last'] ? Icons.trending_up : Icons.trending_down,
            color: const Color(0xff101936),
          ),
        ),
        title: Text(
          data.modern &&
                  f['will_last'] == false &&
                  f['projected_balance_cents'] >= 0
              ? tr('Savings at risk')
              : f['period'] != data.days
              ? "${f['period']}-day forecast · ${f['will_last'] ? 'On track' : 'Possible shortfall'}"
              : f['will_last']
              ? tr('On track to payday')
              : tr('Possible shortfall by payday'),
        ),
        subtitle: Text(
          tr(
            '${display.scenario == 'normal' ? '' : '${display.scenario} · '}Projected balance ${dashboardAmount(f['projected_balance_cents'])}\nHistory coverage ${(f['confidence'] * 100).round()}%',
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          for (final scenario in ['careful', 'normal', 'excessive'])
            _Amount(
              scenario,
              dashboardAmount(
                f['scenarios'][scenario]['projected_balance_cents'],
              ),
            ),
          Text(
            tr(
              'Confidence reflects history length, not the probability of reaching payday.',
            ),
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
    return GlassPanel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Last 7 days'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              dashboardAmount(
                data.trend.fold<int>(
                  0,
                  (total, d) => total + (d['amount_cents'] as int),
                ),
              ),
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            if (peak == 0)
              Text(tr('No spending recorded this week.'))
            else if (large)
              for (var i = 0; i < values.length; i++) ...[
                _Amount(
                  days[DateTime.parse(data.trend[i]['date']).weekday - 1],
                  dashboardAmount(data.trend[i]['amount_cents']),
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
                              tr(days[d.weekday - 1]),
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
                              width: 21,
                              borderRadius: BorderRadius.circular(5),
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: i == 6
                                    ? [colors.primary, const Color(0xff42f0c1)]
                                    : [
                                        colors.secondary,
                                        const Color(0xffa6a7ff),
                                      ],
                              ),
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

class _Categories extends StatefulWidget {
  const _Categories(this.data);
  final Profile data;
  @override
  State<_Categories> createState() => _CategoriesState();
}

class _CategoriesState extends State<_Categories> {
  int? selected;
  @override
  Widget build(BuildContext context) {
    final rows = widget.data.categories;
    final total = rows.fold<int>(
      0,
      (sum, c) => sum + (c['amount_cents'] as int),
    );
    final colors = Theme.of(context).colorScheme;
    final palette = [
      colors.primary,
      colors.secondary,
      const Color(0xffeb776f),
      const Color(0xffd89316),
      const Color(0xff5eabef),
    ];
    void choose(int i) => setState(() => selected = selected == i ? null : i);
    final index = selected;
    return GlassPanel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            if (total > 0)
              SizedBox(
                height: 160,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 50,
                        sectionsSpace: 3,
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            final i =
                                response?.touchedSection?.touchedSectionIndex;
                            if (event is FlTapUpEvent &&
                                i != null &&
                                i >= 0 &&
                                i < rows.length) {
                              choose(i);
                            }
                          },
                        ),
                        sections: [
                          for (int i = 0; i < rows.length; i++)
                            PieChartSectionData(
                              color: palette[i % palette.length],
                              radius: selected == i ? 27 : 20,
                              showTitle: false,
                              value: (rows[i]['amount_cents'] as int)
                                  .toDouble(),
                            ),
                        ],
                      ),
                    ),
                    IgnorePointer(
                      child: SizedBox(
                        width: 90,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            dashboardAmount(
                              index != null && index < rows.length
                                  ? rows[index]['amount_cents']
                                  : total,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            for (int i = 0; i < rows.length; i++)
              InkWell(
                onTap: () => choose(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        color: palette[i % palette.length],
                        size: 12,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Amount(
                          rows[i]['category'],
                          dashboardAmount(rows[i]['amount_cents']),
                          literal: true,
                        ),
                      ),
                      if (total > 0)
                        Text(
                          '   ${(100 * rows[i]['amount_cents'] / total).round()}%',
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
