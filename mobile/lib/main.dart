import 'package:material_ui/material_ui.dart';

import 'push_service.dart';
import 'profiling/session_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PushService.init();
  runApp(const DuitSenseApp());
}

class DuitSenseApp extends StatelessWidget {
  const DuitSenseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DuitSense',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: const SessionScreen(),
    );
  }

  ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      brightness: brightness,
      seedColor: const Color(0xFF2E7D6B),
    ),
    inputDecorationTheme: InputDecorationTheme(
      helperMaxLines: 3,
      errorMaxLines: 3,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}
