// The real implementations, used on the Android till.
import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/models.dart';
import 'backend_api.dart';
import 'local_files.dart';
import 'services.dart';
import 'till_auth.dart';

Future<Services> buildLiveServices() async {
  await Firebase.initializeApp();
  final database = FirebaseDatabaseSignIn();
  final data = FirebaseData(signedIn: () => database.signedIn);
  final api = HttpBackendApi(data.apiUrl);
  unawaited(api.warmUp());
  // The till signs in to the database with a pass from the server. Every
  // list and lookup waits for a sign-in that is under way (GatedData); the
  // server address and the update notice do not, they are open to all.
  final auth = TillGate(fetch: api.tillSignIn, database: database);
  final info = await PackageInfo.fromPlatform();
  return Services(
    demo: false,
    data: GatedData(data, auth),
    api: api,
    reader: NativeFingerReader(),
    cards: NativeCardReader(),
    customer: NativeCustomerDisplay(),
    updater: LiveUpdater(data, info.version),
    sessions: PrefsSessionStore(),
    cache: FileStudentCache(),
    location: DeviceLocation(),
    auth: auth,
  );
}

/// The database's own sign-in. It remembers the till across restarts by
/// itself, so a till that was signed in is still signed in when it starts.
class FirebaseDatabaseSignIn implements DatabaseSignIn {
  @override
  bool get signedIn {
    try {
      return FirebaseAuth.instance.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> signInWithToken(String token) async {
    await FirebaseAuth.instance.signInWithCustomToken(token);
  }

  @override
  Future<void> signOut() => FirebaseAuth.instance.signOut();
}

const _wait = Duration(seconds: 12);

// ─── Where the tablet is ─────────────────────────────────────────────────────

class DeviceLocation implements LocationService {
  @override
  Future<GeoFix> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const AppError(
          'Location is off. Turn it on in the tablet settings.',
        );
      }
      var allowed = await Geolocator.checkPermission();
      if (allowed == LocationPermission.denied) {
        allowed = await Geolocator.requestPermission();
      }
      if (allowed == LocationPermission.denied ||
          allowed == LocationPermission.deniedForever) {
        throw const AppError(
          'Location not allowed. Allow it for this app in the tablet settings.',
        );
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 40),
        ),
      );
      return GeoFix(lat: p.latitude, lng: p.longitude, accuracy: p.accuracy);
    } on AppError {
      rethrow;
    } on TimeoutException {
      throw const AppError('No location yet. Step outside and try again.');
    } catch (e) {
      throw AppError('Could not get the location. ($e)');
    }
  }
}

Never _offline() =>
    throw const AppError('No connection. Check the internet and try again.');

// ─── Firebase ────────────────────────────────────────────────────────────────

class FirebaseData implements DataService {
  FirebaseData({bool Function()? signedIn}) : _signedIn = signedIn;

  /// Whether the database knows this till (see TillAuth).
  final bool Function()? _signedIn;

  DatabaseReference get _root => FirebaseDatabase.instance.ref();

  String? _apiUrl;

  /// The backend address from `Config/apiUrl`, read once and remembered.
  Future<String> apiUrl() async {
    final known = _apiUrl;
    if (known != null && known.isNotEmpty) return known;
    try {
      final snap = await _root.child('Config/apiUrl').get().timeout(_wait);
      final url = '${snap.value ?? ''}'.trim().replaceAll(RegExp(r'/+$'), '');
      _apiUrl = url;
      return url;
    } catch (_) {
      return '';
    }
  }

  Future<DataSnapshot> _get(String path) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _root.child(path).get().timeout(_wait);
      } on TimeoutException {
        _offline();
      } catch (e) {
        final denied = _denied(e);
        // A till that has only just signed in may be asking a moment before
        // the database has heard. Once more, a little later.
        if (denied && attempt == 0 && (_signedIn?.call() ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          continue;
        }
        throw AppError(
          'Could not read from the database. ($e)',
          details: denied ? const {'denied': true} : const {},
        );
      }
    }
  }

  static bool _denied(Object e) =>
      (e is FirebaseException && e.code.toLowerCase().contains('permission')) ||
      '$e'.toLowerCase().contains('permission');

  @override
  Future<List<Session>> loginVendor(String phone) async {
    final results = await Future.wait([
      _get('VendorAuth/$phone'),
      _get('AttendantAuth/$phone'),
    ]);
    final vendorAuth = results[0];
    final attendantAuth = results[1];
    final out = <Session>[];

    // The vendor's own phone: the whole account.
    if (vendorAuth.exists && vendorAuth.value is Map) {
      final m = vendorAuth.value as Map;
      final vendorID = '${m['vendorID'] ?? ''}';
      if (vendorID.isEmpty) {
        throw const AppError(
          'Vendor record is incomplete — contact the office',
        );
      }
      final v = await _vendorInfo(vendorID);
      out.add(
        Session.vendor(
          contact: phone,
          vendorID: vendorID,
          vendorName: v?.name ?? vendorID,
          schoolID: v?.schoolID ?? '${m['schoolID'] ?? ''}',
          schoolName: v?.schoolName ?? '${m['schoolName'] ?? ''}',
          kind: v?.kind ?? '',
        ),
      );
    }

    // An attendant's phone: one till per vendor they work for.
    if (attendantAuth.exists) {
      final a = attendantAuth.value;
      final attendantID = a is Map ? '${a['attendantID'] ?? ''}' : '$a';
      final rec = attendantID.isEmpty
          ? null
          : await _get('Attendants/$attendantID');
      final att = rec != null && rec.value is Map ? rec.value as Map : null;
      final active = att != null && '${att['status'] ?? 'active'}' == 'active';
      if (att != null && !active && out.isEmpty) {
        throw const AppError(
          'This attendant account is not active. Contact the office.',
        );
      }
      if (active) {
        final vendors = att['vendors'] is Map ? att['vendors'] as Map : {};
        final name = '${att['fullName'] ?? ''}';
        final ids = [
          for (final e in vendors.entries)
            if (e.value == true) '${e.key}',
        ]..sort();
        final infos = await Future.wait(ids.map(_vendorInfo));
        for (var i = 0; i < ids.length; i++) {
          final v = infos[i];
          if (v == null) continue; // vendor removed since
          out.add(
            Session.vendor(
              contact: phone,
              vendorID: ids[i],
              vendorName: v.name,
              schoolID: v.schoolID,
              schoolName: v.schoolName,
              attendantID: attendantID,
              attendantName: name.isEmpty ? 'Attendant' : name,
              kind: v.kind,
            ),
          );
        }
      }
    }

    if (out.isEmpty) {
      throw const AppError(
        'This phone number is not registered as a vendor or attendant',
      );
    }
    return out;
  }

  /// A vendor's name, school and kind (vendor or bursar), read field by
  /// field so the record's other children (its attendant list) are not
  /// downloaded.
  Future<({String name, String schoolID, String schoolName, String kind})?>
  _vendorInfo(String vendorID) async {
    final r = await Future.wait([
      _get('Vendors/$vendorID/name'),
      _get('Vendors/$vendorID/fullName'),
      _get('Vendors/$vendorID/schoolID'),
      _get('Vendors/$vendorID/schoolName'),
      _get('Vendors/$vendorID/kind'),
    ]);
    if (!r.any((s) => s.exists)) return null;
    String v(DataSnapshot s) => s.exists ? '${s.value}' : '';
    final name = v(r[0]).isNotEmpty ? v(r[0]) : v(r[1]);
    return (
      name: name.isEmpty ? vendorID : name,
      schoolID: v(r[2]),
      schoolName: v(r[3]),
      kind: accountKind(r[4].value),
    );
  }

  @override
  Future<Session> loginAgent(
    String phone, {
    TillPass pass = TillPass.none,
  }) async {
    final snap = await _get('FieldAgentAuth/$phone');
    // A dashboard admin (super or sub) works as a field agent too. The
    // server says who they are; the list of admins is read here only when
    // the server gave no answer (see agentSession).
    return agentSession(
      phone: phone,
      exists: snap.exists,
      value: snap.value,
      pass: pass,
      readAdmins: () async => (await _get('Admins')).value,
    );
  }

  @override
  Future<List<School>> schools() async {
    final snap = await _get('Schools');
    final out = <School>[];
    for (final child in snap.children) {
      final key = child.key ?? '';
      // Lookup nodes that live beside the schools, not schools themselves.
      if (key == 'nickIDs' || key == 'undefined') continue;
      if (RegExp(r'^\d+$').hasMatch(key)) continue;
      final v = child.value;
      if (v is! Map) continue;
      final school = School.fromMap(key, v);
      if (school.name.isEmpty) continue;
      out.add(school);
    }
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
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
    final s = 'Schools/$schoolID';
    final upd = <String, Object?>{
      '$s/region': region,
      '$s/subRegion': subRegion,
      '$s/district': district,
      '$s/location': district,
    };
    if (gps != null) {
      upd['$s/gps'] = {
        'lat': double.parse(gps.lat.toStringAsFixed(6)),
        'lng': double.parse(gps.lng.toStringAsFixed(6)),
        if (gps.accuracy > 0) 'accuracy': gps.accuracy.round(),
        'setAt': ServerValue.timestamp,
        'setBy': by,
      };
    }
    try {
      await _root.update(upd).timeout(_wait);
    } on TimeoutException {
      _offline();
    } catch (e) {
      throw AppError('Could not save the school. ($e)');
    }
  }

  @override
  Stream<List<Student>> watchStudents(String schoolID) {
    return _root
        .child('Students')
        .orderByChild('schoolID')
        .equalTo(schoolID)
        .onValue
        .map((event) {
          final out = <Student>[];
          for (final child in event.snapshot.children) {
            final v = child.value;
            if (v is! Map) continue;
            out.add(Student.fromMap(child.key ?? '', v));
          }
          out.sort(
            (a, b) =>
                a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
          );
          return out;
        });
  }

  @override
  Future<List<Txn>> vendorTransactions(String vendorID) async {
    // Read with a one-time listener, as the previous app did, not get(): the
    // database has no index on Transactions/vendorID, and the server refuses
    // an un-indexed get() query, while a listener falls back to filtering on
    // the device.
    DataSnapshot snap;
    try {
      snap =
          (await _root
                  .child('Transactions')
                  .orderByChild('vendorID')
                  .equalTo(vendorID)
                  .once()
                  .timeout(const Duration(seconds: 25)))
              .snapshot;
    } on TimeoutException {
      _offline();
    }
    final out = <Txn>[];
    for (final child in snap.children) {
      final v = child.value;
      if (v is! Map) continue;
      out.add(Txn.fromMap(child.key ?? '', v));
    }
    out.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return out;
  }

  @override
  Stream<VendorAccount> watchVendor(String vendorID) {
    return _root.child('Vendors/$vendorID').onValue.map((event) {
      final v = event.snapshot.value;
      if (v is! Map) return const VendorAccount();
      return VendorAccount(
        balance: (v['Balance'] as num?)?.toDouble() ?? 0,
        contact: '${v['contact'] ?? ''}',
        name: '${v['name'] ?? v['fullName'] ?? ''}',
        kind: accountKind(v['kind']),
      );
    });
  }

  @override
  Future<double?> studentBalance(String studentID) async {
    try {
      final snap = await _root
          .child('Students/$studentID/Balance')
          .get()
          .timeout(const Duration(seconds: 5));
      return (snap.value as num?)?.toDouble();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveFingerprint({
    required String studentID,
    required String template,
    required String schoolID,
    required String nickID,
  }) async {
    // The same places the old app wrote to, in one go.
    final updates = <String, Object?>{
      'Students/$studentID/fingerprintTemplate': template,
      'Fingerprints/$studentID/fingerprintTemplate': template,
      'Fingerprints/$studentID/studentID': studentID,
      'Fingerprints/$studentID/schoolID': schoolID,
    };
    if (schoolID.isNotEmpty && nickID.isNotEmpty) {
      updates['Schools/$schoolID/studentNicks/$nickID/studentID'] = studentID;
    }
    try {
      await _root.update(updates).timeout(_wait);
    } on TimeoutException {
      _offline();
    }
  }

  @override
  Future<void> linkCard({
    required String studentID,
    required String cardUID,
  }) async {
    final owner = await _get('Cards/$cardUID');
    if (owner.exists && '${owner.value}' != studentID) {
      throw AppError('This card already belongs to student ${owner.value}');
    }
    final previous = await _get('Students/$studentID/cardUID');
    final updates = <String, Object?>{
      'Cards/$cardUID': studentID,
      'Students/$studentID/cardUID': cardUID,
    };
    final old = '${previous.value ?? ''}';
    if (old.isNotEmpty && old != cardUID) updates['Cards/$old'] = null;
    try {
      await _root.update(updates).timeout(_wait);
    } on TimeoutException {
      _offline();
    }
  }

  /// A CP number for a record the till writes itself (no student): the
  /// prefix, 000, the vendor number, then the vendor's own count, claimed in
  /// TxnIds/ so it is never given out twice. The server makes the same
  /// shape for a vendor's payouts (see new_txn_id in app.py).
  Future<String> _vendorTxnId(String prefix, String vendorID) async {
    final digits = vendorID.replaceAll(RegExp(r'\D'), '');
    final vendorNo =
        (digits.length > 4 ? digits.substring(digits.length - 4) : digits)
            .padLeft(4, '0');
    for (var i = 0; i < 50; i++) {
      final count = await _root
          .child('Vendors/$vendorID/txnSeq')
          .runTransaction(
            (c) => Transaction.success(((c as num?)?.toInt() ?? 0) + 1),
          )
          .timeout(_wait);
      final n = (count.snapshot.value as num?)?.toInt() ?? 0;
      final id =
          '${prefix}000$vendorNo${(n % 100000).toString().padLeft(5, '0')}';
      final claim = await _root
          .child('TxnIds/$id')
          .runTransaction(
            (cur) => cur == null
                ? Transaction.success({
                    'kind': 'Purchase',
                    'at': DateTime.now().millisecondsSinceEpoch,
                  })
                : Transaction.abort(),
          )
          .timeout(_wait);
      if (claim.committed) return id;
    }
    return _root.child('Transactions').push().key ?? '';
  }

  @override
  Future<void> recordFailedScan({
    required double amount,
    required Session session,
  }) async {
    final now = DateTime.now();
    String id;
    try {
      id = await _vendorTxnId('CPP', session.vendorID);
    } catch (_) {
      id = _root.child('Transactions').push().key ?? '';
    }
    final ref = _root.child('Transactions/$id');
    await ref.set({
      'id': id,
      'date': DateFormat('yyyy-MM-dd').format(now),
      'timestamp': now.millisecondsSinceEpoch,
      'studentName': 'Unknown',
      'schoolID': session.schoolID,
      'schoolName': session.schoolName,
      'type': Txn.purchase,
      'amount': amount,
      'vendorID': session.vendorID,
      'vendorName': session.vendorName,
      'status': Txn.failed,
      'ref': Txn.refFingerprint,
      if (session.isAttendant) 'attendantID': session.attendantID,
      if (session.isAttendant) 'attendantName': session.attendantName,
    });
  }

  @override
  Stream<UpdateInfo> watchUpdate() {
    return _root.child('Config/posApp').onValue.map((event) {
      final v = event.snapshot.value;
      return v is Map ? UpdateInfo.fromMap(v) : const UpdateInfo();
    });
  }

  @override
  Stream<Map<String, KnownFinger>> watchAllFingerprints() {
    // Fingerprints/{studentID} = {studentID, schoolID, fingerprintTemplate}:
    // a small node kept beside the student records just for this.
    return _root.child('Fingerprints').onValue.map((event) {
      final out = <String, KnownFinger>{};
      for (final child in event.snapshot.children) {
        final v = child.value;
        if (v is! Map) continue;
        final template = '${v['fingerprintTemplate'] ?? ''}'.trim();
        if (template.isEmpty) continue;
        out[child.key ?? ''] = KnownFinger('${v['schoolID'] ?? ''}', template);
      }
      out.remove('');
      return out;
    });
  }

  /// The fields of a student record the till uses, read one by one so the
  /// record's history (every deposit and purchase) is not downloaded.
  static const _studentFields = [
    'id',
    'fullName',
    'firstName',
    'otherNames',
    'lastName',
    'className',
    'schoolID',
    'schoolName',
    'currentSchoolID',
    'currentSchoolName',
    'nickID',
    'cardUID',
    'Balance',
    'fingerprintTemplate',
  ];

  @override
  Future<Student?> fetchStudent(String studentID) async {
    if (studentID.isEmpty || studentID.contains(RegExp(r'[.#$\[\]/]'))) {
      return null;
    }
    final snaps = await Future.wait(
      _studentFields.map((f) => _get('Students/$studentID/$f')),
    );
    if (!snaps.any((s) => s.exists)) return null;
    return Student.fromMap(studentID, {
      for (var i = 0; i < _studentFields.length; i++)
        if (snaps[i].exists) _studentFields[i]: snaps[i].value,
    });
  }

  @override
  Future<Student> transferStudent({
    required Student student,
    required Session session,
  }) async {
    final id = student.id;
    final to = session.schoolID;
    final toName = session.schoolName;
    final from = student.activeSchoolID;
    final fromName = student.activeSchoolName;
    if (to.isEmpty) throw const AppError('This till has no school set.');
    if (from == to) return student;

    try {
      // The student's card number at the new school: the next one there.
      final counter = await _root
          .child('Schools/$to/studentNickCount')
          .runTransaction(
            (cur) => Transaction.success(((cur as num?)?.toInt() ?? 0) + 1),
          )
          .timeout(_wait);
      if (!counter.committed) {
        throw const AppError('Could not give the student a card number here.');
      }
      final nick = ((counter.snapshot.value as num?)?.toInt() ?? 1)
          .toString()
          .padLeft(4, '0');

      final r = await Future.wait([
        _get('Students/$id/formerSchoolIDs'),
        _get('Students/$id/formerSchoolNames'),
        _get('Schools/$from/studentNicks/${student.nickID}/studentID'),
      ]);
      List<Object?> list(DataSnapshot s) =>
          s.value is List ? List<Object?>.of(s.value as List) : <Object?>[];
      final formerIDs = list(r[0])..add(from);
      final formerNames = list(r[1])..add(fromName);
      final oldNickIsTheirs = '${r[2].value ?? ''}' == id;

      final now = DateTime.now();
      final moveKey = _root.child('Students/$id/transfers').push().key;
      final updates = <String, Object?>{
        'Students/$id/schoolID': to,
        'Students/$id/schoolName': toName,
        'Students/$id/currentSchoolID': to,
        'Students/$id/currentSchoolName': toName,
        'Students/$id/formerSchoolIDs': formerIDs,
        'Students/$id/formerSchoolNames': formerNames,
        // Classes differ between schools; the office sets the new one.
        'Students/$id/classID': '',
        'Students/$id/className': '',
        'Students/$id/stream': '',
        'Students/$id/nickID': nick,
        'Students/$id/transfers/$moveKey': {
          'fromSchoolID': from,
          'fromSchoolName': fromName,
          'toSchoolID': to,
          'toSchoolName': toName,
          'at': now.millisecondsSinceEpoch,
          'date': DateFormat('yyyy-MM-dd').format(now),
          'via': 'POS',
          'vendorID': session.vendorID,
          'vendorName': session.vendorName,
          if (session.isAttendant) 'attendantID': session.attendantID,
          if (session.isAttendant) 'attendantName': session.attendantName,
        },
        'Schools/$to/Students/$id': true,
        'Schools/$to/studentNicks/$nick/studentID': id,
        'Fingerprints/$id/schoolID': to,
        if (from.isNotEmpty) 'Schools/$from/Students/$id': null,
        if (from.isNotEmpty) 'Schools/$from/students/$id': null,
        if (from.isNotEmpty && oldNickIsTheirs && student.nickID.isNotEmpty)
          'Schools/$from/studentNicks/${student.nickID}': null,
      };
      await _root.update(updates).timeout(_wait);

      // Head counts, each on its own so two tills cannot overwrite each other.
      unawaited(
        _root
            .child('Schools/$to/studentCount')
            .runTransaction(
              (c) => Transaction.success(((c as num?)?.toInt() ?? 0) + 1),
            )
            .then((_) {}, onError: (Object _) {}),
      );
      if (from.isNotEmpty) {
        unawaited(
          _root
              .child('Schools/$from/studentCount')
              .runTransaction((c) {
                final n = (c as num?)?.toInt() ?? 0;
                return Transaction.success(n > 0 ? n - 1 : 0);
              })
              .then((_) {}, onError: (Object _) {}),
        );
      }

      return Student(
        id: id,
        fullName: student.fullName,
        schoolID: to,
        schoolName: toName,
        currentSchoolID: to,
        currentSchoolName: toName,
        nickID: nick,
        cardUID: student.cardUID,
        balance: student.balance,
        template: student.template,
      );
    } on TimeoutException {
      _offline();
    }
  }

  @override
  Stream<List<Attendant>> watchAttendants(String vendorID) {
    return _root.child('Vendors/$vendorID/Attendants').onValue.asyncMap((
      event,
    ) async {
      final ids = [
        for (final c in event.snapshot.children)
          if (c.value == true && (c.key ?? '').isNotEmpty) c.key!,
      ];
      final list = await Future.wait(
        ids.map((id) async {
          final r = await Future.wait([
            _get('Attendants/$id/fullName'),
            _get('Attendants/$id/contact'),
            _get('Attendants/$id/status'),
          ]);
          return Attendant(
            id: id,
            fullName: r[0].exists ? '${r[0].value}' : id,
            contact: r[1].exists ? '${r[1].value}' : '',
            active: '${r[2].value ?? 'active'}' == 'active',
          );
        }),
      );
      list.sort(
        (a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
      );
      return list;
    });
  }

  @override
  Future<({Attendant attendant, bool created})> addAttendant({
    required String vendorID,
    required String firstName,
    required String lastName,
    required String phone,
  }) async {
    final first = firstName.trim();
    final last = lastName.trim();
    final tel = normalizeUg(phone);
    if (first.isEmpty || last.isEmpty) {
      throw const AppError('Enter the first and last name');
    }
    if (tel.length != 13) {
      throw const AppError('Enter a valid phone number, e.g. 0772123456');
    }
    final r = await Future.wait([
      _get('Vendors/$vendorID/contact'),
      _get('AttendantAuth/$tel'),
    ]);
    if (normalizeUg('${r[0].value ?? ''}') == tel) {
      throw const AppError("That is the vendor's own number");
    }
    try {
      final auth = r[1];
      if (auth.exists) {
        // Already an attendant (perhaps for another vendor): link them.
        final v = auth.value;
        final id = v is Map ? '${v['attendantID'] ?? ''}' : '$v';
        if (id.isEmpty) throw const AppError('That number is set up wrongly');
        await _root
            .update({
              'Attendants/$id/vendors/$vendorID': true,
              'Vendors/$vendorID/Attendants/$id': true,
            })
            .timeout(_wait);
        final f = await Future.wait([
          _get('Attendants/$id/fullName'),
          _get('Attendants/$id/status'),
        ]);
        return (
          attendant: Attendant(
            id: id,
            fullName: f[0].exists ? '${f[0].value}' : '$first $last',
            contact: tel,
            active: '${f[1].value ?? 'active'}' == 'active',
          ),
          created: false,
        );
      }

      // New attendant: the next ATT number, as the portal gives them.
      final now = DateTime.now().toIso8601String();
      final name = '$first $last';
      for (var i = 0; i < 50; i++) {
        final count = await _root
            .child('Meta/lastAttendantNo')
            .runTransaction(
              (c) => Transaction.success(((c as num?)?.toInt() ?? 0) + 1),
            )
            .timeout(_wait);
        final n = (count.snapshot.value as num?)?.toInt() ?? 0;
        final id = 'ATT${n.toString().padLeft(3, '0')}';
        final made = await _root
            .child('Attendants/$id')
            .runTransaction(
              (cur) => cur == null
                  ? Transaction.success({
                      'id': id,
                      'firstName': first,
                      'lastName': last,
                      'fullName': name,
                      'contact': tel,
                      'status': 'active',
                      'vendors': {vendorID: true},
                      'createdAt': now,
                      'createdByVendor': vendorID,
                    })
                  : Transaction.abort(),
            )
            .timeout(_wait);
        if (!made.committed) continue;
        await _root
            .update({
              'AttendantAuth/$tel': {
                'attendantID': id,
                'name': name,
                'contact': tel,
                'createdAt': now,
              },
              'Vendors/$vendorID/Attendants/$id': true,
            })
            .timeout(_wait);
        return (
          attendant: Attendant(id: id, fullName: name, contact: tel),
          created: true,
        );
      }
      throw const AppError('Could not give the attendant a number. Try again.');
    } on TimeoutException {
      _offline();
    }
  }

  @override
  Future<Attendant> updateAttendant({
    required String vendorID,
    required String attendantID,
    required String firstName,
    required String lastName,
    required String phone,
  }) async {
    final first = firstName.trim();
    final last = lastName.trim();
    final tel = normalizeUg(phone);
    if (first.isEmpty || last.isEmpty) {
      throw const AppError('Enter the first and last name');
    }
    if (tel.length != 13) {
      throw const AppError('Enter a valid phone number, e.g. 0772123456');
    }
    try {
      final r = await Future.wait([
        _get('Attendants/$attendantID'),
        _get('Vendors/$vendorID/contact'),
        _get('AttendantAuth/$tel'),
      ]);
      final a = r[0].value;
      final vendors = a is Map ? a['vendors'] : null;
      if (a is! Map || vendors is! Map || vendors[vendorID] != true) {
        throw const AppError('This attendant does not work for you');
      }
      if (normalizeUg('${r[1].value ?? ''}') == tel) {
        throw const AppError("That is the vendor's own number");
      }
      if (r[2].exists) {
        final v = r[2].value;
        final owner = v is Map ? '${v['attendantID'] ?? ''}' : '$v';
        if (owner != attendantID) {
          throw const AppError('That number belongs to another attendant');
        }
      }
      final name = '$first $last';
      final now = DateTime.now().toIso8601String();
      final oldTel = normalizeUg('${a['contact'] ?? ''}');
      final upd = <String, Object?>{
        'Attendants/$attendantID/firstName': first,
        'Attendants/$attendantID/lastName': last,
        'Attendants/$attendantID/fullName': name,
        'Attendants/$attendantID/contact': tel,
        'Attendants/$attendantID/updatedAt': now,
        'Attendants/$attendantID/updatedByVendor': vendorID,
      };
      if (tel != oldTel) {
        upd['AttendantAuth/$tel'] = {
          'attendantID': attendantID,
          'name': name,
          'contact': tel,
          'createdAt': now,
        };
        // The old number stops signing in, if it pointed at this attendant.
        if (oldTel.isNotEmpty) {
          final was = (await _get('AttendantAuth/$oldTel')).value;
          final owner = was is Map ? '${was['attendantID'] ?? ''}' : '$was';
          if (owner == attendantID) upd['AttendantAuth/$oldTel'] = null;
        }
      } else {
        upd['AttendantAuth/$tel/name'] = name;
      }
      await _root.update(upd).timeout(_wait);
      return Attendant(
        id: attendantID,
        fullName: name,
        contact: tel,
        active: '${a['status'] ?? 'active'}' == 'active',
      );
    } on TimeoutException {
      _offline();
    }
  }

  @override
  Future<void> removeAttendant({
    required String vendorID,
    required String attendantID,
  }) async {
    try {
      await _root
          .update({
            'Attendants/$attendantID/vendors/$vendorID': null,
            'Vendors/$vendorID/Attendants/$attendantID': null,
          })
          .timeout(_wait);
    } on TimeoutException {
      _offline();
    }
  }

  @override
  Future<void> tagTransaction({
    required String transactionId,
    String studentID = '',
    required Map<String, Object?> fields,
  }) async {
    if (transactionId.isEmpty || fields.isEmpty) return;
    final updates = <String, Object?>{
      for (final e in fields.entries)
        'Transactions/$transactionId/${e.key}': e.value,
      if (studentID.isNotEmpty)
        for (final e in fields.entries)
          'Students/$studentID/transactions/$transactionId/${e.key}': e.value,
    };
    await _root.update(updates).timeout(_wait);
  }
}

// ─── Fingerprint reader (native ZKTeco kit) ──────────────────────────────────

class NativeFingerReader implements FingerReader {
  static const _method = MethodChannel('vaultpos/reader');
  static const _eventChannel = EventChannel('vaultpos/reader/events');

  final _status = ValueNotifier(ReaderStatus.disconnected);
  final _events = StreamController<ReaderEvent>.broadcast();
  StreamSubscription<dynamic>? _sub;

  @override
  ValueListenable<ReaderStatus> get status => _status;

  @override
  Stream<ReaderEvent> get events => _events.stream;

  @override
  Future<void> start() async {
    _sub ??= _eventChannel.receiveBroadcastStream().listen(_onNative);
    try {
      await _method.invokeMethod('start');
    } catch (e) {
      debugPrint('reader start failed: $e');
    }
  }

  void _onNative(dynamic raw) {
    if (raw is! Map) return;
    switch (raw['type']) {
      case 'status':
        _status.value = switch (raw['status']) {
          'connected' => ReaderStatus.connected,
          'connecting' => ReaderStatus.connecting,
          'denied' => ReaderStatus.denied,
          _ => ReaderStatus.disconnected,
        };
      case 'match':
        _events.add(
          FingerMatched('${raw['id']}', (raw['score'] as num?)?.toInt() ?? 0),
        );
      case 'unknown':
        _events.add(const FingerUnknown());
      case 'poor':
        _events.add(const PoorScan());
      case 'enrollProgress':
        _events.add(EnrollProgress((raw['remaining'] as num?)?.toInt() ?? 0));
      case 'enrollDuplicate':
        _events.add(EnrollDuplicate('${raw['id']}'));
      case 'enrollWrongFinger':
        _events.add(const EnrollWrongFinger());
      case 'enrollDone':
        _events.add(EnrollDone('${raw['template']}'));
      case 'enrollError':
        _events.add(EnrollFailed('${raw['message']}'));
    }
  }

  Future<void> _call(String method, [Object? args]) async {
    try {
      await _method.invokeMethod(method, args);
    } catch (e) {
      debugPrint('reader $method failed: $e');
    }
  }

  @override
  Future<void> setTemplates(Map<String, String> templatesByStudent) =>
      _call('setTemplates', {'templates': templatesByStudent});

  @override
  Future<void> upsertTemplate(String studentID, String template) =>
      _call('upsertTemplate', {'id': studentID, 'template': template});

  @override
  Future<void> removeTemplate(String studentID) =>
      _call('removeTemplate', {'id': studentID});

  @override
  Future<void> startEnroll(String studentID) =>
      _call('startEnroll', {'id': studentID});

  @override
  Future<void> cancelEnroll() => _call('cancelEnroll');
}

// ─── Card reader (the device's built-in NFC) ─────────────────────────────────

class NativeCardReader implements CardReader {
  static const _method = MethodChannel('vaultpos/cards');
  static const _eventChannel = EventChannel('vaultpos/cards/events');

  final _available = ValueNotifier(false);
  final _taps = StreamController<String>.broadcast();
  StreamSubscription<dynamic>? _sub;

  @override
  ValueListenable<bool> get available => _available;

  @override
  Stream<String> get taps => _taps.stream;

  @override
  Future<void> start() async {
    _sub ??= _eventChannel.receiveBroadcastStream().listen((raw) {
      final value = '$raw'.trim();
      if (value.isNotEmpty) _taps.add(value);
    });
    try {
      _available.value = await _method.invokeMethod<bool>('start') ?? false;
    } catch (e) {
      debugPrint('card reader start failed: $e');
    }
  }
}

// ─── Student-facing screen (second display) ──────────────────────────────────

class NativeCustomerDisplay implements CustomerDisplay {
  static const _method = MethodChannel('vaultpos/customer');

  final _second = ValueNotifier(false);
  final _view = ValueNotifier(const CustomerView());

  @override
  ValueListenable<bool> get secondScreen => _second;

  @override
  ValueListenable<CustomerView> get view => _view;

  @override
  Future<void> start() async {
    _method.setMethodCallHandler((call) async {
      if (call.method == 'secondScreen') {
        _second.value = call.arguments == true;
        // A screen that has just come on needs to be told what to show.
        if (_second.value) _push(_view.value);
      }
    });
    try {
      _second.value = await _method.invokeMethod<bool>('start') ?? false;
    } catch (e) {
      debugPrint('customer display start failed: $e');
    }
    if (_second.value) _push(_view.value);
  }

  @override
  void show(CustomerView view) {
    _view.value = view;
    if (_second.value) _push(view);
  }

  void _push(CustomerView view) {
    _method.invokeMethod('show', view.toMap()).catchError((Object e) {
      debugPrint('customer display show failed: $e');
    });
  }
}

// ─── App updates ─────────────────────────────────────────────────────────────

class LiveUpdater implements AppUpdater {
  LiveUpdater(this._data, this.installedVersion);

  static const _system = MethodChannel('vaultpos/system');

  final DataService _data;

  @override
  final String installedVersion;

  final _state = ValueNotifier(const UpdateState());
  StreamSubscription<UpdateInfo>? _sub;
  bool _busy = false;

  @override
  ValueListenable<UpdateState> get state => _state;

  @override
  Future<void> start() async {
    // Listening, not asking once: a till that is left running still hears
    // about a new build the moment the office publishes it.
    _sub ??= _data.watchUpdate().listen(_onInfo, onError: (_) {});
  }

  void _onInfo(UpdateInfo info) {
    if (_busy) return;
    final newer =
        info.latest.isNotEmpty &&
        compareVersions(installedVersion, info.latest) < 0;
    final tooOld =
        info.minSupported.isNotEmpty &&
        compareVersions(installedVersion, info.minSupported) < 0;
    // Only a secure link is ever followed. Android itself then refuses any
    // file that was not signed with the same key as this app.
    if ((newer || tooOld) && info.apkUrl.startsWith('https://')) {
      _state.value = UpdateState(
        stage: UpdateStage.available,
        info: info,
        required: tooOld,
      );
    } else {
      _state.value = const UpdateState();
    }
  }

  @override
  Future<void> downloadAndInstall() async {
    final current = _state.value;
    if (_busy || current.info.apkUrl.isEmpty) return;
    _busy = true;
    _state.value = current.copyWith(
      stage: UpdateStage.downloading,
      progress: 0,
      error: '',
    );
    try {
      final safe = current.info.latest.replaceAll(
        RegExp(r'[^0-9A-Za-z.]'),
        '_',
      );
      final path = await downloadToCache(
        current.info.apkUrl,
        'school-vault-pos-$safe.apk',
        (p) {
          // One screen update per percent, not one per network packet.
          if (p - _state.value.progress >= 0.01 || p >= 1) {
            _state.value = _state.value.copyWith(progress: p);
          }
        },
      );
      _state.value = _state.value.copyWith(
        stage: UpdateStage.ready,
        progress: 1,
      );
      await _system.invokeMethod('installApk', {'path': path});
    } catch (e) {
      _state.value = _state.value.copyWith(
        stage: UpdateStage.failed,
        error:
            'The update could not be downloaded. '
            'Check the internet and try again.',
      );
      debugPrint('update failed: $e');
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> openLink() async {
    final url = _state.value.info.apkUrl;
    if (url.isEmpty) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

// ─── Kept on the device ──────────────────────────────────────────────────────

class PrefsSessionStore implements SessionStore {
  static const _key = 'pos_session';

  @override
  Future<Session?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      final m = (jsonDecode(raw) as Map).map((k, v) => MapEntry('$k', '$v'));
      return Session.fromMap(m);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Session session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(session.toMap()));
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

class FileStudentCache implements StudentCache {
  static const _indexKey = 'student_cache_files';

  String _name(String schoolID) =>
      'students_${schoolID.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.json';

  @override
  Future<List<Student>?> read(String schoolID) async {
    final raw = await readLocalText(_name(schoolID));
    if (raw == null) return null;
    try {
      // Decoding a few thousand fingerprints is work; keep it off the screen's
      // thread so the till stays responsive while it starts.
      final list = await compute(_decode, raw);
      return list;
    } catch (_) {
      return null;
    }
  }

  static List<Student> _decode(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final list = decoded['students'] as List<dynamic>;
    return [
      for (final item in list)
        if (item is Map) Student.fromMap('${item['id']}', item),
    ];
  }

  @override
  Future<void> write(String schoolID, List<Student> students) async {
    final name = _name(schoolID);
    final body = jsonEncode({
      'savedAt': DateTime.now().millisecondsSinceEpoch,
      'students': [for (final s in students) s.toMap()],
    });
    await writeLocalText(name, body);
    final prefs = await SharedPreferences.getInstance();
    final files = prefs.getStringList(_indexKey) ?? <String>[];
    if (!files.contains(name)) {
      await prefs.setStringList(_indexKey, [...files, name]);
    }
  }

  /// Removes every school's copy. Called at logout, so the next person to
  /// use the device does not inherit somebody else's student list.
  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final name in prefs.getStringList(_indexKey) ?? const <String>[]) {
      await deleteLocal(name);
    }
    await prefs.remove(_indexKey);
  }
}
