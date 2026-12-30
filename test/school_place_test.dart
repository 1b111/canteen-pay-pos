// A field agent records where a school is: location first, then region,
// sub-region and district, saved in the portal's shape. On the 1280x800
// tablet, held sideways.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/core/ug_places.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/state/app_state.dart';
import 'package:vault_pos/ui/agent_screens.dart';
import 'package:vault_pos/ui/theme.dart';

Future<void> _loadRoboto() async {
  final loader = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('assets/fonts/Roboto-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Future<(AppState, DemoWorld, DemoLocation)> _agent(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.5;
  addTearDown(tester.view.reset);
  final services = buildDemoServices();
  final app = AppState(services);
  await tester.runAsync(() => app.login(Role.agent, '0701000222'));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: SchoolsScreen(app: app),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  return (app, services.data as DemoWorld, services.location as DemoLocation);
}

Future<void> _choose(WidgetTester tester, String field, String option) async {
  await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, field));
  await tester.pumpAndSettle();
  // Long lists (13 districts) open with only the first rows built: scroll.
  if (find.text(option).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      find.text(option),
      60,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -120));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(option).last, warnIfMissed: false);
  await tester.pumpAndSettle();
  expect(
    find.descendant(
      of: find.widgetWithText(DropdownButtonFormField<String>, field),
      matching: find.text(option),
    ),
    findsOneWidget,
    reason: '$field should show $option',
  );
}

bool _saveEnabled(WidgetTester tester) {
  final ink = tester.widget<InkWell>(
    find.ancestor(of: find.text('SAVE'), matching: find.byType(InkWell)),
  );
  return ink.onTap != null;
}

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}

void main() {
  setUpAll(_loadRoboto);

  test('districts are found by name', () {
    final count = ugPlaces.values
        .expand((s) => s.values)
        .expand((d) => d)
        .length;
    expect(count, 136);
    expect(ugPlaces.keys, [
      'Central',
      'Western',
      'Eastern',
      'West Nile',
      'Northern',
    ]);
    final w = findDistrict('wakiso district');
    expect(
      (w?.region, w?.subRegion, w?.district),
      ('Central', 'Buganda South', 'Wakiso'),
    );
    expect(findDistrict('Kampala')?.subRegion, 'Kampala');
    expect(findDistrict('Kisaasi'), isNull);
    expect(findDistrict(''), isNull);
  });

  testWidgets('a school with no location asks for it first, then saves', (
    tester,
  ) async {
    final (_, world, _) = await _agent(tester);
    expect(find.text('NO LOCATION'), findsOneWidget);
    expect(find.text('Kampala'), findsOneWidget); // Greenhill's district

    await tester.tap(find.text('Kampala Parents School'));
    await tester.pumpAndSettle();
    expect(find.text('LOCATION'), findsOneWidget);
    expect(find.text('Not set'), findsOneWidget);
    expect(find.text('LATER'), findsOneWidget);
    // Location comes before the area on the screen.
    expect(
      tester.getTopLeft(find.text('LOCATION')).dy,
      lessThan(tester.getTopLeft(find.text('AREA')).dy),
    );
    expect(_saveEnabled(tester), isFalse);

    await tester.tap(find.text('USE CURRENT LOCATION'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('0.313611, 32.581111'), findsOneWidget);
    expect(find.text('±9 m · not saved yet'), findsOneWidget);
    expect(_saveEnabled(tester), isFalse); // area still to pick

    await _choose(tester, 'Region', 'Central');
    await _choose(tester, 'Sub-region', 'Buganda South');
    await _choose(tester, 'District', 'Wakiso');
    expect(_saveEnabled(tester), isTrue);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('SAVE'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    final saved = world.lastPlaceSaved!;
    expect(saved['schoolID'], 'SCH002');
    expect(
      (saved['region'], saved['subRegion'], saved['district'], saved['by']),
      ('Central', 'Buganda South', 'Wakiso', 'FA001'),
    );
    expect((saved['gps'] as GeoFix).lat, 0.313611);
    // On to the students, the location now on file.
    expect(find.text('DETAILS'), findsOneWidget);
    expect(world.schools_[1].hasLocation, isTrue);
    expect(world.schools_[1].location, 'Wakiso');

    await tester.tap(find.text('‹ SCHOOLS'));
    await tester.pumpAndSettle();
    expect(find.text('NO LOCATION'), findsNothing);
    expect(find.text('Wakiso · Buganda South'), findsOneWidget);
    await _done(tester);
  });

  testWidgets('a school with a location goes straight to its students', (
    tester,
  ) async {
    final (_, world, location) = await _agent(tester);
    await tester.tap(find.text('Greenhill Primary School'));
    await tester.pumpAndSettle();
    expect(find.text('DETAILS'), findsOneWidget);
    expect(location.calls, 0);

    await tester.tap(find.text('DETAILS'));
    await tester.pumpAndSettle();
    expect(find.text('0.347596, 32.582520'), findsOneWidget);
    expect(find.text('Central'), findsOneWidget); // picked already
    expect(find.text('LATER'), findsNothing);
    expect(_saveEnabled(tester), isTrue);
    await tester.tap(find.text('SAVE'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    // Saving without a new fix keeps the old one.
    expect(world.lastPlaceSaved!['gps'], isNull);
    expect(world.schools_[0].gps!.lat, 0.347596);
    expect(find.text('DETAILS'), findsOneWidget); // back on the students
    await _done(tester);
  });

  testWidgets('a location problem is shown, and the area can still be saved', (
    tester,
  ) async {
    final (_, world, location) = await _agent(tester);
    location.fail = 'Location is off. Turn it on in the tablet settings.';
    await tester.tap(find.text('Kampala Parents School'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USE CURRENT LOCATION'));
    await tester.pump(const Duration(milliseconds: 800));
    expect(
      find.text('Location is off. Turn it on in the tablet settings.'),
      findsOneWidget,
    );
    expect(find.text('Not set'), findsOneWidget);
    await _choose(tester, 'Region', 'Northern');
    await _choose(tester, 'Sub-region', 'Acholi');
    await _choose(tester, 'District', 'Gulu');
    // Changing the region clears what was below it.
    await _choose(tester, 'Region', 'Eastern');
    expect(_saveEnabled(tester), isFalse);
    await _choose(tester, 'Sub-region', 'Busoga');
    await _choose(tester, 'District', 'Jinja');
    await tester.tap(find.text('SAVE'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(world.lastPlaceSaved!['district'], 'Jinja');
    expect(world.lastPlaceSaved!['gps'], isNull);
    expect(world.schools_[1].hasLocation, isFalse);
    await _done(tester);
  });

  testWidgets('LATER skips to the students without saving', (tester) async {
    final (_, world, _) = await _agent(tester);
    await tester.tap(find.text('Kampala Parents School'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LATER'));
    await tester.pumpAndSettle();
    expect(find.text('DETAILS'), findsOneWidget);
    expect(world.lastPlaceSaved, isNull);
    await _done(tester);
  });
}
