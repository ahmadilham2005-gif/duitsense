import 'dart:math';

// Merchant/category projection of labels.csv. Income and anonymous examples
// have no usable merchant label. Never embed transaction dates or amounts.
const _examples = {
  'Subway Sungai Dua': 'Food & Drinks',
  'Shopee': 'Bills & Utilities',
  'Sushi King': 'Food & Drinks',
  'Gepuk Geng': 'Food & Drinks',
  'Lotus Sungai Dua': 'Food & Drinks',
  'TNB': 'Bills & Utilities',
  'CelcomDigi': 'Bills & Utilities',
  'Spotify': 'Subscriptions',
  'FoodPanda': 'Food & Drinks',
  'Grabfood': 'Food & Drinks',
  'ShopeeFood': 'Food & Drinks',
  'Petronas Sungai Dua': 'Transport',
  'GSC Cinema Queensbay': 'Entertainment',
  'Uniqlo Queensbay': 'Shopping',
  'Guardian Taman Pekaka': 'Health',
  'Bookstore Bayan Lepas': 'Education',
  'ASB': 'Savings',
};

const learnedCategories = {
  'Other',
  'Food & Drinks',
  'Bills & Utilities',
  'Subscriptions',
  'Transport',
  'Entertainment',
  'Shopping',
  'Health',
  'Education',
  'Savings',
};

Set<String> _tokens(String name) => name
    .toLowerCase()
    .split(RegExp('[^a-z0-9]+'))
    .where((t) => t.length > 1)
    .toSet();

// One nearest neighbour using inverse document frequency weighted cosine.
// Abstain on location-only matches and tied labels.
final _samples = _examples.map((name, label) => MapEntry(name, _tokens(name)));
final _weights = <String, double>{
  for (final word in _samples.values.expand((tokens) => tokens).toSet())
    word: log(
      (1 + _samples.length) /
          (1 + _samples.values.where((v) => v.contains(word)).length),
    ),
};

String? suggestCategory(String merchant) {
  final words = _tokens(merchant);
  double norm(Set<String> v) =>
      sqrt(v.fold<double>(0, (sum, t) => sum + pow(_weights[t] ?? 1, 2)));
  double best = 0;
  String? label;
  for (final entry in _samples.entries) {
    final overlap = words.intersection(entry.value);
    if (!overlap.contains(entry.value.first)) continue;
    final score = pow(norm(overlap), 2) / (norm(words) * norm(entry.value));
    if (score > best) {
      best = score;
      label = _examples[entry.key];
    } else if (score == best && label != _examples[entry.key]) {
      label = null;
    }
  }
  return best >= 0.3 ? label : null;
}
