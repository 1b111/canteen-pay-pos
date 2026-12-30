// Signing the till in to the database, without anything on screen changing.
//
// Nothing in this file touches Firebase: the database is reached through
// [DatabaseSignIn] and the server through a function, so all of it runs in
// tests. The Firebase half is `FirebaseDatabaseSignIn` in live.dart.
import 'dart:async';

import '../core/admin_agent.dart';
import '../core/models.dart';
import 'services.dart';

/// The server's reply to "sign this till in", as it arrived.
class TillAnswer {
  /// The HTTP status, or 0 when nothing came back.
  final int status;

  /// The body, when it was JSON.
  final Map<String, dynamic>? json;
  const TillAnswer(this.status, [this.json]);

  static const nothing = TillAnswer(0);
}

/// POST {server}/api/till/sign-in with {"tab": "vendor"|"agent", "phone"}.
typedef TillTokenFetch = Future<TillAnswer> Function(String tab, String phone);

/// The database's own sign-in, as little of it as the till needs.
abstract class DatabaseSignIn {
  bool get signedIn;
  Future<void> signInWithToken(String token);
  Future<void> signOut();
}

/// Reads the server's reply. [token] is '' unless a pass was given.
///
/// An older server has no sign-in address and answers every unknown address
/// with 404 {"success": false, "message": "Not found"}. That is "no answer",
/// not "this phone is not registered": the till then signs people in exactly
/// as it did before the server could give passes.
({TillPass pass, String token}) readTillAnswer(TillAnswer answer) {
  final j = answer.json;
  if (j == null) return (pass: TillPass.none, token: '');
  String text(String key) => j[key] is String ? (j[key] as String).trim() : '';

  if (answer.status == 200 && j['success'] == true) {
    return (
      pass: TillPass(
        answered: true,
        status: 200,
        role: text('role'),
        agentID: text('agentID'),
        agentName: text('agentName'),
      ),
      token: text('token'),
    );
  }
  if ((answer.status == 404 || answer.status == 403) && j['success'] == false) {
    final catchAll =
        answer.status == 404 &&
        !j.containsKey('registered') &&
        text('message').toLowerCase() == 'not found';
    if (catchAll) return (pass: TillPass.none, token: '');
    return (pass: TillPass(answered: true, status: answer.status), token: '');
  }
  return (pass: TillPass.none, token: '');
}

/// Asks the server for a pass and shows it to the database.
class TillGate implements TillAuth {
  TillGate({
    required this.fetch,
    required this.database,
    this.timeout = const Duration(seconds: 6),
    this.settle = const Duration(milliseconds: 200),
  });

  final TillTokenFetch fetch;
  final DatabaseSignIn database;

  /// How long the server, and then the database, each get. A sign-in that
  /// works today must never wait long on this.
  final Duration timeout;

  /// A short breath after the database accepts the pass, so that it has
  /// heard who is asking before the first list is asked for.
  final Duration settle;

  Future<void>? _busy;

  @override
  bool get signedIn {
    try {
      return database.signedIn;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> get settled => _busy ?? Future<void>.value();

  @override
  Future<TillPass> signIn({required Role tab, required String phone}) {
    // Marked busy before anything is awaited, so a list asked for in the
    // same breath already waits.
    final before = _busy;
    final done = Completer<void>();
    final mine = done.future;
    _busy = mine;
    return _signIn(before, tab, phone).whenComplete(() {
      if (identical(_busy, mine)) _busy = null;
      done.complete();
    });
  }

  Future<TillPass> _signIn(Future<void>? before, Role tab, String phone) async {
    try {
      if (before != null) await before; // one at a time
      TillAnswer answer;
      try {
        answer = await fetch(
          tab == Role.agent ? 'agent' : 'vendor',
          phone,
        ).timeout(timeout);
      } catch (_) {
        answer = TillAnswer.nothing;
      }
      final read = readTillAnswer(answer);
      final pass = read.pass;
      if (read.token.isEmpty) return pass;
      try {
        await database.signInWithToken(read.token).timeout(timeout);
      } catch (_) {
        // The server knew the phone but the database did not take the pass.
        // What the server said about who it is still stands.
        return pass;
      }
      if (settle > Duration.zero) await Future<void>.delayed(settle);
      return TillPass(
        answered: true,
        signedIn: true,
        status: pass.status,
        role: pass.role,
        agentID: pass.agentID,
        agentName: pass.agentName,
      );
    } catch (_) {
      return TillPass.none;
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await database.signOut().timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}

/// The Field Agent tab's sign-in, once `FieldAgentAuth/{phone}` has been read
/// ([exists], [value]).
///
/// A phone with no entry may be a dashboard admin working as a field agent.
/// Who that is comes from the server's answer. Only when the server gave no
/// answer at all (an older server, no connection) is the list of admins read
/// from the database, as the till used to do every time.
Future<Session> agentSession({
  required String phone,
  required bool exists,
  required Object? value,
  required TillPass pass,
  required Future<Object?> Function() readAdmins,
}) async {
  if (!exists) {
    ({String id, String name})? admin;
    if (pass.agentID.isNotEmpty) {
      final fallback = pass.role == 'agent' ? 'Field Agent' : 'Admin';
      admin = (
        id: pass.agentID,
        name: pass.agentName.isEmpty ? fallback : pass.agentName,
      );
    } else if (!pass.answered) {
      admin = adminAsAgent(await readAdmins(), phone);
    }
    if (admin != null) {
      return Session.agent(
        contact: phone,
        agentID: admin.id,
        agentName: admin.name,
      );
    }
    throw const AppError(notAFieldAgent);
  }
  final m = value is Map ? value : const {};
  final id = '${m['agentID'] ?? ''}';
  final name = '${m['name'] ?? ''}';
  return Session.agent(
    contact: phone,
    agentID: id.isEmpty ? phone : id,
    agentName: name.isEmpty ? 'Field Agent' : name,
  );
}

// The words the sign-in screen has always used.
const notAVendor =
    'This phone number is not registered as a vendor or attendant';
const notAFieldAgent = 'This phone number is not registered as a field agent';
const attendantNotActive =
    'This attendant account is not active. Contact the office.';

/// When the server has said plainly that a phone may not sign in, and the
/// database then refuses to be read (it answers signed-in tills only), the
/// person sees the same words as always, not a database error. Null when
/// [error] is anything else.
AppError? sameWordsAsBefore(Role tab, TillPass pass, AppError error) {
  if (!pass.refused || error.details['denied'] != true) return null;
  if (tab == Role.agent) return const AppError(notAFieldAgent);
  return AppError(pass.status == 403 ? attendantNotActive : notAVendor);
}

/// Holds every list and lookup back until a sign-in that is under way has
/// finished, so that the database is never asked a moment too early. With
/// no sign-in under way it adds nothing.
class GatedData implements DataService {
  GatedData(this._inner, this._auth);

  final DataService _inner;
  final TillAuth _auth;

  Future<T> _after<T>(Future<T> Function() run) async {
    await _auth.settled;
    return run();
  }

  Stream<T> _afterStream<T>(Stream<T> Function() open) {
    StreamSubscription<T>? sub;
    var cancelled = false;
    late final StreamController<T> out;
    out = StreamController<T>(
      onListen: () {
        _auth.settled.then((_) {
          if (cancelled) return;
          sub = open().listen(
            out.add,
            onError: out.addError,
            onDone: out.close,
          );
        });
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      // Not waited for: closing a list must never hold a logout up.
      onCancel: () {
        cancelled = true;
        unawaited(sub?.cancel());
      },
    );
    return out.stream;
  }

  @override
  Future<List<Session>> loginVendor(String phone) =>
      _after(() => _inner.loginVendor(phone));

  @override
  Future<Session> loginAgent(String phone, {TillPass pass = TillPass.none}) =>
      _after(() => _inner.loginAgent(phone, pass: pass));

  @override
  Future<List<School>> schools() => _after(_inner.schools);

  @override
  Future<void> saveSchoolPlace({
    required String schoolID,
    required String region,
    required String subRegion,
    required String district,
    GeoFix? gps,
    required String by,
  }) => _after(
    () => _inner.saveSchoolPlace(
      schoolID: schoolID,
      region: region,
      subRegion: subRegion,
      district: district,
      gps: gps,
      by: by,
    ),
  );

  @override
  Stream<List<Student>> watchStudents(String schoolID) =>
      _afterStream(() => _inner.watchStudents(schoolID));

  @override
  Future<List<Txn>> vendorTransactions(String vendorID) =>
      _after(() => _inner.vendorTransactions(vendorID));

  @override
  Stream<VendorAccount> watchVendor(String vendorID) =>
      _afterStream(() => _inner.watchVendor(vendorID));

  @override
  Future<double?> studentBalance(String studentID) =>
      _after(() => _inner.studentBalance(studentID));

  @override
  Future<void> saveFingerprint({
    required String studentID,
    required String template,
    required String schoolID,
    required String nickID,
  }) => _after(
    () => _inner.saveFingerprint(
      studentID: studentID,
      template: template,
      schoolID: schoolID,
      nickID: nickID,
    ),
  );

  @override
  Future<void> linkCard({required String studentID, required String cardUID}) =>
      _after(() => _inner.linkCard(studentID: studentID, cardUID: cardUID));

  @override
  Future<void> recordFailedScan({
    required double amount,
    required Session session,
  }) => _after(
    () => _inner.recordFailedScan(amount: amount, session: session),
  );

  /// The update notice is open to everyone and is read before anyone has
  /// typed a phone number, so it does not wait.
  @override
  Stream<UpdateInfo> watchUpdate() => _inner.watchUpdate();

  @override
  Stream<Map<String, KnownFinger>> watchAllFingerprints() =>
      _afterStream(_inner.watchAllFingerprints);

  @override
  Future<Student?> fetchStudent(String studentID) =>
      _after(() => _inner.fetchStudent(studentID));

  @override
  Future<Student> transferStudent({
    required Student student,
    required Session session,
  }) => _after(
    () => _inner.transferStudent(student: student, session: session),
  );

  @override
  Stream<List<Attendant>> watchAttendants(String vendorID) =>
      _afterStream(() => _inner.watchAttendants(vendorID));

  @override
  Future<({Attendant attendant, bool created})> addAttendant({
    required String vendorID,
    required String firstName,
    required String lastName,
    required String phone,
  }) => _after(
    () => _inner.addAttendant(
      vendorID: vendorID,
      firstName: firstName,
      lastName: lastName,
      phone: phone,
    ),
  );

  @override
  Future<Attendant> updateAttendant({
    required String vendorID,
    required String attendantID,
    required String firstName,
    required String lastName,
    required String phone,
  }) => _after(
    () => _inner.updateAttendant(
      vendorID: vendorID,
      attendantID: attendantID,
      firstName: firstName,
      lastName: lastName,
      phone: phone,
    ),
  );

  @override
  Future<void> removeAttendant({
    required String vendorID,
    required String attendantID,
  }) => _after(
    () => _inner.removeAttendant(vendorID: vendorID, attendantID: attendantID),
  );

  @override
  Future<void> tagTransaction({
    required String transactionId,
    String studentID = '',
    required Map<String, Object?> fields,
  }) => _after(
    () => _inner.tagTransaction(
      transactionId: transactionId,
      studentID: studentID,
      fields: fields,
    ),
  );
}
