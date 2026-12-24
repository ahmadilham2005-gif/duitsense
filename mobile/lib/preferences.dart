import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final display = DisplayPreferences();

class DisplayPreferences extends ChangeNotifier {
  Map<String, dynamic> values = {};
  String? key;
  ThemeMode get mode => ThemeMode.values.firstWhere(
    (m) => m.name == values['theme'],
    orElse: () => ThemeMode.system,
  );
  bool get hidden => values['hidden'] == true;
  bool get reduced => values['motion'] == true;
  bool get larger => values['large'] == true;
  bool get recommendations => values['tips'] != false;
  String get scenario => values['scenario'] ?? 'normal';

  Future<void> load(int? uid) async {
    final fromLogin = key == null;
    key = uid == null ? null : 'settings.v1.$uid';
    final initialLanguage =
        fromLogin && key != null && values['language'] == 'ms' ? 'ms' : 'en';
    values = {};
    if (key != null) {
      final prefs = await SharedPreferences.getInstance();
      values = jsonDecode(prefs.getString(key!) ?? '{}');
      values.putIfAbsent('language', () => initialLanguage);
    }
    notifyListeners();
  }

  Future<void> change(BuildContext context, String field, Object value) async {
    final previous = values;
    final updated = values = {...values, field: value};
    notifyListeners();
    final target = key;
    if (target == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(target, jsonEncode(updated))) {
        throw StateError('save');
      }
    } catch (_) {
      if (identical(updated, values)) {
        values = previous;
        notifyListeners();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save preference.')),
          );
        }
      }
    }
  }
}
