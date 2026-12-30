import 'package:flutter/material.dart';

/// One set of the POS's colours.
class Palette {
  final Color bg;
  final Color surface;
  final Color surfaceVariant;
  final Color accent;
  final Color green;
  final Color red;
  final Color amber;
  final Color text;
  final Color text2;
  final Color purple;

  /// Text and icons on a coloured button or band (white in both themes).
  final Color onFill;

  /// The toast's background.
  final Color toast;
  final Brightness brightness;

  const Palette({
    required this.bg,
    required this.surface,
    required this.surfaceVariant,
    required this.accent,
    required this.green,
    required this.red,
    required this.amber,
    required this.text,
    required this.text2,
    required this.purple,
    required this.onFill,
    required this.toast,
    required this.brightness,
  });
}

/// Dark: the previous app's own colours, from its `colors.xml` and layouts.
/// Nothing here is a new choice.
const darkPalette = Palette(
  bg: Color(0xFF0F1117), // bg_dark
  surface: Color(0xFF1A1D26), // surface_dark
  surfaceVariant: Color(0xFF252836), // surface_variant
  accent: Color(0xFF4A90E2), // accent_blue
  green: Color(0xFF2E7D32), // success_green
  red: Color(0xFFC62828), // error_red
  amber: Color(0xFFF57F17), // warning_amber
  text: Color(0xFFFFFFFF), // text_primary
  text2: Color(0xFF9EA3B0), // text_secondary
  purple: Color(0xFF7C3AED), // the Withdraw button
  onFill: Color(0xFFFFFFFF),
  toast: Color(0xFF3A3D48),
  brightness: Brightness.dark,
);

/// Light: the same layout on white, for bright rooms and sunlight. Blue, amber
/// and purple are a shade deeper so text in them stays readable on white.
const lightPalette = Palette(
  bg: Color(0xFFEEF1F6),
  surface: Color(0xFFFFFFFF),
  surfaceVariant: Color(0xFFE2E6EE),
  accent: Color(0xFF1E6FD9),
  green: Color(0xFF2E7D32),
  red: Color(0xFFC62828),
  amber: Color(0xFFB45309),
  text: Color(0xFF111827),
  text2: Color(0xFF5B6475),
  purple: Color(0xFF6D28D9),
  onFill: Color(0xFFFFFFFF),
  toast: Color(0xFF323640),
  brightness: Brightness.light,
);

/// The colours in use right now. Screens read them while they build, so a
/// change of theme takes effect on the next build of each screen.
class C {
  static Palette _p = darkPalette;
  static Palette get palette => _p;
  static bool get isLight => _p.brightness == Brightness.light;
  static void use(Palette p) => _p = p;

  static Color get bg => _p.bg;
  static Color get surface => _p.surface;
  static Color get surfaceVariant => _p.surfaceVariant;
  static Color get accent => _p.accent;
  static Color get green => _p.green;
  static Color get red => _p.red;
  static Color get amber => _p.amber;
  static Color get text => _p.text;
  static Color get text2 => _p.text2;
  static Color get purple => _p.purple;
  static Color get onFill => _p.onFill;
}

/// Light, dark, or as the tablet is set. Chosen on the tablet; kept there.
final themeChoice = ValueNotifier<ThemeMode>(ThemeMode.system);

/// Roboto, as on the previous app (it used Android's standard font).
const fontFamily = 'Roboto';

ThemeData buildTheme() {
  final p = C.palette;
  final dark = p.brightness == Brightness.dark;
  final scheme = (dark ? const ColorScheme.dark() : const ColorScheme.light())
      .copyWith(
        primary: p.accent,
        onPrimary: p.onFill,
        secondary: p.accent,
        onSecondary: p.onFill,
        surface: p.surface,
        onSurface: p.text,
        error: p.red,
        onError: p.onFill,
      );
  OutlineInputBorder box(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(4),
    borderSide: BorderSide(color: color, width: width),
  );
  return ThemeData(
    useMaterial3: false,
    brightness: p.brightness,
    colorScheme: scheme,
    fontFamily: fontFamily,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.bg,
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      elevation: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 20,
        fontWeight: FontWeight.w500,
        color: p.text,
      ),
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 16,
        height: 1.35,
        color: p.text,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.accent,
        textStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          letterSpacing: 1.25,
        ),
      ),
    ),
    // The outlined text box used on the sign-in and search screens.
    inputDecorationTheme: InputDecorationTheme(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      labelStyle: TextStyle(color: p.text2, fontSize: 16),
      floatingLabelStyle: TextStyle(color: p.accent),
      hintStyle: TextStyle(color: p.text2, fontSize: 16),
      border: box(p.text2, 1),
      enabledBorder: box(p.text2, 1),
      focusedBorder: box(p.accent, 2),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: p.accent),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    // Stands in for Android's toast: dark in both themes, as Android's is.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.toast,
      elevation: 4,
      contentTextStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        color: Color(0xFFFFFFFF),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );
}
