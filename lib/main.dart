import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'services/demo.dart';
import 'services/live.dart';
import 'services/preview_link.dart';
import 'services/services.dart';
import 'ui/app.dart';
import 'ui/customer_screen.dart';
import 'ui/preview_shell.dart';
import 'ui/theme.dart';

/// On the Android till this is the real app. Opened on a PC (as a web page)
/// it is always the preview with sample data, so a PC can never move money.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const forcedDemo = bool.fromEnvironment('DEMO');
  if (kIsWeb) {
    // The preview has two windows, as the till has two screens: the vendor's
    // (with the pretend readers) and the student's, which only follows.
    if (isStudentWindow) {
      runApp(const StudentWindowApp());
    } else {
      runApp(PreviewShell(services: buildDemoServices()));
    }
    return;
  }

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  // The bars around the app keep the colours they had before.
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: C.surface,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: C.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  await _loadThemeChoice();

  Services services;
  if (forcedDemo) {
    services = buildDemoServices();
  } else {
    try {
      services = await buildLiveServices();
    } catch (e) {
      runApp(_StartupProblem('$e'));
      return;
    }
  }
  runApp(VaultPosApp(services: services));
}

/// Light or dark as last chosen on this till; until then, as the tablet is set.
Future<void> _loadThemeChoice() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    themeChoice.value = switch (prefs.getString('pos_theme')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    themeChoice.addListener(
      () => prefs.setString('pos_theme', themeChoice.value.name),
    );
  } catch (_) {
    // Without saved settings the app simply follows the tablet.
  }
}

/// Started by Android on the till's second screen, the one facing the student.
@pragma('vm:entry-point')
void customerDisplayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CustomerDisplayApp());
}

class _StartupProblem extends StatelessWidget {
  const _StartupProblem(this.detail);
  final String detail;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: C.red, size: 72),
                const SizedBox(height: 14),
                const Text(
                  'The app could not start',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'Close it and open it again. If this keeps happening, '
                  'send this message to the office:\n\n$detail',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, color: C.text2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
