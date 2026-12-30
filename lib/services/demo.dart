// Sample data and a pretend reader, so the app can be opened on a PC.
// Nothing here talks to Firebase, the backend or any real account.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import '../core/models.dart';
import 'services.dart';

Services buildDemoServices() {
  final world = DemoWorld();
  return Services(
    demo: true,
    data: world,
    api: world,
    reader: world.reader,
    cards: world.cards,
    customer: DemoCustomerDisplay(),
    updater: world.updater,
    sessions: MemorySessionStore(),
    cache: MemoryStudentCache(),
    location: DemoLocation(),
  );
}

/// A pretend fix on Kampala Road, after a short wait like a real one.
class DemoLocation implements LocationService {
  DemoLocation({this.fail = ''});

  /// When set, every request fails with this message (for tests).
  String fail;
  int calls = 0;

  @override
  Future<GeoFix> current() async {
    calls++;
    await _pause(600);
    if (fail.isNotEmpty) throw AppError(fail);
    return const GeoFix(lat: 0.313611, lng: 32.581111, accuracy: 9);
  }
}

const demoVendorPhone = '+256772000111';

/// The bursar of Greenhill: an account that only takes and gives cash.
const demoBursarPhone = '+256772000444';
const demoBursarID = 'VND020';
const demoAgentPhone = '+256701000222';

/// An attendant who works two tills: Sarah's Canteen at Greenhill, and the
/// tuck shop at Kampala Parents School.
const demoAttendantPhone = '+256772000333';
const demoAttendantID = 'ATT001';
const demoAttendantName = 'Grace Namutebi';

Future<void> _pause([int ms = 350]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// A stream that sends the current value, then a fresh one on every change,
/// and stops the moment nobody is listening.
Stream<T> _live<T>(
  T Function() read,
  Stream<void> changes, {
  int firstAfterMs = 0,
}) {
  late final StreamController<T> out;
  StreamSubscription<void>? sub;
  out = StreamController<T>(
    onListen: () async {
      if (firstAfterMs > 0) await _pause(firstAfterMs);
      if (out.isClosed) return;
      out.add(read());
      sub = changes.listen((_) {
        if (!out.isClosed) out.add(read());
      });
    },
    onCancel: () {
      sub?.cancel();
      out.close();
    },
  );
  return out.stream;
}

class DemoWorld implements DataService, BackendApi {
  DemoWorld() {
    reader = DemoReader(this);
    _seed();
  }

  late final DemoReader reader;
  final cards = DemoCardReader();
  final updater = DemoUpdater();

  // As on the live system: students pay no charge on purchases, and the
  // only charge set up in the office is on deposits.
  static const purchaseFee = 0.0;
  static const withdrawFee = 0.0;

  // Greenhill already has its place on the map; Kampala Parents School does
  // not, so a field agent is asked for it first.
  final schools_ = <School>[
    const School(
      id: 'SCH001',
      name: 'Greenhill Primary School',
      type: 'Primary',
      location: 'Kampala',
      studentCount: 12,
      region: 'Central',
      subRegion: 'Kampala',
      district: 'Kampala',
      gps: GeoFix(lat: 0.347596, lng: 32.582520, accuracy: 15, setBy: 'portal'),
    ),
    const School(
      id: 'SCH002',
      name: 'Kampala Parents School',
      type: 'Nursery & Primary',
      location: 'Kisaasi',
      studentCount: 3,
    ),
  ];

  /// What the last saveSchoolPlace wrote, for tests.
  Map<String, Object?>? lastPlaceSaved;

  final Map<String, Student> _students = {};
  final List<Txn> _txns = [];

  /// Which vendor each sample transaction belongs to.
  final Map<String, String> _txnVendor = {};
  final Map<String, Map<String, dynamic>> _requests = {};
  final Map<String, VendorAccount> _vendors = {
    'VND001': const VendorAccount(
      balance: 184500,
      contact: demoVendorPhone,
      name: "Sarah's Canteen",
    ),
    'VND007': const VendorAccount(
      balance: 52000,
      contact: '+256772000777',
      name: 'KPS Tuck Shop',
    ),
    demoBursarID: const VendorAccount(
      balance: 60000,
      contact: demoBursarPhone,
      name: 'Greenhill Bursar',
      kind: Session.bursar,
    ),
  };
  static const _vendorSchool = {
    'VND001': ('SCH001', 'Greenhill Primary School'),
    'VND007': ('SCH002', 'Kampala Parents School'),
    demoBursarID: ('SCH001', 'Greenhill Primary School'),
  };

  final _studentsChanged = StreamController<void>.broadcast();
  final _vendorChanged = StreamController<void>.broadcast();

  /// Each student's (or vendor's) own transaction count, for CP numbers.
  final Map<String, int> _counts = {};

  /// A CP number as the server makes them: CPP/CPD/CPW, the student's school
  /// and card number and their own count, or 000, the vendor number and the
  /// vendor's own count when there is no student.
  String _cpId(String prefix, {Student? student, String vendorID = ''}) {
    String part(String v, int width) {
      final d = v.replaceAll(RegExp(r'\D'), '');
      return (d.length > width ? d.substring(d.length - width) : d).padLeft(
        width,
        '0',
      );
    }

    final key = student?.id ?? 'vendor:$vendorID';
    final n = (_counts[key] ?? 0) + 1;
    _counts[key] = n;
    final head = student != null
        ? '$prefix${part(student.activeSchoolID, 3)}${part(student.nickID, 4)}'
        : '${prefix}000${part(vendorID, 4)}';
    return '$head${n.toString().padLeft(5, '0')}';
  }

  /// Fires whenever a student record changes (for the preview's buttons).
  Stream<void> get changes => _studentsChanged.stream;

  List<Student> studentsOf(String schoolID) =>
      _students.values.where((s) => s.schoolID == schoolID).toList()
        ..sort((a, b) => a.fullName.compareTo(b.fullName));

  Student? student(String id) => _students[id];

  void _seed() {
    const names = [
      ['Amina Nakato', 'P.5', 46500.0, true, true],
      ['Brian Okello', 'P.6', 12000.0, true, true],
      ['Catherine Namuli', 'P.4', 800.0, true, false],
      ['David Ssemwanga', 'P.7', 73250.0, true, true],
      ['Esther Auma', 'P.3', 25000.0, true, false],
      ['Frank Mugisha', 'P.5', 5400.0, true, true],
      ['Grace Nabirye', 'P.2', 18900.0, false, false],
      ['Henry Kato', 'P.6', 31000.0, true, false],
      ['Irene Achieng', 'P.1', 9500.0, false, true],
      ['Joseph Tumusiime', 'P.7', 60200.0, true, true],
      ['Kevin Wasswa', 'P.4', 0.0, false, false],
      ['Lydia Nansubuga', 'P.3', 14750.0, true, false],
    ];
    for (var i = 0; i < names.length; i++) {
      final n = names[i];
      final id = 'SVT${(i + 1).toString().padLeft(5, '0')}';
      _students[id] = Student(
        id: id,
        fullName: n[0] as String,
        className: n[1] as String,
        schoolID: 'SCH001',
        schoolName: 'Greenhill Primary School',
        currentSchoolID: 'SCH001',
        currentSchoolName: 'Greenhill Primary School',
        nickID: (i + 1).toString().padLeft(4, '0'),
        balance: n[2] as double,
        template: (n[3] as bool) ? 'DEMO-$id' : '',
        cardUID: (n[4] as bool)
            ? '04A1B2C3${(10 + i).toRadixString(16).toUpperCase().padLeft(2, '0')}'
            : '',
      );
    }
    // A visitor from another school, to show the warning.
    const visitors = [
      ['Moses Byaruhanga', 'P.6', 22000.0],
      ['Norah Kyomuhendo', 'P.5', 7300.0],
      ['Oscar Lubega', 'P.2', 15000.0],
    ];
    for (var i = 0; i < visitors.length; i++) {
      final n = visitors[i];
      final id = 'SVT${(i + 101).toString().padLeft(5, '0')}';
      _students[id] = Student(
        id: id,
        fullName: n[0] as String,
        className: n[1] as String,
        schoolID: 'SCH002',
        schoolName: 'Kampala Parents School',
        currentSchoolID: 'SCH002',
        currentSchoolName: 'Kampala Parents School',
        nickID: (i + 1).toString().padLeft(4, '0'),
        balance: n[2] as double,
        template: i == 0 ? 'DEMO-$id' : '',
        cardUID: i == 0 ? '04FFEE0101' : '',
      );
    }

    // Some history so the lists are not empty.
    final rnd = Random(7);
    final now = DateTime.now();
    final ids = studentsOf('SCH001').map((s) => s.id).toList();
    for (var i = 0; i < 26; i++) {
      final s = _students[ids[rnd.nextInt(ids.length)]]!;
      final when = now.subtract(
        Duration(minutes: 25 + i * 190 + rnd.nextInt(90)),
      );
      final amount = (1 + rnd.nextInt(12)) * 500.0;
      // Every third sale was made by the attendant.
      final byAttendant = i % 3 == 1;
      _addTxn(
        'VND001',
        Txn(
          id: _cpId('CPP', student: s),
          timestamp: when.millisecondsSinceEpoch,
          studentID: s.id,
          studentName: s.fullName,
          type: Txn.purchase,
          amount: amount,
          charge: purchaseFee,
          status: i == 9 ? Txn.failed : Txn.completed,
          ref: i.isEven ? Txn.refFingerprint : Txn.refCard,
          attendantID: byAttendant ? demoAttendantID : '',
          attendantName: byAttendant ? demoAttendantName : '',
        ),
      );
    }
    _addTxn(
      'VND001',
      Txn(
        id: _cpId('CPW', vendorID: 'VND001'),
        timestamp: now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
        studentName: 'Vendor Withdrawal',
        type: Txn.withdrawal,
        amount: 120000,
        charge: withdrawFee,
        status: Txn.completed,
        ref: 'Cash withdrawal',
        paidContact: demoVendorPhone,
      ),
    );
    final visitor = _students['SVT00101']!;
    _addTxn(
      'VND007',
      Txn(
        id: _cpId('CPP', student: visitor),
        timestamp: now
            .subtract(const Duration(hours: 3))
            .millisecondsSinceEpoch,
        studentID: visitor.id,
        studentName: visitor.fullName,
        type: Txn.purchase,
        amount: 1500,
        status: Txn.completed,
        ref: Txn.refFingerprint,
        attendantID: demoAttendantID,
        attendantName: demoAttendantName,
      ),
    );
    _txns.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  void _addTxn(String vendorID, Txn t, {bool newest = false}) {
    _txnVendor[t.id] = vendorID;
    if (newest) {
      _txns.insert(0, t);
    } else {
      _txns.add(t);
    }
  }

  VendorAccount _account(String vendorID) =>
      _vendors[vendorID] ?? const VendorAccount();

  void _setBalance(String vendorID, double balance) {
    final v = _account(vendorID);
    _vendors[vendorID] = VendorAccount(
      balance: balance,
      contact: v.contact,
      name: v.name,
      kind: v.kind,
    );
  }

  /// The office turns an account into a bursar's, or back ('' = vendor).
  /// For tests and the preview.
  void setKind(String vendorID, String kind) {
    final v = _account(vendorID);
    _vendors[vendorID] = VendorAccount(
      balance: v.balance,
      contact: v.contact,
      name: v.name,
      kind: kind,
    );
    _vendorChanged.add(null);
  }

  static String _attendantName(String attendantID) =>
      attendantID == demoAttendantID ? demoAttendantName : '';

  // ── DataService ──

  @override
  Future<List<Session>> loginVendor(String phone) async {
    await _pause();
    if (phone == demoAttendantPhone) {
      return [
        for (final vid in const ['VND001', 'VND007'])
          Session.vendor(
            contact: demoAttendantPhone,
            vendorID: vid,
            vendorName: _account(vid).name,
            schoolID: _vendorSchool[vid]!.$1,
            schoolName: _vendorSchool[vid]!.$2,
            attendantID: demoAttendantID,
            attendantName: demoAttendantName,
          ),
      ];
    }
    if (phone == demoBursarPhone) {
      return [
        Session.vendor(
          contact: demoBursarPhone,
          vendorID: demoBursarID,
          vendorName: _account(demoBursarID).name,
          schoolID: _vendorSchool[demoBursarID]!.$1,
          schoolName: _vendorSchool[demoBursarID]!.$2,
          kind: _account(demoBursarID).kind ?? '',
        ),
      ];
    }
    // Any other number signs in as the vendor, so the preview is easy to try.
    return const [
      Session.vendor(
        contact: demoVendorPhone,
        vendorID: 'VND001',
        vendorName: "Sarah's Canteen",
        schoolID: 'SCH001',
        schoolName: 'Greenhill Primary School',
      ),
    ];
  }

  @override
  Future<Session> loginAgent(
    String phone, {
    TillPass pass = TillPass.none,
  }) async {
    await _pause();
    return const Session.agent(
      contact: demoAgentPhone,
      agentID: 'FA001',
      agentName: 'Peter Ochieng',
    );
  }

  @override
  Future<List<School>> schools() async {
    await _pause(250);
    return List.of(schools_);
  }

  @override
  Future<void> saveSchoolPlace({
    required String schoolID,
    required String region,
    required String subRegion,
    required String district,
    GeoFix? gps,
    required String by,
  }) async {
    await _pause(300);
    final i = schools_.indexWhere((s) => s.id == schoolID);
    if (i < 0) throw const AppError('School not found');
    final fix = gps == null
        ? null
        : GeoFix(
            lat: gps.lat,
            lng: gps.lng,
            accuracy: gps.accuracy,
            setAt: DateTime.now().millisecondsSinceEpoch,
            setBy: by,
          );
    schools_[i] = schools_[i].copyWith(
      region: region,
      subRegion: subRegion,
      district: district,
      gps: fix,
    );
    lastPlaceSaved = {
      'schoolID': schoolID,
      'region': region,
      'subRegion': subRegion,
      'district': district,
      'gps': fix,
      'by': by,
    };
  }

  @override
  Stream<List<Student>> watchStudents(String schoolID) => _live(
    () => studentsOf(schoolID),
    _studentsChanged.stream,
    firstAfterMs: 500,
  );

  @override
  Future<List<Txn>> vendorTransactions(String vendorID) async {
    await _pause(250);
    return [
      for (final t in _txns)
        if (_txnVendor[t.id] == vendorID) t,
    ];
  }

  @override
  Stream<VendorAccount> watchVendor(String vendorID) =>
      _live(() => _account(vendorID), _vendorChanged.stream);

  @override
  Future<void> saveFingerprint({
    required String studentID,
    required String template,
    required String schoolID,
    required String nickID,
  }) async {
    await _pause(500);
    final s = _students[studentID];
    if (s == null) return;
    _students[studentID] = s.copyWith(template: template);
    _studentsChanged.add(null);
  }

  @override
  Future<void> linkCard({
    required String studentID,
    required String cardUID,
  }) async {
    await _pause(400);
    for (final other in _students.values) {
      if (other.cardUID == cardUID && other.id != studentID) {
        throw AppError('This card already belongs to student ${other.id}');
      }
    }
    final s = _students[studentID];
    if (s == null) return;
    _students[studentID] = s.copyWith(cardUID: cardUID);
    _studentsChanged.add(null);
  }

  @override
  Future<void> recordFailedScan({
    required double amount,
    required Session session,
  }) async {
    _addTxn(
      session.vendorID,
      Txn(
        id: _cpId('CPP', vendorID: session.vendorID),
        timestamp: DateTime.now().millisecondsSinceEpoch,
        studentName: 'Unknown',
        type: Txn.purchase,
        amount: amount,
        status: Txn.failed,
        ref: Txn.refFingerprint,
        attendantID: session.attendantID,
        attendantName: session.attendantName,
      ),
      newest: true,
    );
  }

  @override
  Stream<UpdateInfo> watchUpdate() => const Stream.empty();

  @override
  Stream<Map<String, KnownFinger>> watchAllFingerprints() => _live(
    () => {
      for (final s in _students.values)
        if (s.enrolled) s.id: KnownFinger(s.activeSchoolID, s.template),
    },
    _studentsChanged.stream,
    firstAfterMs: 300,
  );

  @override
  Future<Student?> fetchStudent(String studentID) async {
    await _pause(200);
    return _students[studentID];
  }

  @override
  Future<Student> transferStudent({
    required Student student,
    required Session session,
  }) async {
    await _pause(500);
    final s = _students[student.id];
    if (s == null) throw AppError('Student ${student.id} not found');
    final nick = (studentsOf(session.schoolID).length + 1).toString().padLeft(
      4,
      '0',
    );
    final moved = Student(
      id: s.id,
      fullName: s.fullName,
      schoolID: session.schoolID,
      schoolName: session.schoolName,
      currentSchoolID: session.schoolID,
      currentSchoolName: session.schoolName,
      nickID: nick,
      cardUID: s.cardUID,
      balance: s.balance,
      template: s.template,
    );
    _students[s.id] = moved;
    transfers.add((s.id, s.activeSchoolID, session.schoolID));
    _studentsChanged.add(null);
    return moved;
  }

  /// Transfers made, for the tests: (student, from, to).
  final transfers = <(String, String, String)>[];

  // ── Attendants ──

  final Map<String, Attendant> _attendants = {
    demoAttendantID: const Attendant(
      id: demoAttendantID,
      fullName: demoAttendantName,
      contact: demoAttendantPhone,
    ),
  };
  final Map<String, Set<String>> _worksFor = {
    demoAttendantID: {'VND001', 'VND007'},
  };
  final _attendantsChanged = StreamController<void>.broadcast();

  @override
  Stream<List<Attendant>> watchAttendants(String vendorID) => _live(() {
    final list = [
      for (final e in _worksFor.entries)
        if (e.value.contains(vendorID) && _attendants[e.key] != null)
          _attendants[e.key]!,
    ]..sort((a, b) => a.fullName.compareTo(b.fullName));
    return list;
  }, _attendantsChanged.stream);

  @override
  Future<({Attendant attendant, bool created})> addAttendant({
    required String vendorID,
    required String firstName,
    required String lastName,
    required String phone,
  }) async {
    await _pause(400);
    final first = firstName.trim(), last = lastName.trim();
    if (first.isEmpty || last.isEmpty) {
      throw const AppError('Enter the first and last name');
    }
    final tel = normalizeUg(phone);
    if (tel.length != 13) {
      throw const AppError('Enter a valid phone number, e.g. 0772123456');
    }
    if (tel == _account(vendorID).contact) {
      throw const AppError("That is the vendor's own number");
    }
    for (final a in _attendants.values) {
      if (a.contact == tel) {
        _worksFor.putIfAbsent(a.id, () => {}).add(vendorID);
        _attendantsChanged.add(null);
        return (attendant: a, created: false);
      }
    }
    final id = 'ATT${(_attendants.length + 1).toString().padLeft(3, '0')}';
    final a = Attendant(id: id, fullName: '$first $last', contact: tel);
    _attendants[id] = a;
    _worksFor[id] = {vendorID};
    _attendantsChanged.add(null);
    return (attendant: a, created: true);
  }

  @override
  Future<Attendant> updateAttendant({
    required String vendorID,
    required String attendantID,
    required String firstName,
    required String lastName,
    required String phone,
  }) async {
    await _pause(400);
    final first = firstName.trim(), last = lastName.trim();
    if (first.isEmpty || last.isEmpty) {
      throw const AppError('Enter the first and last name');
    }
    final tel = normalizeUg(phone);
    if (tel.length != 13) {
      throw const AppError('Enter a valid phone number, e.g. 0772123456');
    }
    final old = _attendants[attendantID];
    if (old == null || !(_worksFor[attendantID]?.contains(vendorID) ?? false)) {
      throw const AppError('This attendant does not work for you');
    }
    if (tel == _account(vendorID).contact) {
      throw const AppError("That is the vendor's own number");
    }
    if (_attendants.values.any(
      (a) => a.contact == tel && a.id != attendantID,
    )) {
      throw const AppError('That number belongs to another attendant');
    }
    final a = Attendant(
      id: attendantID,
      fullName: '$first $last',
      contact: tel,
      active: old.active,
    );
    _attendants[attendantID] = a;
    _attendantsChanged.add(null);
    return a;
  }

  @override
  Future<void> removeAttendant({
    required String vendorID,
    required String attendantID,
  }) async {
    await _pause(300);
    _worksFor[attendantID]?.remove(vendorID);
    _attendantsChanged.add(null);
  }

  /// For the tests: the vendors this attendant works for.
  Set<String> worksFor(String attendantID) => {...?_worksFor[attendantID]};

  @override
  Future<void> tagTransaction({
    required String transactionId,
    String studentID = '',
    required Map<String, Object?> fields,
  }) async {
    // The sample server records attendants and visitors itself.
  }

  // ── BackendApi ──

  @override
  Future<ChargePreview> charge(String txnType, double amount) async {
    await _pause(180);
    final fee = txnType == 'Withdrawal' ? withdrawFee : purchaseFee;
    return ChargePreview(totalCharge: fee, totalPayable: amount + fee);
  }

  @override
  Future<PurchaseResult> purchase({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) async {
    await _pause(420);
    final seen = _requests[requestId];
    if (seen != null) return PurchaseResult.fromJson(seen, amount);

    final s = _students[studentID];
    if (s == null) throw AppError('Student $studentID not found');
    // As the server: a bursar's account takes and gives cash, never sells.
    if (_account(vendorID).kind == Session.bursar) {
      throw const AppError('A bursar account cannot sell');
    }
    if (attendantID.isNotEmpty && _attendantName(attendantID).isEmpty) {
      throw const AppError('This attendant is not registered for this vendor.');
    }
    final total = amount + purchaseFee;
    if (s.balance < total) throw const AppError('Insufficient balance');

    final newBalance = s.balance - total;
    _students[studentID] = s.copyWith(balance: newBalance);
    _setBalance(vendorID, _account(vendorID).balance + amount);
    final visitor = s.activeSchoolID != _vendorSchool[vendorID]?.$1;
    final id = _cpId('CPP', student: s);
    _addTxn(
      vendorID,
      Txn(
        id: id,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        studentID: s.id,
        studentName: s.fullName,
        type: Txn.purchase,
        amount: amount,
        charge: purchaseFee,
        status: Txn.completed,
        ref: ref,
        attendantID: attendantID,
        attendantName: _attendantName(attendantID),
        visitor: visitor,
      ),
      newest: true,
    );
    _studentsChanged.add(null);
    _vendorChanged.add(null);
    final json = <String, dynamic>{
      'transactionId': id,
      'newBalance': newBalance,
      'totalCharge': purchaseFee,
      'totalDeducted': total,
      'attendantID': attendantID,
      'visitor': visitor,
    };
    _requests[requestId] = json;
    return PurchaseResult.fromJson(json, amount);
  }

  @override
  Future<WithdrawResult> withdraw({
    required String vendorID,
    required double amount,
    required String note,
    required String requestId,
    String attendantID = '',
  }) async {
    await _pause(900);
    final total = amount + withdrawFee;
    final account = _account(vendorID);
    if (account.balance < total) {
      throw const AppError('Insufficient vendor balance');
    }
    _setBalance(vendorID, account.balance - total);
    final id = _cpId('CPW', vendorID: vendorID);
    _addTxn(
      vendorID,
      Txn(
        id: id,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        studentName: 'Vendor Withdrawal',
        type: Txn.withdrawal,
        amount: amount,
        charge: withdrawFee,
        status: Txn.completed,
        ref: note.isEmpty ? 'Cash withdrawal' : note,
        // Always the vendor's own number, whoever asked.
        paidContact: account.contact,
        attendantID: attendantID,
        attendantName: _attendantName(attendantID),
      ),
      newest: true,
    );
    _vendorChanged.add(null);
    return WithdrawResult(
      transactionId: id,
      newBalance: _account(vendorID).balance,
      totalCharge: withdrawFee,
      paidContact: account.contact,
      paidName: 'SARAH NALWOGA',
      attendantID: attendantID,
    );
  }

  @override
  Future<PurchaseResult> cashDeposit({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  }) => _cash(
    deposit: true,
    studentID: studentID,
    vendorID: vendorID,
    amount: amount,
    ref: ref,
    requestId: requestId,
    attendantID: attendantID,
  );

  @override
  Future<PurchaseResult> cashWithdraw({
    required String studentID,
    required String vendorID,
    required double amount,
    required String requestId,
    String attendantID = '',
  }) => _cash(
    deposit: false,
    studentID: studentID,
    vendorID: vendorID,
    amount: amount,
    ref: Txn.refFingerprint,
    requestId: requestId,
    attendantID: attendantID,
  );

  /// As the server: the vendor's balance pays for a deposit; a withdrawal
  /// moves the student's money to the vendor. No charge either way.
  Future<PurchaseResult> _cash({
    required bool deposit,
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    required String attendantID,
  }) async {
    await _pause(420);
    final seen = _requests[requestId];
    if (seen != null) return PurchaseResult.fromJson(seen, amount);
    final s = _students[studentID];
    if (s == null) throw AppError('Student $studentID not found');
    final vendor = _account(vendorID);
    if (deposit && vendor.balance < amount) {
      throw const AppError('Your balance is too low for this deposit');
    }
    if (!deposit && s.balance < amount) {
      throw const AppError('Insufficient balance');
    }
    final newBalance = deposit ? s.balance + amount : s.balance - amount;
    _students[studentID] = s.copyWith(balance: newBalance);
    _setBalance(
      vendorID,
      deposit ? vendor.balance - amount : vendor.balance + amount,
    );
    final visitor = s.activeSchoolID != _vendorSchool[vendorID]?.$1;
    final id = _cpId(deposit ? 'CPD' : 'CPW', student: s);
    _addTxn(
      vendorID,
      Txn(
        id: id,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        studentID: s.id,
        studentName: s.fullName,
        type: deposit ? Txn.deposit : Txn.cashWithdrawal,
        amount: amount,
        status: Txn.completed,
        ref: deposit ? 'Cash at ${vendor.name}' : ref,
        attendantID: attendantID,
        attendantName: _attendantName(attendantID),
        visitor: visitor,
        cash: true,
      ),
      newest: true,
    );
    _studentsChanged.add(null);
    _vendorChanged.add(null);
    final json = <String, dynamic>{
      'transactionId': id,
      'newBalance': newBalance,
      'totalCharge': 0,
      'totalDeducted': amount,
      'attendantID': attendantID,
      'visitor': visitor,
    };
    _requests[requestId] = json;
    return PurchaseResult.fromJson(json, amount);
  }

  @override
  Future<Student?> cardLookup(String cardKey) async {
    await _pause(300);
    for (final s in _students.values) {
      if (s.cardUID == cardKey || cardKey.endsWith(s.id)) return s;
    }
    return null;
  }

  @override
  Future<double?> studentBalance(String studentID) async {
    await _pause(150);
    return _students[studentID]?.balance;
  }

  @override
  Future<RequestStatus> requestStatus(String scope, String requestId) async {
    final seen = _requests[requestId];
    if (seen == null) return const RequestStatus(RequestState.unknown);
    return RequestStatus(
      RequestState.done,
      code: 200,
      result: {...seen, 'success': true},
    );
  }
}

// ─── Pretend fingerprint reader ──────────────────────────────────────────────

class DemoReader implements FingerReader {
  DemoReader(this._world);

  final DemoWorld _world;
  final _status = ValueNotifier(ReaderStatus.disconnected);
  final _events = StreamController<ReaderEvent>.broadcast();
  final Map<String, String> _templates = {};

  String? _enrolling;
  int _enrollScans = 0;

  @override
  ValueListenable<ReaderStatus> get status => _status;

  @override
  Stream<ReaderEvent> get events => _events.stream;

  @override
  Future<void> start() async {
    if (_status.value == ReaderStatus.connected) return;
    _status.value = ReaderStatus.connecting;
    await _pause(600);
    _status.value = ReaderStatus.connected;
  }

  @override
  Future<void> setTemplates(Map<String, String> templatesByStudent) async {
    _templates
      ..clear()
      ..addAll(templatesByStudent);
  }

  @override
  Future<void> upsertTemplate(String studentID, String template) async {
    _templates[studentID] = template;
  }

  @override
  Future<void> removeTemplate(String studentID) async {
    _templates.remove(studentID);
  }

  @override
  Future<void> startEnroll(String studentID) async {
    _enrolling = studentID;
    _enrollScans = 0;
    _templates.remove(studentID);
  }

  @override
  Future<void> cancelEnroll() async {
    _enrolling = null;
    _enrollScans = 0;
  }

  // ── What the preview's control panel calls ──

  bool get plugged => _status.value == ReaderStatus.connected;

  void togglePlug() {
    _status.value = plugged
        ? ReaderStatus.disconnected
        : ReaderStatus.connected;
    if (!plugged) cancelEnroll();
  }

  /// A student presses a finger on the reader.
  void pressFinger(String studentID) {
    if (!plugged) return;
    final enrolling = _enrolling;
    if (enrolling != null) {
      // A finger that already belongs to somebody else is refused.
      if (studentID != enrolling && _templates.containsKey(studentID)) {
        _events.add(EnrollDuplicate(studentID));
        cancelEnroll();
        return;
      }
      _enrollScans++;
      if (_enrollScans < 3) {
        _events.add(EnrollProgress(3 - _enrollScans));
      } else {
        final template = 'DEMO-$enrolling-${DateTime.now().millisecond}';
        _templates[enrolling] = template;
        cancelEnroll();
        _events.add(EnrollDone(template));
      }
      return;
    }
    if (_templates.containsKey(studentID) &&
        _world.student(studentID) != null) {
      _events.add(FingerMatched(studentID, 96));
    } else {
      _events.add(const FingerUnknown());
    }
  }

  void pressUnknownFinger() {
    if (!plugged) return;
    if (_enrolling != null) {
      pressFinger(_enrolling!);
      return;
    }
    _events.add(const FingerUnknown());
  }

  void pressBadly() {
    if (plugged) _events.add(const PoorScan());
  }

  /// For the tests: the reader reports a match at this score.
  void matchWithScore(String studentID, int score) {
    if (plugged) _events.add(FingerMatched(studentID, score));
  }
}

class DemoCardReader implements CardReader {
  final _available = ValueNotifier(true);
  final _taps = StreamController<String>.broadcast();

  @override
  ValueListenable<bool> get available => _available;

  @override
  Stream<String> get taps => _taps.stream;

  @override
  Future<void> start() async {}

  void tap(String value) => _taps.add(value);
}

class DemoCustomerDisplay implements CustomerDisplay {
  // The preview always draws the student's screen beside the till.
  final _second = ValueNotifier(true);
  final _view = ValueNotifier(const CustomerView());

  @override
  ValueListenable<bool> get secondScreen => _second;

  @override
  ValueListenable<CustomerView> get view => _view;

  @override
  Future<void> start() async {}

  @override
  void show(CustomerView view) => _view.value = view;
}

class DemoUpdater implements AppUpdater {
  final _state = ValueNotifier(const UpdateState());

  @override
  String get installedVersion => '2.0.0';

  @override
  ValueListenable<UpdateState> get state => _state;

  @override
  Future<void> start() async {}

  /// The preview's "the office published a new version" button.
  void publish() {
    _state.value = const UpdateState(
      stage: UpdateStage.available,
      info: UpdateInfo(
        latest: '2.1.0',
        apkUrl: 'https://example.com/school-vault-pos.apk',
        message: 'Faster card taps and a clearer receipt screen.',
      ),
    );
  }

  @override
  Future<void> downloadAndInstall() async {
    if (_state.value.stage == UpdateStage.downloading) return;
    for (var i = 0; i <= 20; i++) {
      _state.value = _state.value.copyWith(
        stage: UpdateStage.downloading,
        progress: i / 20,
      );
      await _pause(110);
    }
    _state.value = _state.value.copyWith(stage: UpdateStage.ready, progress: 1);
    await _pause(2200);
    // On a real till Android's installer takes over here.
    _state.value = const UpdateState();
  }

  @override
  Future<void> openLink() async {}
}

class MemorySessionStore implements SessionStore {
  Session? _session;

  @override
  Future<Session?> load() async => _session;

  @override
  Future<void> save(Session session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}

class MemoryStudentCache implements StudentCache {
  final Map<String, List<Student>> _bySchool = {};

  @override
  Future<List<Student>?> read(String schoolID) async => _bySchool[schoolID];

  @override
  Future<void> write(String schoolID, List<Student> students) async =>
      _bySchool[schoolID] = students;

  @override
  Future<void> clear() async => _bySchool.clear();
}
