import 'package:flutter/services.dart';

import 'device_lock.dart';
import 'preferences.dart';

import 'package:material_ui/material_ui.dart';

import 'push_service.dart';
import 'profiling/session_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft]);
  runApp(DuitSenseApp(startup: PushService.init()));
}

class DuitSenseApp extends StatelessWidget {
  const DuitSenseApp({super.key, this.startup});
  final Future<void>? startup;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: display,
      builder: (context, _) => MaterialApp(
        supportedLocales: const [Locale('en'), Locale('ms')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        locale: Locale(display.values['language'] ?? 'en'),
        themeMode: display.mode,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              disableAnimations: media.disableAnimations || display.reduced,
              textScaler: display.larger
                  ? media.textScaler.clamp(minScaleFactor: 1.15)
                  : media.textScaler,
            ),
            child: DeviceLock(child: child!),
          );
        },
        title: 'DuitSense',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: SessionScreen(startup: startup),
      ),
    );
  }

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final base = dark ? const Color(0xff0b1120) : const Color(0xfff3f6fc);
    final surface = dark ? const Color(0xff19243b) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xff101936);
    final accent = dark ? const Color(0xff42f0c1) : const Color(0xff006d5d);
    final colors =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          onPrimary: dark ? base : Colors.white,
          surface: surface,
          onSurface: ink,
          secondary: dark ? const Color(0xffacaeff) : const Color(0xff5446cb),
        );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: base,
      appBarTheme: AppBarTheme(
        backgroundColor: base,
        foregroundColor: ink,
        centerTitle: false,
        scrolledUnderElevation: 0,
        titleTextStyle: ThemeData(brightness: brightness).textTheme.titleLarge!
            .copyWith(
              color: ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -.6,
            ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 5),
        shape: shape,
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(backgroundColor: surface, shape: shape),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: surface,
        indicatorColor: accent.withValues(alpha: .15),
        elevation: 0,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: accent,
        shape: shape,
        tileColor: surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? base : Colors.white,
        helperMaxLines: 3,
        errorMaxLines: 3,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: ink.withValues(alpha: .15)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: ThemeData(brightness: brightness).textTheme.labelLarge!
              .copyWith(fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
    );
  }
}
