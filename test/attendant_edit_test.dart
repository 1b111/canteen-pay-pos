// The vendor edits an attendant's name or phone from the Attendants screen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/state/app_state.dart';
import 'package:vault_pos/ui/attendants_screen.dart';
import 'package:vault_pos/ui/theme.dart';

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

  testWidgets('vendor edits an attendant: name and phone', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final services = buildDemoServices();
    final world = services.data as DemoWorld;
    final app = AppState(services);
    await tester.runAsync(() => app.login(Role.vendor, '0772000111'));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: AttendantsScreen(app: app),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Grace Namutebi'), findsOneWidget);

    await tester.tap(find.text('EDIT').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Edit Attendant'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, 'Grace');
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, 'Namutebi');
    expect(
      tester.widget<TextField>(fields.at(2)).controller!.text,
      '0772000333',
    );

    // The box still fits with the keyboard up.
    tester.view.viewInsets = const FakeViewPadding(bottom: 390);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(fields.at(1), 'Nakato');
    await tester.enterText(fields.at(2), '0772000444');
    await tester.tap(find.text('SAVE'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Grace Nakato'), findsOneWidget);
    expect(find.textContaining('now sign in with'), findsOneWidget);
    expect(find.textContaining('+256 772 000 444'), findsWidgets);

    // The vendor's own number is refused.
    await tester.pump(const Duration(seconds: 4)); // the toast goes
    await tester.tap(find.text('EDIT').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).at(2), '0772000111');
    await tester.tap(find.text('SAVE'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text("That is the vendor's own number"), findsOneWidget);
    expect(world.worksFor(demoAttendantID), contains('VND001'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
