import 'api_service.dart';

DateTime todayMY() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  return DateTime(now.year, now.month, now.day);
}

String iso(DateTime date) => date.toIso8601String().split('T').first;
const months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
String formatDate(DateTime d) => '${d.day} ${months[d.month - 1]} ${d.year}';
String rm(int cents) => 'RM ${(cents / 100).toStringAsFixed(2)}';

class Profile {
  Profile.fromJson(Json data)
    : received = data['received_cents'] as int? ?? 0,
      cycle = data['cycle'] as Json,
      inputs = data['forecast_inputs'] as Json,
      forecast = data['forecast'] as Json?,
      spendingType = data['spending_type'] as String?,
      trend = (data['weekly_trend'] as List).cast<Json>(),
      categories = (data['by_category'] as List).cast<Json>(),
      bills = (data['upcoming_bills'] as List).cast<Json>(),
      remaining = data['remaining_today_cents'] as int?,
      shortfall = data['shortfall'] == true,
      daily = data['safe_daily_limit_cents'] as int,
      spent = data['spent_today_cents'] as int,
      spendable = data['spendable_cents'] as int {
    if (trend.length != 7 ||
        cycle['cycle_id'] is! int ||
        DateTime.tryParse(cycle['next_payday'].toString()) == null ||
        inputs['days_remaining'] is! int ||
        inputs['current_balance_cents'] is! int ||
        inputs['daily_spending_cents'] is! List) {
      throw const FormatException();
    }
  }
  final int received;
  final Json cycle, inputs;
  final Json? forecast;
  final String? spendingType;
  final List<Json> trend, categories, bills;
  final int? remaining;
  final bool shortfall;
  final int daily, spent, spendable;

  int get days => inputs['days_remaining'];
  int get balance => inputs['current_balance_cents'];
  DateTime get payday => DateTime.parse(cycle['next_payday']);
  // Use the server's daily scenario rates. Include overdue unpaid bills
  // and exclude bills falling on or after the selected end date.
  Json? projection(
    int? period,
    String scenario, {
    bool recurring = true,
    Map? expected,
  }) {
    final base = forecast;
    if (base == null) return null;
    final rates = base['scenarios'] as Json;
    final incomeDay = DateTime.tryParse(expected?['day'] ?? '');
    final include =
        incomeDay != null &&
        expected?['cycle'] == cycle['cycle_id'] &&
        incomeDay.isAfter(todayMY()) &&
        incomeDay.isBefore(payday);
    if (((period == null || period >= days) && recurring && !include) ||
        rates.values.any((v) => v['daily_spend_cents'] == null)) {
      return {...base, ...(rates[scenario] as Json), 'period': days};
    }
    if (period == null || period > days) period = days;
    final end = payday.subtract(Duration(days: days - period));
    final income = include && incomeDay.isBefore(end)
        ? expected!['amount'] as int
        : 0;
    final reserved = bills
        .where((b) => recurring || (b['frequency'] ?? 'ONCE') == 'ONCE')
        .where((b) => DateTime.parse(b['due_date']).isBefore(end))
        .fold<int>(0, (sum, b) => sum + (b['amount_cents'] as int));
    final estimates = <String, Json>{};
    for (final rate in rates.entries) {
      final amount =
          balance +
          income -
          reserved -
          period * (rate.value['daily_spend_cents'] as int);
      estimates[rate.key] = {
        'projected_balance_cents': amount,
        'will_last': amount >= inputs['protected_savings_cents'],
      };
    }
    return {
      ...base,
      ...estimates[scenario]!,
      'period': period,
      'scenarios': estimates,
    };
  }

  String get label => switch (spendingType) {
    'saver' => 'Saver',
    'balanced' => 'Balanced',
    'impulsive' => 'Impulsive',
    _ => 'Learning',
  };
  String get insight => switch (spendingType) {
    'saver' =>
      'You tend to spend below your plan. Review your savings goal at payday.',
    'balanced' => 'Your spending is close to your plan. Check upcoming bills before larger purchases.',
    'impulsive' =>
      'Your spending often runs above plan. Try a smaller daily target for ${categories.isEmpty ? 'your biggest category' : categories.first['category']}.',
    _ => 'A profile needs a positive spending plan, seven completed days and spending on at least three of the last 30 days in this cycle.',
  };
}

// Separate, read-only sample. Never persisted or returned after an API error.
Profile sampleProfile() {
  final now = todayMY();
  String on(int offset) => iso(now.add(Duration(days: offset)));
  const values = [1200, 2700, 1800, 3250, 700, 1950, 900];
  return Profile.fromJson({
    'cycle': {
      'cycle_id': 0,
      'start_date': on(-10),
      'next_payday': on(10),
      'protected_savings': 50,
      'buffer_pct': 10,
    },
    'forecast_inputs': {
      'current_balance_cents': 40000,
      'days_remaining': 10,
      'protected_savings_cents': 5000,
      'upcoming_bills_cents': 1500,
      'daily_spending_cents': [1200, 1150, 950, 700, ...values.take(6)],
    },
    'forecast': null,
    'spending_type': 'balanced',
    'safe_daily_limit_cents': 3015,
    'spent_today_cents': 900,
    'spendable_cents': 30150,
    'weekly_trend': [
      for (int i = 0; i < 7; i++)
        {'date': on(i - 6), 'amount_cents': values[i]},
    ],
    'by_category': [
      {'category': 'Food', 'amount_cents': 10500},
      {'category': 'Transport', 'amount_cents': 6000},
    ],
    'upcoming_bills': [
      {'name': 'Mobile plan', 'due_date': on(3), 'amount_cents': 1500},
    ],
  });
}
