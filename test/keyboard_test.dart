// The on-screen keyboard on the till: a 1280x800 tablet held sideways, with
// the keyboard covering 390 of its 800 pixels (as measured on the Okapi Tab8
// Pro). Boxes with text fields must stay in one piece: nothing overflowing,
// their buttons above the keyboard, and the screen behind them unharmed.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/state/app_state.dart';
import 'package:vault_pos/ui/app.dart';
import 'package:vault_pos/ui/attendants_screen.dart';
import 'package:vault_pos/ui/theme.dart';

const _keyboard = 390.0; // physical pixels
const _height = 800.0;
const _ratio = 1.5;

/// The lowest point (in the app's units) that the keyboard leaves visible.
const _visibleBottom = (_height - _keyboard) / _ratio;

Future<void> _keyboardUp(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _keyboardDown(WidgetTester tester) async {
  tester.view.viewInsets = FakeViewPadding.zero;
  await tester.pump(const Duration(milliseconds: 300));
}

void _buttonAboveKeyboard(WidgetTester tester, String label) {
  final rect = tester.getRect(find.text(label).last);
  expect(
    rect.bottom,
    lessThanOrEqualTo(_visibleBottom),
    reason: '"$label" must stay above the keyboard',
  );
}

/// The app's own font, so text is as wide here as on the tablet (the test
/// font draws every letter as a full square, which makes the till's top bar
/// look too wide when it is not).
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

  testWidgets('boxes with text fields fit above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(1280, _height);
    tester.view.devicePixelRatio = _ratio;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(VaultPosApp(services: buildDemoServices()));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), '0772000111');
    await tester.tap(find.text('SIGN IN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    // The till's Withdraw box.
    await tester.tap(find.text('WITHDRAW').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Withdraw Funds'), findsOneWidget);
    await _keyboardUp(tester);
    expect(tester.takeException(), isNull);
    _buttonAboveKeyboard(tester, 'WITHDRAW');
    _buttonAboveKeyboard(tester, 'CANCEL');
    // The amount field is in view above the keyboard, not under it.
    final field = tester.getRect(find.byType(TextField).last);
    expect(field.bottom, lessThanOrEqualTo(_visibleBottom));
    await tester.tap(find.text('CANCEL').last);
    await _keyboardDown(tester);
    await tester.pump(const Duration(seconds: 1)); // the box fades out

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the Add Attendant box fits above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(1280, _height);
    tester.view.devicePixelRatio = _ratio;
    addTearDown(tester.view.reset);

    final app = AppState(buildDemoServices());
    await tester.runAsync(() => app.login(Role.vendor, '0772000111'));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: AttendantsScreen(app: app),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('+ ADD ATTENDANT'));
    await tester.pump(const Duration(milliseconds: 500));
    await _keyboardUp(tester);
    expect(tester.takeException(), isNull);
    _buttonAboveKeyboard(tester, 'ADD');
    _buttonAboveKeyboard(tester, 'CANCEL');
    // Typing into the last field brings it into view, still above the keys.
    await tester.tap(find.byType(TextField).last);
    await tester.pump(const Duration(milliseconds: 400));
    final phone = tester.getRect(find.byType(TextField).last);
    expect(phone.bottom, lessThanOrEqualTo(_visibleBottom));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
