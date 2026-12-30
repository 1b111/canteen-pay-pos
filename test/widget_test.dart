// Checks the rules that protect money, using the sample-data services and a
// stand-in backend that can be made to drop its answers.
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/format.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/services/services.dart';
import 'package:vault_pos/state/app_state.dart';
import 'package:vault_pos/state/sale_controller.dart';

/// Wraps the demo backend so a test can make answers go missing.
class FlakyApi implements BackendApi {
  FlakyApi(this.inner);
  final DemoWorld inner;

  /// How many purchase answers to lose after the server has done the work.
  int loseAnswers = 0;

  /// How many purchase requests to lose before they reach the server.
  int loseRequests = 0;

  /// False imitates a server that has not been updated yet.
  bool statusSupported = true;
  int purchaseCalls = 0;
  int serverCharges = 0;
  String lastAttendantID = '';

  @override
  Future<PurchaseResult> purchase({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) async {
    purchaseCalls++;
    lastAttendantID = attendantID;
    if (loseRequests > 0) {
      loseRequests--;
      throw const AppError('No connection', uncertain: true);
    }
    final before = inner.student(studentID)!.balance;
    final r = await inner.purchase(
      studentID: studentID,
      vendorID: vendorID,
      amount: amount,
      ref: ref,
      requestId: requestId,
      attendantID: attendantID,
    );
    if (inner.student(studentID)!.balance != before) serverCharges++;
    if (loseAnswers > 0) {
      loseAnswers--;
      throw const AppError('Timed out', uncertain: true);
    }
    return r;
  }

  @override
  Future<RequestStatus> requestStatus(String scope, String requestId) async {
    if (!statusSupported) return const RequestStatus(RequestState.cannotTell);
    return inner.requestStatus(scope, requestId);
  }

  @override
  Future<ChargePreview> charge(String t, double a) => inner.charge(t, a);
  @override
  Future<Student?> cardLookup(String key) => inner.cardLookup(key);
  @override
  Future<WithdrawResult> withdraw({
    required String vendorID,
    required double amount,
    required String note,
    required String requestId,
    String attendantID = '',
  }) => inner.withdraw(
    vendorID: vendorID,
    amount: amount,
    note: note,
    requestId: requestId,
    attendantID: attendantID,
  );

  int cashCalls = 0;

  @override
  Future<PurchaseResult> cashDeposit({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) {
    cashCalls++;
    return inner.cashDeposit(
      studentID: studentID,
      vendorID: vendorID,
      amount: amount,
      ref: ref,
      requestId: requestId,
      attendantID: attendantID,
    );
  }

  @override
  Future<PurchaseResult> cashWithdraw({
    required String studentID,
    required String vendorID,
    required double amount,
    required String requestId,
    String attendantID = '',
  }) async {
    cashCalls++;
    final r = await inner.cashWithdraw(
      studentID: studentID,
      vendorID: vendorID,
      amount: amount,
      requestId: requestId,
      attendantID: attendantID,
    );
    if (loseAnswers > 0) {
      loseAnswers--;
      throw const AppError('Timed out', uncertain: true);
    }
    return r;
  }
}

class Rig {
  Rig() {
    world = DemoWorld();
    api = FlakyApi(world);
    services = Services(
      demo: true,
      data: world,
      api: api,
      reader: world.reader,
      cards: world.cards,
      customer: DemoCustomerDisplay(),
      updater: world.updater,
      sessions: MemorySessionStore(),
      cache: MemoryStudentCache(),
    );
    store = StudentStore(services);
  }

  late final DemoWorld world;
  late final FlakyApi api;
  late final Services services;
  late final StudentStore store;
  late final SaleController sale;
  final toasts = <String>[];

  static const session = Session.vendor(
    contact: demoVendorPhone,
    vendorID: 'VND001',
    vendorName: "Sarah's Canteen",
    schoolID: 'SCH001',
    schoolName: 'Greenhill Primary School',
  );

  Future<void> start({Session as = session}) async {
    await world.reader.start();
    await store.open(as.schoolID);
    await _until(() => store.lastSync != null);
    // Wait for the other schools' fingers too.
    await _until(
      () => store.isOtherSchool('SVT00101') || as.schoolID == 'SCH002',
    );
    sale = SaleController(services, store, as);
    sale.toasts.listen(toasts.add);
  }

  static const attendantAtGreenhill = Session.vendor(
    contact: demoAttendantPhone,
    vendorID: 'VND001',
    vendorName: "Sarah's Canteen",
    schoolID: 'SCH001',
    schoolName: 'Greenhill Primary School',
    attendantID: demoAttendantID,
    attendantName: demoAttendantName,
  );

  void type(String keys) {
    for (final k in keys.split('')) {
      sale.pressAmountKey(k);
    }
  }
}

Future<void> _until(bool Function() done, {int seconds = 30}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  test(
    'a normal sale: finger, confirm, one charge, the old result wording',
    () async {
      final rig = Rig();
      await rig.start();
      final before = rig.world.student('SVT00001')!.balance;

      rig.type('2000');
      rig.sale.charge();
      expect(rig.sale.phase, SalePhase.awaiting);
      expect(rig.sale.status, 'Place finger on the reader...');
      expect(rig.services.customer.view.value.phase, CustomerPhase.pay);

      rig.world.reader.pressFinger('SVT00001');
      await _until(() => rig.sale.phase == SalePhase.confirm);
      expect(rig.sale.student!.id, 'SVT00001');
      expect(rig.sale.status, 'Fingerprint captured. Verifying...');

      await rig.sale.confirm();
      expect(rig.sale.phase, SalePhase.success);
      expect(rig.api.serverCharges, 1);
      expect(
        rig.sale.result!.newBalance,
        before - 2000 - DemoWorld.purchaseFee,
      );
      expect(rig.sale.resultText, 'Payment of UGX 2,000 successful!');
      expect(rig.store.byId('SVT00001')!.balance, rig.sale.result!.newBalance);
      final shown = rig.services.customer.view.value;
      expect(shown.phase, CustomerPhase.paid);
      expect(shown.balance, rig.sale.result!.newBalance);
      rig.sale.dispose();
    },
  );

  test('the keypad works as before: digits, one dot, backspace', () async {
    final rig = Rig();
    await rig.start();
    rig.sale.charge();
    await Future<void>.delayed(Duration.zero);
    expect(rig.toasts.last, 'Please enter an amount');

    rig.type('12.5.');
    expect(rig.sale.amountText, '12.5');
    rig.sale.pressAmountKey('back');
    rig.sale.pressAmountKey('back');
    expect(rig.sale.amountText, '12');
    rig.sale.pressAmountKey('back');
    rig.sale.pressAmountKey('back');
    rig.type('0');
    rig.sale.charge();
    await Future<void>.delayed(Duration.zero);
    expect(rig.toasts.last, 'Amount must be greater than zero');
    expect(rig.sale.phase, SalePhase.entry);
    rig.sale.dispose();
  });

  test('tapping Confirm twice charges once', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1500');
    rig.sale.charge();
    rig.world.reader.pressFinger('SVT00002');
    await _until(() => rig.sale.phase == SalePhase.confirm);

    final a = rig.sale.confirm();
    final b = rig.sale.confirm();
    await Future.wait([a, b]);
    expect(rig.api.purchaseCalls, 1);
    expect(rig.api.serverCharges, 1);
    rig.sale.dispose();
  });

  test('a second finger while one sale is being charged is ignored', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.pressFinger('SVT00004');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    final charging = rig.sale.confirm();
    rig.world.reader.pressFinger('SVT00001');
    await charging;
    expect(rig.sale.student!.id, 'SVT00004');
    expect(rig.api.serverCharges, 1);
    rig.sale.dispose();
  });

  test(
    'answer lost after the server charged: found by its id, not re-charged',
    () async {
      final rig = Rig();
      await rig.start();
      rig.api.loseAnswers = 1;
      final before = rig.world.student('SVT00004')!.balance;

      rig.type('3000');
      rig.sale.charge();
      rig.world.reader.pressFinger('SVT00004');
      await _until(() => rig.sale.phase == SalePhase.confirm);
      await rig.sale.confirm();

      expect(rig.sale.phase, SalePhase.success);
      expect(rig.api.serverCharges, 1);
      expect(
        rig.world.student('SVT00004')!.balance,
        before - 3000 - DemoWorld.purchaseFee,
      );
      rig.sale.dispose();
    },
  );

  test(
    'request lost before the server: sent again with the same id, one charge',
    () async {
      final rig = Rig();
      await rig.start();
      rig.api.loseRequests = 1;

      rig.type('2500');
      rig.sale.charge();
      rig.world.reader.pressFinger('SVT00010');
      await _until(() => rig.sale.phase == SalePhase.confirm);
      await rig.sale.confirm();

      expect(rig.sale.phase, SalePhase.success);
      expect(rig.api.purchaseCalls, 2);
      expect(rig.api.serverCharges, 1);
      rig.sale.dispose();
    },
  );

  test(
    'old server and a lost answer: says "not confirmed", never re-sends',
    () async {
      final rig = Rig();
      await rig.start();
      rig.api.loseAnswers = 1;
      rig.api.statusSupported = false;

      rig.type('2000');
      rig.sale.charge();
      rig.world.reader.pressFinger('SVT00001');
      await _until(() => rig.sale.phase == SalePhase.confirm);
      await rig.sale.confirm();

      expect(rig.sale.phase, SalePhase.unsure);
      expect(rig.api.purchaseCalls, 1);
      rig.sale.dispose();
    },
  );

  test('not enough balance: refused, nothing taken', () async {
    final rig = Rig();
    await rig.start();
    final before = rig.world.student('SVT00003')!.balance;
    rig.type('5000');
    rig.sale.charge();
    rig.world.reader.pressFinger('SVT00003');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();

    expect(rig.sale.phase, SalePhase.failed);
    expect(rig.sale.resultText, 'Insufficient balance');
    expect(rig.world.student('SVT00003')!.balance, before);
    expect(rig.services.customer.view.value.phase, CustomerPhase.failed);
    rig.sale.dispose();
  });

  test('unknown finger: "Fingerprint not recognised", as before', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.pressUnknownFinger();
    await _until(() => rig.sale.phase == SalePhase.failed);
    expect(rig.sale.resultText, 'Fingerprint not recognised');
    rig.sale.newSale();
    expect(rig.sale.phase, SalePhase.entry);
    expect(rig.sale.amountText, '');
    rig.sale.dispose();
  });

  test('a smudged scan keeps waiting instead of failing the sale', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.pressBadly();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(rig.sale.phase, SalePhase.awaiting);
    expect(rig.sale.status, contains('Could not read'));
    rig.sale.dispose();
  });

  test(
    'card tap finds the student; printed number works; other school warns',
    () async {
      final rig = Rig();
      await rig.start();

      rig.type('1000');
      rig.sale.charge();
      rig.world.cards.tap(rig.world.student('SVT00001')!.cardUID);
      await _until(() => rig.sale.phase == SalePhase.confirm);
      expect(rig.sale.student!.id, 'SVT00001');
      expect(rig.sale.ref, Txn.refCard);
      expect(rig.sale.warning, isNull);
      rig.sale.newSale();

      rig.type('1000');
      rig.sale.charge();
      rig.sale.pressCardKey('7');
      rig.sale.pressCardKey('submit');
      expect(rig.sale.phase, SalePhase.confirm);
      expect(rig.sale.student!.nickID, '0007');
      rig.sale.newSale();

      rig.type('1000');
      rig.sale.charge();
      rig.sale.pressCardKey('9');
      rig.sale.pressCardKey('9');
      rig.sale.pressCardKey('submit');
      await Future<void>.delayed(Duration.zero);
      expect(rig.toasts.last, 'No student found for card number 99');
      expect(rig.sale.phase, SalePhase.awaiting);

      rig.world.cards.tap('04FFEE0101'); // a visitor from another school
      await _until(() => rig.sale.phase == SalePhase.confirm);
      expect(rig.sale.student!.schoolID, 'SCH002');
      expect(rig.sale.warning, contains('Kampala Parents School'));
      rig.sale.dispose();
    },
  );

  test('the amount cannot be changed once Charge is pressed', () async {
    final rig = Rig();
    await rig.start();
    rig.type('2000');
    rig.sale.charge();
    rig.sale.pressAmountKey('9');
    expect(rig.sale.amount, 2000);
    expect(rig.sale.amountText, '2000');
    rig.sale.dispose();
  });

  test('card values and versions are read correctly', () {
    expect(CardRead.parse('schoolcard.comSVT00001').studentID, 'SVT00001');
    expect(
      CardRead.parse('schoolcard-comSVT00001').key,
      'schoolcard-comSVT00001',
    );
    expect(CardRead.parse('04:a1:b2:c3').key, '04A1B2C3');
    expect(compareVersions('1.9.0', '1.10.0'), lessThan(0));
    expect(compareVersions('2.0', '2.0.0'), 0);
    expect(normalizeUg('0772000111'), '+256772000111');
    expect(normalizeUg('772000111'), '+256772000111');
  });

  // ── Attendants ──

  test('an attendant with two vendors picks one at sign-in', () async {
    final app = AppState(buildDemoServices());
    await app.boot();
    final options = await app.login(Role.vendor, '0772000333');
    expect(options, isNotNull);
    expect(options!.map((s) => s.vendorID), ['VND001', 'VND007']);
    expect(options.every((s) => s.attendantID == demoAttendantID), isTrue);
    expect(app.session, isNull, reason: 'not signed in until one is picked');

    await app.signInAs(options[1]);
    expect(app.session!.vendorID, 'VND007');
    expect(app.session!.schoolID, 'SCH002');
    expect(app.session!.isAttendant, isTrue);
    // The choice survives a restart.
    final saved = await app.services.sessions.load();
    expect(saved!.attendantID, demoAttendantID);
    await app.logout();
  });

  test('the vendor signs straight in, with no choice to make', () async {
    final app = AppState(buildDemoServices());
    await app.boot();
    expect(await app.login(Role.vendor, '0772000111'), isNull);
    expect(app.session!.isAttendant, isFalse);
    await app.logout();
  });

  test("an attendant's sale is theirs; the vendor sees everyone's, "
      'the attendant only their own', () async {
    final rig = Rig();
    await rig.start(as: Rig.attendantAtGreenhill);
    rig.type('1500');
    rig.sale.charge();
    rig.world.reader.pressFinger('SVT00002');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();
    expect(rig.sale.phase, SalePhase.success);
    expect(rig.api.lastAttendantID, demoAttendantID);

    final all = await rig.world.vendorTransactions('VND001');
    expect(all.first.attendantID, demoAttendantID);
    expect(all.first.attendantName, demoAttendantName);

    final hers = all.where(Rig.attendantAtGreenhill.sees).toList();
    final vendors = all.where(Rig.session.sees).toList();
    expect(hers.every((t) => t.attendantID == demoAttendantID), isTrue);
    expect(vendors.length, all.length);
    expect(hers.length, lessThan(all.length));
    rig.sale.dispose();
  });

  test("an attendant's withdrawal still goes to the vendor's number", () async {
    final world = DemoWorld();
    final r = await world.withdraw(
      vendorID: 'VND001',
      amount: 1000,
      note: '',
      requestId: 'w1',
      attendantID: demoAttendantID,
    );
    expect(r.paidContact, demoVendorPhone);
    final t = (await world.vendorTransactions('VND001')).first;
    expect(t.isWithdrawal, isTrue);
    expect(t.attendantID, demoAttendantID);
  });

  // ── Students of other schools ──

  test('a finger from another school, sold as a visitor', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.pressFinger('SVT00101'); // enrolled at Kampala Parents
    await _until(() => rig.sale.phase == SalePhase.confirm);
    expect(rig.sale.student!.id, 'SVT00101');
    expect(rig.sale.warning, contains('Kampala Parents School'));

    await rig.sale.confirm(); // "Visitor"
    expect(rig.sale.phase, SalePhase.success);
    final t = (await rig.world.vendorTransactions('VND001')).first;
    expect(t.studentID, 'SVT00101');
    expect(t.visitor, isTrue);
    expect(rig.world.student('SVT00101')!.activeSchoolID, 'SCH002');
    expect(rig.world.transfers, isEmpty);
    rig.sale.dispose();
  });

  test(
    'a finger from another school, moved to this school, then sold',
    () async {
      final rig = Rig();
      await rig.start();
      rig.type('1000');
      rig.sale.charge();
      rig.world.reader.pressFinger('SVT00101');
      await _until(() => rig.sale.phase == SalePhase.confirm);

      expect(await rig.sale.transferHere(), isTrue);
      expect(rig.sale.warning, isNull);
      expect(rig.sale.phase, SalePhase.confirm);
      final moved = rig.world.student('SVT00101')!;
      expect(moved.activeSchoolID, 'SCH001');
      expect(
        moved.nickID,
        isNot('0001'),
        reason: 'a new number at the new school',
      );
      expect(rig.world.transfers.single, ('SVT00101', 'SCH002', 'SCH001'));

      await rig.sale.confirm();
      expect(rig.sale.phase, SalePhase.success);
      final t = (await rig.world.vendorTransactions('VND001')).first;
      expect(t.visitor, isFalse);
      // The till now counts them as one of its own.
      await _until(() => rig.store.byId('SVT00101') != null);
      rig.sale.dispose();
    },
  );

  test("a weak match to another school's student is not accepted", () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.matchWithScore(
      'SVT00101',
      SaleController.otherSchoolMinScore - 1,
    );
    await _until(() => rig.sale.phase == SalePhase.failed);
    expect(rig.sale.resultText, 'Fingerprint not recognised');
    expect(rig.api.purchaseCalls, 0);
    rig.sale.dispose();
  });

  // ── Cash for students ──

  Future<double> vendorBalance(Rig rig) async =>
      (await rig.world.watchVendor('VND001').first).balance;

  test("cash deposit: the student's account up, the vendor's down", () async {
    final rig = Rig();
    await rig.start();
    final student = rig.world.student('SVT00002')!.balance;
    final vendor = await vendorBalance(rig);
    rig.type('5000');
    rig.sale.cashDeposit();
    expect(rig.sale.kind, SaleKind.cashDeposit);
    expect(rig.services.customer.view.value.kind, SaleKind.cashDeposit);
    rig.world.cards.tap(
      rig.world.student('SVT00002')!.cardUID,
    ); // a card is fine
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();
    expect(rig.sale.phase, SalePhase.success);
    expect(
      rig.sale.resultText,
      startsWith('Cash deposit of UGX 5,000 successful!'),
    );
    expect(rig.world.student('SVT00002')!.balance, student + 5000);
    expect(await vendorBalance(rig), vendor - 5000);
    expect(rig.api.purchaseCalls, 0, reason: 'not a sale');
    final t = (await rig.world.vendorTransactions('VND001')).first;
    expect(t.isCashDeposit, isTrue);
    expect(t.cash, isTrue);
    expect(t.charge, 0);
    rig.sale.dispose();
  });

  test("cash deposit larger than the vendor's balance is refused", () async {
    final rig = Rig();
    await rig.start();
    final student = rig.world.student('SVT00001')!.balance;
    rig.type('500000');
    rig.sale.cashDeposit();
    rig.world.reader.pressFinger('SVT00001');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();
    expect(rig.sale.phase, SalePhase.failed);
    expect(rig.sale.resultText, 'Your balance is too low for this deposit');
    expect(rig.world.student('SVT00001')!.balance, student);
    rig.sale.dispose();
  });

  test('cash withdrawal: fingerprint only; account down, vendor up', () async {
    final rig = Rig();
    await rig.start();
    final student = rig.world.student('SVT00004')!.balance;
    final vendor = await vendorBalance(rig);
    rig.type('3000');
    rig.sale.cashWithdraw();
    expect(rig.sale.kind, SaleKind.cashWithdraw);

    // A card, or a typed card number, is not accepted.
    rig.world.cards.tap(rig.world.student('SVT00004')!.cardUID);
    rig.sale.pressCardKey('4');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(rig.sale.phase, SalePhase.awaiting);
    expect(rig.toasts.last, SaleController.fingerOnly);

    rig.world.reader.pressFinger('SVT00004');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();
    expect(rig.sale.phase, SalePhase.success);
    expect(rig.sale.resultText, contains('Give the student UGX 3,000 cash.'));
    expect(rig.world.student('SVT00004')!.balance, student - 3000);
    expect(await vendorBalance(rig), vendor + 3000);
    final t = (await rig.world.vendorTransactions('VND001')).first;
    expect(t.isCashWithdrawal, isTrue);
    expect(t.ref, Txn.refFingerprint);
    rig.sale.dispose();
  });

  test('cash withdrawal cannot start without the fingerprint reader', () async {
    final rig = Rig();
    await rig.start();
    rig.world.reader.togglePlug(); // unplugged
    rig.type('1000');
    rig.sale.cashWithdraw();
    await Future<void>.delayed(Duration.zero);
    expect(rig.sale.phase, SalePhase.entry);
    expect(rig.toasts.last, contains("fingerprint"));
    rig.sale.dispose();
  });

  test('cash withdrawal above the balance is refused, nothing moves', () async {
    final rig = Rig();
    await rig.start();
    final vendor = await vendorBalance(rig);
    rig.type('900000');
    rig.sale.cashWithdraw();
    rig.world.reader.pressFinger('SVT00003');
    await _until(() => rig.sale.phase == SalePhase.confirm);
    await rig.sale.confirm();
    expect(rig.sale.phase, SalePhase.failed);
    expect(rig.sale.resultText, 'Insufficient balance');
    expect(await vendorBalance(rig), vendor);
    rig.sale.dispose();
  });

  test(
    'cash withdrawal, answer lost: found by its id, cash taken once',
    () async {
      final rig = Rig();
      await rig.start();
      final student = rig.world.student('SVT00006')!.balance;
      rig.api.loseAnswers = 1;
      rig.type('1000');
      rig.sale.cashWithdraw();
      rig.world.reader.pressFinger('SVT00006');
      await _until(() => rig.sale.phase == SalePhase.confirm);
      await rig.sale.confirm();
      expect(rig.sale.phase, SalePhase.success);
      expect(rig.api.cashCalls, 1, reason: 'found by asking, not sent again');
      expect(rig.world.student('SVT00006')!.balance, student - 1000);
      rig.sale.dispose();
    },
  );

  // ── The vendor's attendants ──

  test('the vendor adds, links and removes attendants', () async {
    final world = DemoWorld();
    Future<List<String>> names(String vid) async =>
        (await world.watchAttendants(vid).first)
            .map((a) => a.fullName)
            .toList();

    expect(await names('VND001'), [demoAttendantName]);
    final added = await world.addAttendant(
      vendorID: 'VND001',
      firstName: 'Peter',
      lastName: 'Okot',
      phone: '0772555666',
    );
    expect(added.created, isTrue);
    expect(added.attendant.contact, '+256772555666');
    expect(
      await names('VND001'),
      containsAll(['Peter Okot', demoAttendantName]),
    );

    // The same person taken on by a vendor at another school: linked, not new.
    final linked = await world.addAttendant(
      vendorID: 'VND007',
      firstName: 'Peter',
      lastName: 'Okot',
      phone: '+256 772 555 666',
    );
    expect(linked.created, isFalse);
    expect(linked.attendant.id, added.attendant.id);
    expect(world.worksFor(added.attendant.id), {'VND001', 'VND007'});

    // Removing from one vendor leaves the other.
    await world.removeAttendant(
      vendorID: 'VND001',
      attendantID: added.attendant.id,
    );
    expect(await names('VND001'), isNot(contains('Peter Okot')));
    expect(world.worksFor(added.attendant.id), {'VND007'});
  });

  test(
    "an attendant can't be the vendor's own number or a bad number",
    () async {
      final world = DemoWorld();
      expect(
        () => world.addAttendant(
          vendorID: 'VND001',
          firstName: 'A',
          lastName: 'B',
          phone: demoVendorPhone,
        ),
        throwsA(isA<AppError>()),
      );
      expect(
        () => world.addAttendant(
          vendorID: 'VND001',
          firstName: 'A',
          lastName: 'B',
          phone: '12345',
        ),
        throwsA(isA<AppError>()),
      );
    },
  );

  // ── Transaction numbers ──

  test('transaction numbers: CPP / CPD / CPW, 15 characters', () async {
    final world = DemoWorld();
    final sale = await world.purchase(
      studentID: 'SVT00001',
      vendorID: 'VND001',
      amount: 500,
      ref: Txn.refFingerprint,
      requestId: 'n1',
    );
    final dep = await world.cashDeposit(
      studentID: 'SVT00001',
      vendorID: 'VND001',
      amount: 500,
      ref: Txn.refCard,
      requestId: 'n2',
    );
    final wd = await world.cashWithdraw(
      studentID: 'SVT00001',
      vendorID: 'VND001',
      amount: 500,
      requestId: 'n3',
    );
    final payout = await world.withdraw(
      vendorID: 'VND001',
      amount: 500,
      note: '',
      requestId: 'n4',
    );
    // School SCH001 -> 001, card number 0001.
    expect(sale.transactionId, matches(RegExp(r'^CPP0010001\d{5}$')));
    expect(dep.transactionId, matches(RegExp(r'^CPD0010001\d{5}$')));
    expect(wd.transactionId, matches(RegExp(r'^CPW0010001\d{5}$')));
    // A vendor payout: 000, then vendor 0001.
    expect(payout.transactionId, matches(RegExp(r'^CPW0000001\d{5}$')));
    final all = {
      sale.transactionId,
      dep.transactionId,
      wd.transactionId,
      payout.transactionId,
    };
    expect(all.length, 4, reason: 'never the same number twice');
    // The student's own count goes up across kinds.
    expect(
      int.parse(dep.transactionId.substring(10)),
      int.parse(sale.transactionId.substring(10)) + 1,
    );
  });

  test('a weak match is still fine for this school\'s own students', () async {
    final rig = Rig();
    await rig.start();
    rig.type('1000');
    rig.sale.charge();
    rig.world.reader.matchWithScore('SVT00001', 72);
    await _until(() => rig.sale.phase == SalePhase.confirm);
    expect(rig.sale.student!.id, 'SVT00001');
    expect(rig.sale.warning, isNull);
    rig.sale.dispose();
  });
}
