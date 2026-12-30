// A bursar's till: cash for students, in and out, and never a sale. And the
// field agent's school list, which is searched instead of scrolled.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/services/services.dart';
import 'package:vault_pos/state/app_state.dart';
import 'package:vault_pos/state/sale_controller.dart';
import 'package:vault_pos/ui/agent_screens.dart';
import 'package:vault_pos/ui/preview_shell.dart';
import 'package:vault_pos/ui/theme.dart';
import 'package:vault_pos/ui/widgets.dart';

const bursar = Session.vendor(
  contact: demoBursarPhone,
  vendorID: demoBursarID,
  vendorName: 'Greenhill Bursar',
  schoolID: 'SCH001',
  schoolName: 'Greenhill Primary School',
  kind: Session.bursar,
);

Future<void> _until(bool Function() done, {int seconds = 30}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// The sample services with a till already open for [who].
class Till {
  late final DemoWorld world;
  late final Services services;
  late final StudentStore store;
  late final SaleController sale;
  final toasts = <String>[];

  Future<void> open(Session who) async {
    world = DemoWorld();
    services = Services(
      demo: true,
      data: world,
      api: world,
      reader: world.reader,
      cards: world.cards,
      customer: DemoCustomerDisplay(),
      updater: world.updater,
      sessions: MemorySessionStore(),
      cache: MemoryStudentCache(),
    );
    store = StudentStore(services);
    await world.reader.start();
    await store.open(who.schoolID);
    await _until(() => store.lastSync != null);
    sale = SaleController(services, store, who);
    sale.toasts.listen(toasts.add);
  }

  void type(String keys) {
    for (final k in keys.split('')) {
      sale.pressAmountKey(k);
    }
  }

  Future<double> account() async =>
      (await world.watchVendor(demoBursarID).first).balance;
}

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

  test('a bursar signs in like a vendor and is known as a bursar', () async {
    final world = DemoWorld();
    final tills = await world.loginVendor(demoBursarPhone);
    expect(tills, hasLength(1));
    expect(tills.single.isBursar, isTrue);
    expect(tills.single.vendorID, demoBursarID);
    expect(tills.single.isVendor, isTrue, reason: 'same sign-in, same till');
    expect(tills.single.ownerWord, 'bursar');

    // Kept across restarts.
    expect(Session.fromMap(tills.single.toMap())!.isBursar, isTrue);
    // A sign-in saved by an older version of the app has no kind: a vendor.
    final old = Map.of(tills.single.toMap())..remove('kind');
    expect(Session.fromMap(old)!.isBursar, isFalse);

    final vendor = (await world.loginVendor(demoVendorPhone)).single;
    expect(vendor.isBursar, isFalse);
    expect(vendor.ownerWord, 'vendor');

    expect(accountKind(' Bursar '), Session.bursar);
    expect(accountKind('vendor'), '');
    expect(accountKind(null), '');
  });

  test("a bursar's till never starts a sale", () async {
    final till = Till();
    await till.open(bursar);
    final before = till.world.student('SVT00001')!.balance;
    till.type('2500');
    till.sale.charge();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(till.sale.phase, SalePhase.entry, reason: 'CHARGE does nothing');
    expect(till.services.customer.view.value.phase, CustomerPhase.idle);

    // And the server (here its stand-in) refuses a sale on this account.
    await expectLater(
      till.world.purchase(
        studentID: 'SVT00001',
        vendorID: demoBursarID,
        amount: 500,
        ref: Txn.refCard,
        requestId: 'bursar-sale-1',
      ),
      throwsA(
        isA<AppError>().having(
          (e) => e.message,
          'message',
          'A bursar account cannot sell',
        ),
      ),
    );
    expect(till.world.student('SVT00001')!.balance, before);
    final txns = await till.world.vendorTransactions(demoBursarID);
    expect(txns.where((t) => t.type == Txn.purchase), isEmpty);
    till.sale.dispose();
  });

  test("bursar cash deposit: the student's account up, the bursar's down", () async {
    final till = Till();
    await till.open(bursar);
    final student = till.world.student('SVT00002')!.balance;
    final account = await till.account();
    till.type('5000');
    till.sale.cashDeposit();
    expect(till.sale.kind, SaleKind.cashDeposit);
    expect(till.services.customer.view.value.kind, SaleKind.cashDeposit);
    expect(till.services.customer.view.value.bursar, isTrue);
    till.world.reader.pressFinger('SVT00002');
    await _until(() => till.sale.phase == SalePhase.confirm);
    await till.sale.confirm();
    expect(till.sale.phase, SalePhase.success);
    expect(
      till.sale.resultText,
      startsWith('Cash deposit of UGX 5,000 successful!'),
    );
    expect(till.world.student('SVT00002')!.balance, student + 5000);
    expect(await till.account(), account - 5000);
    final t = (await till.world.vendorTransactions(demoBursarID)).first;
    expect(t.isCashDeposit, isTrue);
    expect(t.cash, isTrue);
    expect(t.charge, 0);
    till.sale.dispose();
  });

  test('bursar cash withdrawal: fingerprint only; student down, bursar up', () async {
    final till = Till();
    await till.open(bursar);
    final student = till.world.student('SVT00004')!.balance;
    final account = await till.account();
    till.type('3000');
    till.sale.cashWithdraw();
    expect(till.sale.kind, SaleKind.cashWithdraw);

    // A card is not accepted for taking cash out.
    till.world.cards.tap(till.world.student('SVT00004')!.cardUID);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(till.sale.phase, SalePhase.awaiting);
    expect(till.toasts.last, SaleController.fingerOnly);

    till.world.reader.pressFinger('SVT00004');
    await _until(() => till.sale.phase == SalePhase.confirm);
    await till.sale.confirm();
    expect(till.sale.phase, SalePhase.success);
    expect(till.sale.resultText, contains('Give the student UGX 3,000 cash.'));
    expect(till.world.student('SVT00004')!.balance, student - 3000);
    expect(await till.account(), account + 3000);
    final t = (await till.world.vendorTransactions(demoBursarID)).first;
    expect(t.isCashWithdrawal, isTrue);
    expect(t.ref, Txn.refFingerprint);
    till.sale.dispose();
  });

  test("the bursar's own withdrawal goes to the bursar's saved number", () async {
    final till = Till();
    await till.open(bursar);
    final account = await till.account();
    final r = await till.world.withdraw(
      vendorID: demoBursarID,
      amount: 10000,
      note: '',
      requestId: 'bursar-out-1',
    );
    expect(r.paidContact, demoBursarPhone);
    expect(await till.account(), account - 10000);
    till.sale.dispose();
  });

  test('the till follows the office when an account becomes a bursar', () async {
    final services = buildDemoServices();
    final world = services.data as DemoWorld;
    final app = AppState(services);
    await app.login(Role.vendor, '0772000111');
    expect(app.session!.isBursar, isFalse);
    var told = 0;
    app.addListener(() => told++);

    world.setKind('VND001', Session.bursar);
    await _until(() => app.session!.isBursar);
    expect(told, greaterThan(0), reason: 'the screens are redrawn');
    expect((await services.sessions.load())!.isBursar, isTrue);
    expect(services.customer.view.value.bursar, isTrue);

    world.setKind('VND001', '');
    await _until(() => !app.session!.isBursar);
    expect((await services.sessions.load())!.isBursar, isFalse);
    await app.logout();
  });

  testWidgets('bursar screens: no CHARGE, a cash deposit, My Account', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final services = buildDemoServices();
    final world = services.data as DemoWorld;
    final before = world.student('SVT00001')!.balance;
    await tester.pumpWidget(PreviewShell(services: services));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    // Same sign-in box and the same "Vendor" tab.
    await tester.enterText(find.byType(TextField), '0772000444');
    await tester.tap(find.text('SIGN IN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    expect(find.textContaining('Greenhill Bursar'), findsWidgets);
    expect(find.text('CHARGE →'), findsNothing);
    expect(find.text('Amount to Charge'), findsNothing);
    expect(find.text('Amount'), findsOneWidget);
    expect(find.text('CASH DEPOSIT'), findsOneWidget);
    expect(find.text('CASH WITHDRAW'), findsOneWidget);
    expect(find.text('MY COLLECTIONS'), findsNothing);
    expect(find.text('MY ACCOUNT'), findsOneWidget);
    expect(find.text('WITHDRAW'), findsOneWidget);
    expect(find.text('HISTORY'), findsOneWidget);

    for (final k in ['2', '0', '0', '0']) {
      await tester.tap(find.text(k).first);
      await tester.pump();
    }
    // Enter on a keyboard starts a sale on a vendor's till; never here.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(services.customer.view.value.phase, CustomerPhase.idle);
    expect(find.text('CASH DEPOSIT'), findsOneWidget);

    await tester.tap(find.text('CASH DEPOSIT'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(services.customer.view.value.phase, CustomerPhase.pay);
    expect(services.customer.view.value.kind, SaleKind.cashDeposit);
    expect(services.customer.view.value.bursar, isTrue);

    (services.reader as DemoReader).pressFinger('SVT00001');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Confirm Cash Deposit'), findsOneWidget);
    await tester.tap(find.text('CONFIRM DEPOSIT'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('NEW TRANSACTION'), findsOneWidget);
    expect(services.customer.view.value.phase, CustomerPhase.paid);
    expect(world.student('SVT00001')!.balance, before + 2000);

    await tester.tap(find.text('NEW TRANSACTION'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('MY ACCOUNT'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('My Account'), findsOneWidget);
    expect(find.text('CASH DEPOSITS TODAY'), findsOneWidget);
    expect(find.text('CASH WITHDRAWALS TODAY'), findsOneWidget);
    expect(find.text('AVAILABLE BALANCE'), findsOneWidget);
    expect(find.text('UGX 58,000'), findsOneWidget, reason: '60,000 - 2,000');
    expect(find.text('ALL TIME COLLECTED'), findsNothing);
    expect(find.text('THIS WEEK'), findsNothing);
    expect(find.text('RECENT COLLECTIONS'), findsNothing);
    expect(find.text('RECENT TRANSACTIONS'), findsOneWidget);
    expect(find.text('CASH DEPOSIT'), findsOneWidget, reason: 'in the list');
    expect(find.text('ATTENDANTS'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Let the sample data's pretend delays run out before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("a vendor's till is as it was", (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = buildDemoServices();
    await tester.pumpWidget(PreviewShell(services: services));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), '0772000111');
    await tester.tap(find.text('SIGN IN'));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(find.text('CHARGE →'), findsOneWidget);
    expect(find.text('Amount to Charge'), findsOneWidget);
    expect(find.text('MY COLLECTIONS'), findsOneWidget);
    expect(find.text('MY ACCOUNT'), findsNothing);
    expect(services.customer.view.value.bursar, isFalse);
    // The student list arrives, and is saved three seconds later.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('SELECT SCHOOL is searched, and draws only the rows in view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final services = buildDemoServices();
    final world = services.data as DemoWorld;
    world.schools_.addAll([
      for (var i = 0; i < 10000; i++)
        School(id: 'SCX$i', name: 'Model School $i', district: 'Gulu'),
      const School(id: 'SCK1', name: 'Saint Kizito Primary', district: 'Mukono'),
      const School(id: 'SCK2', name: 'Kizito Memorial School', district: 'Jinja'),
    ]);
    final app = AppState(services);
    await tester.runAsync(() => app.login(Role.agent, '0701000222'));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SchoolsScreen(app: app),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('SELECT SCHOOL'), findsOneWidget);
    expect(find.text('Search by school name or district'), findsOneWidget);
    // Ten thousand schools, a handful of rows drawn.
    expect(find.byType(PosCard).evaluate().length, lessThan(30));

    await tester.enterText(find.byType(TextField), 'kampala par');
    await tester.pump();
    expect(find.text('Kampala Parents School'), findsOneWidget);
    expect(find.text('Greenhill Primary School'), findsNothing);
    expect(find.byType(PosCard), findsOneWidget);

    // Names that start with what was typed come first.
    await tester.enterText(find.byType(TextField), 'Kizito');
    await tester.pump();
    expect(find.byType(PosCard), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Kizito Memorial School')).dy,
      lessThan(tester.getTopLeft(find.text('Saint Kizito Primary')).dy),
    );

    // By district too.
    await tester.enterText(find.byType(TextField), 'mukono');
    await tester.pump();
    expect(find.text('Saint Kizito Primary'), findsOneWidget);
    expect(find.byType(PosCard), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump();
    expect(find.text('No matches'), findsOneWidget);
    expect(find.byType(PosCard), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('Greenhill Primary School'), findsOneWidget);
    expect(find.byType(PosCard).evaluate().length, lessThan(30));

    // The school found still opens as before.
    await tester.enterText(find.byType(TextField), 'greenhill');
    await tester.pump();
    await tester.tap(find.text('Greenhill Primary School'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('‹ SCHOOLS'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
