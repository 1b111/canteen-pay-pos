// The light theme beside the dark one. Dark keeps the previous app's colours
// exactly; switching keeps whatever is on screen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/ui/app.dart';
import 'package:vault_pos/ui/theme.dart';
import 'package:vault_pos/ui/widgets.dart';

Color _bg(WidgetTester tester) => Theme.of(
  tester.element(find.byType(Scaffold).first),
).scaffoldBackgroundColor;

Color _textOf(WidgetTester tester, String label) =>
    tester.widget<Text>(find.text(label).first).style!.color!;

/// The app's own font, so text is as wide as on the tablet.
Future<void> _loadRoboto() async {
  final loader = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('assets/fonts/Roboto-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);
  tearDown(() => themeChoice.value = ThemeMode.system);

  test('dark is still the previous app\'s colours', () {
    expect(darkPalette.bg, const Color(0xFF0F1117));
    expect(darkPalette.surface, const Color(0xFF1A1D26));
    expect(darkPalette.surfaceVariant, const Color(0xFF252836));
    expect(darkPalette.accent, const Color(0xFF4A90E2));
    expect(darkPalette.green, const Color(0xFF2E7D32));
    expect(darkPalette.red, const Color(0xFFC62828));
    expect(darkPalette.amber, const Color(0xFFF57F17));
    expect(darkPalette.text, const Color(0xFFFFFFFF));
    expect(darkPalette.text2, const Color(0xFF9EA3B0));
    expect(darkPalette.purple, const Color(0xFF7C3AED));
  });

  testWidgets(
    'follows the tablet, and the toggle switches without losing input',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.5;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(VaultPosApp(services: buildDemoServices()));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(C.isLight, isFalse);
      expect(_bg(tester), darkPalette.bg);

      // The tablet switches to light: so does the app.
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(C.isLight, isTrue);
      expect(_bg(tester), lightPalette.bg);
      expect(_textOf(tester, 'CANTEEN PAY'), lightPalette.text);

      // Typed text survives a switch.
      await tester.enterText(find.byType(TextField), '0772000111');
      await tester.tap(find.byType(ThemeToggle));
      await tester.pumpAndSettle();
      expect(C.isLight, isFalse);
      expect(themeChoice.value, ThemeMode.dark);
      expect(_bg(tester), darkPalette.bg);
      expect(_textOf(tester, 'CANTEEN PAY'), darkPalette.text);
      expect(find.text('0772000111'), findsOneWidget);

      // A choice made on the till wins over the tablet's setting.
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(C.isLight, isFalse);

      // Light: the filled Sign In button keeps white text on blue.
      themeChoice.value = ThemeMode.light;
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'SIGN IN'), const Color(0xFFFFFFFF));

      // Signed in, the till draws in light without overflowing.
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(find.byType(ThemeToggle), findsOneWidget);
      expect(_bg(tester), lightPalette.bg);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );
}
