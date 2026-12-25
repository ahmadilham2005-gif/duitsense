part of 'dashboard_screen.dart';

class _Plan extends StatefulWidget {
  const _Plan(this.data, this.hidden, this.toggle);
  final Profile data;
  final bool hidden;
  final VoidCallback toggle;
  @override
  State<_Plan> createState() => _PlanState();
}

class _PlanState extends State<_Plan> {
  int index = 0;
  void details() {
    final d = widget.data;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Amount('Current balance', dashboardAmount(d.balance)),
              _Amount(
                'Protected savings',
                dashboardAmount(d.inputs['protected_savings_cents']),
              ),
              _Amount(
                'Bills due',
                dashboardAmount(d.inputs['upcoming_bills_cents']),
              ),
              _Amount(
                'After ${d.cycle['buffer_pct']}% buffer',
                dashboardAmount(d.spendable),
              ),
              _Amount('Daily limit from now', dashboardAmount(d.daily)),
              if (d.modern)
                _Amount(
                  'Today’s starting allowance',
                  dashboardAmount(d.raw['today_allowance_cents']),
                ),
              _Amount('Spent today', dashboardAmount(d.spent)),
              if (d.remaining != null)
                _Amount(
                  d.remaining! < 0 ? 'Over today' : 'Remaining today',
                  dashboardAmount(d.remaining!.abs()),
                ),
              _Forecast(d),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data, f = d.forecast;
    final amount = [
      d.modern ? d.remaining ?? d.daily : d.daily,
      d.balance,
      f?['projected_balance_cents'] as int?,
    ][index];
    final spent = d.raw['non_bill_today_cents'] as int? ?? d.spent;
    final used =
        spent /
        ((d.raw['today_allowance_cents'] as int? ?? d.daily).clamp(
          1,
          double.infinity,
        ));
    final status = (d.remaining ?? 0) < 0 && !d.shortfall
        ? 'Over today'
        : d.shortfall
        ? 'Reserves exceed balance'
        : switch (f?['risk_level']) {
            'shortfall' => 'Possible shortfall',
            'watch' => 'Watch your spending',
            'savings_at_risk' => 'Savings at risk',
            'on_track' => 'On track to payday',
            _ => f == null ? 'Learning your routine' : 'Payday forecast',
          };
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return GlassPanel(
      deep: true,
      child: CustomPaint(
        painter: const BrandWaves(),
        child: GestureDetector(
          onHorizontalDragEnd: (e) => setState(
            () => index = (index + (e.primaryVelocity! < 0 ? 1 : 2)) % 3,
          ),
          onTap: widget.hidden ? null : details,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: DefaultTextStyle(
              style: const TextStyle(color: Colors.white, fontSize: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          children: [
                            for (final (i, label) in [
                              'Today',
                              'Balance',
                              'Payday',
                            ].indexed)
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: index == i
                                      ? const Color(0xff42f0c1)
                                      : Colors.white70,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                  ),
                                  minimumSize: const Size(40, 42),
                                ),
                                onPressed: () => setState(() => index = i),
                                child: Text(tr(label)),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: widget.toggle,
                        tooltip: tr(
                          widget.hidden ? 'Show amounts' : 'Hide amounts',
                        ),
                        icon: Icon(
                          widget.hidden
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(
                      [
                        d.modern
                            ? (d.remaining ?? 0) < 0
                                  ? 'Over today'
                                  : 'Available to spend today'
                            : 'Daily limit from now',
                        'Current balance',
                        'Expected payday balance',
                      ][index],
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AnimatedSwitcher(
                      duration: widget.hidden ? Duration.zero : duration,
                      child: Text(
                        widget.hidden
                            ? '••••••'
                            : amount == null
                            ? '—'
                            : dashboardAmount(
                                index == 0 ? amount.abs() : amount,
                              ),
                        key: ValueKey((index, amount, widget.hidden)),
                        style: const TextStyle(
                          fontSize: 42,
                          fontWeight: FontWeight.w700,
                          color: Color(0xff42f0c1),
                          letterSpacing: -1.4,
                        ),
                      ),
                    ),
                  ),
                  if (!widget.hidden) ...[
                    const SizedBox(height: 12),
                    if (index == 0) ...[
                      TweenAnimationBuilder<double>(
                        duration: duration,
                        tween: Tween(begin: 0, end: used.clamp(0, 1)),
                        builder: (_, v, child) => LinearProgressIndicator(
                          value: v,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(8),
                          backgroundColor: Colors.white24,
                          color: const Color(0xff42f0c1),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('${tr("Spent today")} · ${dashboardAmount(spent)}'),
                    ],
                    if (index == 1) Text(tr('View breakdown')),
                    if (index == 2)
                      Text(
                        tr(
                          '${d.days} days to payday · ${formatDate(d.payday)}',
                        ),
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          d.shortfall || f?['will_last'] == false
                              ? Icons.warning_amber_rounded
                              : Icons.timeline,
                          color: d.shortfall || f?['will_last'] == false
                              ? Colors.orangeAccent
                              : const Color(0xff42f0c1),
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(tr(status))),
                        const Icon(Icons.chevron_right, color: Colors.white),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> reviewReceipts(BuildContext context, DashboardScreen home) async {
  var changed = false;
  final result = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => ReceiptScreen(
        home.api!,
        home.data.cycle['cycle_id'],
        cycleStart: home.data.cycle['start_date'],
        session: home.receiptSession,
        onSaved: () {
          changed = true;
        },
      ),
    ),
  );
  if (!context.mounted) return;
  if (result == false) {
    home.onLogout();
  } else if (changed || result == true) {
    home.onRefresh?.call();
  }
}

class _Quick extends StatelessWidget {
  const _Quick(this.home, this.expense, this.bill);
  final DashboardScreen home;
  final VoidCallback expense, bill;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Wrap(
      alignment: WrapAlignment.spaceEvenly,
      children: [
        _action(Icons.add, 'Expense', expense),
        _action(Icons.event_outlined, 'Bill', bill),
        if (!display.hidden) ...[
          _action(
            Icons.south_west,
            'Income',
            () => _record(context, home, 'income'),
          ),
          _action(
            Icons.flag_outlined,
            'Goal',
            () => _record(context, home, 'goal'),
          ),
        ],
        if (!kIsWeb &&
            [
              TargetPlatform.android,
              TargetPlatform.iOS,
            ].contains(defaultTargetPlatform) &&
            !display.hidden)
          _action(
            Icons.mail_outline,
            'Receipt',
            () => reviewReceipts(context, home),
          ),
      ],
    ),
  );
  Widget _action(IconData icon, String label, VoidCallback tap) => TextButton(
    onPressed: tap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon), Text(tr(label))],
    ),
  );
}

Future<void> _record(
  BuildContext context,
  DashboardScreen home,
  String kind, [
  Json? goal,
]) async {
  String name = '', value = '', error = '';
  bool saving = false;
  final title = {
    'goal': 'New savings goal',
    'income': 'Additional income',
    'deposit': 'Contribution',
    'withdrawal': 'Withdrawal',
  }[kind]!;
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          scrollable: true,
          title: Text(tr(title)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (goal == null)
                TextField(
                  decoration: InputDecoration(labelText: tr('Name')),
                  maxLength: 60,
                  onChanged: (v) => name = v.trim(),
                ),
              TextField(
                decoration: InputDecoration(
                  labelText: tr(kind == 'goal' ? 'Target (RM)' : 'Amount (RM)'),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (v) => value = v.trim(),
              ),
              Text(
                tr(
                  kind == 'income'
                      ? 'Only include money received outside your opening balance.'
                      : 'Goal entries track your savings separately. They do not move money or change your spending balance.',
                ),
              ),
              if (error.isNotEmpty)
                Text(
                  tr(error),
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if ((goal == null && name.isEmpty) ||
                          !RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(value) ||
                          double.parse(value) <= 0) {
                        update(
                          () => error = 'Enter a name and a positive amount.',
                        );
                        return;
                      }
                      update(() => saving = true);
                      try {
                        await home.api!.finance(kind, {
                          'cycle_id': home.data.cycle['cycle_id'],
                          'amount': value,
                          if (goal == null) 'name': name,
                          if (goal != null) 'goal_id': goal['id'],
                        });
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } on ApiError catch (e) {
                        if (ctx.mounted) {
                          update(() {
                            saving = false;
                            error = e.message;
                          });
                        }
                      }
                    },
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    ),
  );
  if (saved == true && context.mounted) home.onRefresh?.call();
}

class _Feed extends StatelessWidget {
  const _Feed(this.home, this.select);
  final DashboardScreen home;
  final ValueChanged<String> select;
  @override
  Widget build(BuildContext context) {
    final rows = home.data
        .rows('feed')
        .where((r) => display.recommendations || r['priority'] <= 2);
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassPanel(
              child: ListTile(
                leading: Icon(
                  r['kind'] == 'bill'
                      ? Icons.calendar_today_outlined
                      : Icons.auto_awesome_outlined,
                ),
                title: Text(tr(r['message'])),
                onTap: () => select(r['kind']),
                trailing: r['priority'] > 2 && home.api != null
                    ? IconButton(
                        tooltip: tr('Dismiss'),
                        icon: const Icon(Icons.close),
                        onPressed: () async {
                          try {
                            await home.api!.dismissInsight(r['id']);
                            if (context.mounted) home.onRefresh?.call();
                          } on ApiError catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.message)),
                              );
                            }
                          }
                        },
                      )
                    : const Icon(Icons.chevron_right),
              ),
            ),
          ),
      ],
    );
  }
}

class _Recent extends StatelessWidget {
  const _Recent(this.data, this.select);
  final Profile data;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) => GlassPanel(
    child: Column(
      children: [
        for (final (label, tab, items) in [
          ('Upcoming', 2, data.bills.take(2)),
          ('Recent activity', 1, data.rows('activity').take(3)),
        ])
          if (items.isNotEmpty) ...[
            ListTile(
              title: Text(
                tr(label),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              trailing: const Icon(Icons.arrow_forward),
              onTap: () => select(tab),
            ),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: _Amount(
                  "${item['name']} · ${item['due_date'] ?? item['day']}",
                  dashboardAmount(item['amount_cents'] ?? item['amount']),
                ),
              ),
            const SizedBox(height: 10),
          ],
      ],
    ),
  );
}

class _Reports extends StatefulWidget {
  const _Reports(this.home, this.initial);
  final int initial;
  final DashboardScreen home;
  @override
  State<_Reports> createState() => _ReportsState();
}

class _ReportsState extends State<_Reports> {
  late int section = widget.initial;
  int monthsCount = 6;
  @override
  void didUpdateWidget(_Reports oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.home.data != widget.home.data) {
      skipped.clear();
      reduction = purchase = weekend = extraGoal = 0;
    }
  }

  double reduction = 0, purchase = 0, weekend = 0, extraGoal = 0;
  String? category;
  int daysShown = 84;
  DateTimeRange? range;
  final skipped = <int>{};
  @override
  Widget build(BuildContext context) {
    final home = widget.home, d = home.data;
    final all = d.rows('months');
    final m = all
        .skip((all.length - monthsCount).clamp(0, all.length))
        .toList();
    final history = d.rows('routine');
    final filtered = history.where((r) {
      final day = DateTime.parse(r['day']);
      if (range != null) {
        return !day.isBefore(range!.start) && !day.isAfter(range!.end);
      }
      return !day.isBefore(todayMY().subtract(Duration(days: daysShown)));
    }).toList();
    final h = section == 1 ? filtered : history;
    final trends = d.rows('trends');
    final names = trends.map((r) => r['name'] as String).toSet().toList();
    final selected = names.contains(category) ? category : names.firstOrNull;
    final cycles = d.rows('completed');
    final f = d.forecast;
    final path = (f?['daily_projection'] as List? ?? []).cast<Json>();
    int delta = -purchase.round() * 100;
    final simulated = <int>[];
    for (final row in path) {
      final spend = row['spend_cents'] as int;
      final date = DateTime.parse(row['date']);
      final weekendCut = date.weekday > 5 ? (spend * weekend / 100).round() : 0;
      delta += (reduction.round() * 100 + weekendCut).clamp(0, spend);
      for (final (i, bill) in d.bills.indexed) {
        final due = DateTime.parse(bill['due_date']);
        if (skipped.contains(i) &&
            (date == due || (row == path.first && due.isBefore(date)))) {
          delta += bill['amount_cents'] as int;
        }
      }
      simulated.add((row['balance_cents'] as int) + delta);
    }
    List<int> values(List<Json> rows, String key) => [
      for (final r in rows) r[key] as int,
    ];
    final labels = [for (final row in m) row['month'].toString()];
    final net = [
      for (final row in m) (row['income'] as int) - (row['expenses'] as int),
    ];
    final days = List.generate(
      7,
      (i) => h.where((r) => DateTime.parse(r['day']).weekday == i + 1).toList(),
    );
    int average(List<Json> rows) => rows.isEmpty
        ? 0
        : (values(rows, 'amount').reduce((a, b) => a + b) / rows.length)
              .round();
    final growth = d.rows('growth');
    final goal =
        (d.inputs['protected_savings_cents'] as int) + extraGoal.round() * 100;
    final theme = Theme.of(context);
    final heading = theme.textTheme.titleMedium;
    final accent = theme.colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final (i, name) in [
              'Overview',
              'Spending',
              'Savings',
              'Forecast',
            ].indexed)
              ChoiceChip(
                showCheckmark: false,
                label: Text(tr(name)),
                selected: section == i,
                onSelected: (_) => setState(() => section = i),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (section == 0 || section == 2) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final n in [3, 6, 12])
                ChoiceChip(
                  label: Text('$n ${tr("months")}'),
                  selected: monthsCount == n,
                  onSelected: (_) => setState(() => monthsCount = n),
                ),
            ],
          ),
          Text(tr('Recorded months only. The current month is partial.')),
        ],
        if (section == 0) ...[
          if (d.cycle["income_amount"] is num)
            _Amount(
              "Income included in opening balance",
              dashboardAmount(
                ((d.cycle["income_amount"] as num) * 100).round(),
              ),
            ),
          _Amount("Income received after opening", dashboardAmount(d.received)),
          if (home.api != null)
            TextButton.icon(
              onPressed: () => _record(context, home, 'income'),
              icon: const Icon(Icons.add),
              label: Text(tr('Additional income')),
            ),
          _Plot(
            'Income vs expenses',
            labels,
            values(m, 'income'),
            other: values(m, 'expenses'),
            bars: true,
            legend: 'Income / Expenses',
          ),
          _Plot('Monthly surplus', labels, net, bars: true),
          if (selected != null) ...[
            Wrap(
              spacing: 6,
              children: [
                for (final name in names)
                  ChoiceChip(
                    label: Text(name),
                    selected: selected == name,
                    onSelected: (_) => setState(() => category = name),
                  ),
              ],
            ),
            _Plot('Category trend', labels, [
              for (final label in labels)
                trends
                    .where((r) => r['name'] == selected && r['month'] == label)
                    .fold<int>(0, (sum, r) => sum + (r['amount'] as int)),
            ]),
          ],
          if (m.isNotEmpty)
            Text(
              tr(
                'Base income is assigned to the start of each pay cycle. Opening balances are excluded.',
              ),
            ),
        ],
        if (section == 1) ...[
          Text(tr('Everyday spending · completed days'), style: heading),
          Wrap(
            spacing: 6,
            children: [
              for (final n in [7, 30, 84])
                ChoiceChip(
                  label: Text('$n ${tr("days")}'),
                  selected: range == null && daysShown == n,
                  onSelected: (_) => setState(() {
                    daysShown = n;
                    range = null;
                  }),
                ),
              if (history.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    final result = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime.parse(history.first['day']),
                      lastDate: DateTime.parse(history.last['day']),
                    );
                    if (mounted && result != null) {
                      setState(() => range = result);
                    }
                  },
                  child: Text(tr('Custom')),
                ),
            ],
          ),
          if (h.isEmpty)
            Text(tr('Learning your routine'))
          else ...[
            _Plot(
              'Typical weekday',
              [for (final day in _Week.days) tr(day)],
              [for (final rows in days) average(rows)],
              bars: true,
            ),
            _Plot(
              'Weekdays vs weekends',
              [tr('Weekdays'), tr('Weekends')],
              [
                average(days.take(5).expand((e) => e).toList()),
                average(days.skip(5).expand((e) => e).toList()),
              ],
              bars: true,
            ),
            _Plot(
              'Spending frequency',
              [for (final day in _Week.days) tr(day)],
              [
                for (final rows in days)
                  rows.where((r) => r['amount'] > 0).length,
              ],
              bars: true,
              unit: 'days',
            ),
            GlassPanel(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Spending calendar'), style: heading),
                  Text('${h.first["day"]} – ${h.last["day"]}'),
                  LayoutBuilder(
                    builder: (_, box) {
                      final peak = values(
                        h,
                        'amount',
                      ).reduce((a, b) => a > b ? a : b);
                      final byDay = {
                        for (final r in h) r['day']: r['amount'] as int,
                      };
                      final first = DateTime.parse(h.first['day']);
                      final start = first.subtract(
                        Duration(days: first.weekday - 1),
                      );
                      final count =
                          DateTime.parse(h.last['day'])
                              .difference(start)
                              .inDays +
                          1;
                      return Wrap(
                        children: [
                          for (int i = 0; i < count; i++)
                            Builder(
                              builder: (_) {
                                final day = start.add(Duration(days: i)),
                                    amount = byDay[iso(day)];
                                return SizedBox(
                                  width: box.maxWidth / 7 - .1,
                                  height: 38,
                                  child: amount == null
                                      ? null
                                      : Tooltip(
                                          triggerMode: TooltipTriggerMode.tap,
                                          message:
                                              '${iso(day)} · ${dashboardAmount(amount)}',
                                          child: Container(
                                            margin: const EdgeInsets.all(2),
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(7),
                                              color: accent.withValues(
                                                alpha: peak == 0
                                                    ? 0.06
                                                    : .06 + .45 * amount / peak,
                                              ),
                                            ),
                                            child: FittedBox(
                                              child: Text('${day.day}'),
                                            ),
                                          ),
                                        ),
                                );
                              },
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            _Plot(
              'This week vs today’s allowance',
              [for (final r in d.trend) r['date'] as String],
              values(d.trend, 'amount_cents'),
              other: List.filled(7, d.raw['today_allowance_cents'] as int),
              legend: 'Total spent / Today’s allowance',
            ),
          ],
        ],
        if (section == 2) ...[
          if (home.api != null)
            FilledButton.icon(
              onPressed: () => _record(context, home, 'goal'),
              icon: const Icon(Icons.flag_outlined),
              label: Text(tr('New savings goal')),
            ),
          for (final g in d.rows('goals'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: GlassPanel(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(g['name'], style: heading),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: ((g['saved'] as int) / (g['target'] as int)).clamp(
                        0,
                        1,
                      ),
                    ),
                    Text(
                      '${dashboardAmount(g["saved"])} / ${dashboardAmount(g["target"])}',
                    ),
                    if (g['saved'] >= g['target']) Text(tr('Goal reached')),
                    if (home.api != null)
                      Wrap(
                        children: [
                          for (final k in ['deposit', 'withdrawal'])
                            TextButton(
                              onPressed: () => _record(context, home, k, g),
                              child: Text(
                                tr(
                                  k == 'deposit'
                                      ? 'Contribution'
                                      : 'Withdrawal',
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          _Plot('Savings growth', [
            for (final r in growth) r['day'] as String,
          ], values(growth, 'amount')),
          _Plot(
            'Monthly savings rate',
            [
              for (final r in m)
                if (r['income'] > 0) r['month'] as String,
            ],
            [
              for (final (i, r) in m.indexed)
                if (r['income'] > 0) (100 * net[i] / r['income']).round(),
            ],
            unit: '%',
          ),
          Text(
            tr(
              'Savings rate uses surplus divided by income. Goal deposits are shown separately.',
            ),
          ),
          if (cycles.isNotEmpty)
            _Plot(
              'Surplus vs protected savings',
              [for (final r in cycles) r['day'] as String],
              values(cycles, 'amount'),
              other: values(cycles, 'target'),
              legend: 'Surplus / Target',
              bars: true,
            ),
          if (f != null)
            _Amount(
              'Projected cycle surplus',
              dashboardAmount(f['projected_surplus_cents']),
            ),
        ],
        if (section == 3) ...[
          _Forecast(d),
          if (path.isNotEmpty) ...[
            Text(tr('What if? · Normal routine to payday'), style: heading),
            Text(
              '${tr("Daily reduction")} · ${dashboardAmount(reduction.round() * 100)}',
            ),
            Slider(
              value: reduction,
              max: 100,
              divisions: 100,
              onChanged: (v) => setState(() => reduction = v),
            ),
            Text(
              '${tr("One-off purchase")} · ${dashboardAmount(purchase.round() * 100)}',
            ),
            Slider(
              value: purchase,
              max: 1000,
              divisions: 200,
              onChanged: (v) => setState(() => purchase = v),
            ),
            ExpansionTile(
              title: Text(tr('More scenarios')),
              children: [
                Text('${tr("Weekend reduction")} · ${weekend.round()}%'),
                Slider(
                  value: weekend,
                  max: 100,
                  divisions: 20,
                  onChanged: (v) => setState(() => weekend = v),
                ),
                Text(
                  '${tr("Extra savings target")} · ${dashboardAmount(extraGoal.round() * 100)}',
                ),
                Slider(
                  value: extraGoal,
                  max: 1000,
                  divisions: 100,
                  onChanged: (v) => setState(() => extraGoal = v),
                ),
                for (final (i, bill) in d.bills.indexed)
                  CheckboxListTile(
                    value: skipped.contains(i),
                    title: Text(
                      '${tr("Skip")} ${bill["name"]} · ${bill["due_date"]}',
                    ),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        skipped.add(i);
                      } else {
                        skipped.remove(i);
                      }
                    }),
                  ),
                TextButton(
                  onPressed: () => setState(() {
                    reduction = purchase = weekend = extraGoal = 0;
                    skipped.clear();
                  }),
                  child: Text(tr('Reset simulation')),
                ),
              ],
            ),
            _Amount('Simulated balance', dashboardAmount(simulated.last)),
            _Amount(
              'Above / below protected savings',
              dashboardAmount(simulated.last - goal),
            ),
            _Plot(
              'Payday balance',
              [for (final r in path) r['date'] as String],
              values(path, 'balance_cents'),
              other: simulated,
              legend: 'Normal / Simulation',
            ),
            _Plot(
              'Everyday spending vs bills',
              [for (final r in path) r['date'] as String],
              values(path, 'spend_cents'),
              other: values(path, 'bill_cents'),
              legend: 'Routine / Bills',
              bars: true,
            ),
            _Plot(
              'Projected category spending',
              (f!['category_projection'] as Json).keys.toList(),
              (f['category_projection'] as Json).values.cast<int>().toList(),
              bars: true,
            ),
            if (f['prediction_interval'] != null)
              _Amount(
                'Typical full-day range',
                '${dashboardAmount(f["prediction_interval"]["low"])} – ${dashboardAmount(f["prediction_interval"]["high"])}',
              ),
            if (f['rmse_cents'] != null)
              _Amount('Daily RMSE', dashboardAmount(f['rmse_cents'])),
            if (f['wape_pct'] != null)
              _Amount('Daily WAPE', '${f["wape_pct"]}%'),
            if (f['mae_cents'] != null)
              _Amount(
                'Past daily error (MAE)',
                dashboardAmount(f['mae_cents']),
              ),
            Text(
              tr(
                'Simulations do not change your records. Bills stay reserved.',
              ),
            ),
          ],
        ],
        const SizedBox(height: 18),
      ],
    );
  }
}

class _Plot extends StatefulWidget {
  const _Plot(
    this.title,
    this.labels,
    this.values, {
    this.other,
    this.legend,
    this.bars = false,
    this.unit = 'RM',
  });
  final String title, unit;
  final List<String> labels;
  final List<int> values;
  final List<int>? other;
  final String? legend;
  final bool bars;
  @override
  State<_Plot> createState() => _PlotState();
}

class _PlotState extends State<_Plot> {
  int? active;
  @override
  Widget build(BuildContext context) {
    final w = widget, n = w.values.length;
    final i = (active ?? n - 1).clamp(0, n);
    final index = i >= n ? n - 1 : i;
    final primary = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffffb387)
        : const Color(0xffb85324);
    final series = [
      (w.values, primary),
      if (w.other != null) (w.other!, secondary),
    ];
    String show(int v) =>
        w.unit == 'RM' ? dashboardAmount(v) : '$v ${tr(w.unit)}';
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: GlassPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr(w.title), style: Theme.of(context).textTheme.titleMedium),
            if (n == 0)
              Text(tr('No records yet'))
            else ...[
              if (w.legend != null)
                Wrap(
                  spacing: 12,
                  children: [
                    for (final (j, label) in w.legend!.split(' / ').indexed)
                      Text(
                        '● ${tr(label)}',
                        style: TextStyle(color: series[j].$2),
                      ),
                  ],
                ),
              Semantics(
                liveRegion: true,
                child: Text(
                  '${w.labels[index]}   ${series.map((s) => show(s.$1[index])).join("  /  ")}',
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (_, box) {
                  void pick(double x) {
                    final next =
                        ((x / box.maxWidth) * (w.bars ? n : n - 1) -
                                (w.bars ? 0.5 : 0))
                            .round()
                            .clamp(0, n - 1);
                    if (active != next) setState(() => active = next);
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (e) => pick(e.localPosition.dx),
                    onHorizontalDragUpdate: (e) => pick(e.localPosition.dx),
                    child: SizedBox(
                      height: 120,
                      width: box.maxWidth,
                      child: IgnorePointer(
                        child: w.bars
                            ? BarChart(
                                BarChartData(
                                  minY: [
                                    0,
                                    ...series.expand((e) => e.$1),
                                  ].reduce((a, b) => a < b ? a : b).toDouble(),
                                  maxY: [
                                    1,
                                    ...series.expand((e) => e.$1),
                                  ].reduce((a, b) => a > b ? a : b).toDouble(),
                                  titlesData: const FlTitlesData(show: false),
                                  borderData: FlBorderData(show: false),
                                  gridData: const FlGridData(show: false),
                                  barGroups: [
                                    for (int j = 0; j < n; j++)
                                      BarChartGroupData(
                                        x: j,
                                        barsSpace: 0,
                                        barRods: [
                                          for (final s in series)
                                            BarChartRodData(
                                              toY: s.$1[j].toDouble(),
                                              width:
                                                  (box.maxWidth /
                                                          n /
                                                          series.length *
                                                          .76)
                                                      .clamp(.1, 24),
                                              color: s.$2.withValues(
                                                alpha: index == j ? 1 : .65,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(3),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                                duration: duration,
                              )
                            : LineChart(
                                LineChartData(
                                  titlesData: const FlTitlesData(show: false),
                                  borderData: FlBorderData(show: false),
                                  gridData: const FlGridData(show: false),
                                  lineBarsData: [
                                    for (final (j, s) in series.indexed)
                                      LineChartBarData(
                                        color: s.$2,
                                        barWidth: 2.6,
                                        dashArray: j == 0 ? null : [5, 4],
                                        spots: [
                                          for (int k = 0; k < n; k++)
                                            FlSpot(
                                              k.toDouble(),
                                              s.$1[k].toDouble(),
                                            ),
                                        ],
                                        dotData: FlDotData(
                                          checkToShowDot: (spot, bar) =>
                                              spot.x == index,
                                        ),
                                      ),
                                  ],
                                ),
                                duration: duration,
                              ),
                      ),
                    ),
                  );
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final label in [
                    w.labels.first,
                    if (n > 1) w.labels.last,
                  ])
                    Flexible(
                      child: Text(label, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
