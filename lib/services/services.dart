// The contracts every screen talks to. There are two sets of implementations:
//
//   live_*   the real thing, on the Android till: Firebase, the School Vault
//            backend, the ZKTeco reader, the card reader, a second screen.
//   demo     sample data and a pretend reader, so the app can be opened on a
//            PC. Nothing in the demo can reach real accounts.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';

// ─── Data (Firebase) ─────────────────────────────────────────────────────────

abstract class DataService {
  /// Every till this phone may work: the vendor's own account, and each
  /// vendor an attendant with this phone works for (in any school). Throws
  /// [AppError] when the phone is neither.
  Future<List<Session>> loginVendor(String phone);

  /// [pass] is what the server said when the till asked to sign in (see
  /// [TillAuth]). It names a dashboard admin working as a field agent, so
  /// the list of admins need not be read.
  Future<Session> loginAgent(String phone, {TillPass pass = TillPass.none});
  Future<List<School>> schools();

  /// A field agent's visit: the school's region, sub-region and district,
  /// and where it is on the map when [gps] is given. Saved in the same shape
  /// as the portal's school form, so the school shows on the portal's map.
  Future<void> saveSchoolPlace({
    required String schoolID,
    required String region,
    required String subRegion,
    required String district,
    GeoFix? gps,
    required String by,
  });

  /// The school's students, sent once now and again each time anything about
  /// them changes (a balance, a new fingerprint, a new card).
  Stream<List<Student>> watchStudents(String schoolID);

  Future<List<Txn>> vendorTransactions(String vendorID);
  Stream<VendorAccount> watchVendor(String vendorID);

  /// The student's balance right now, or null if it could not be read.
  Future<double?> studentBalance(String studentID);

  Future<void> saveFingerprint({
    required String studentID,
    required String template,
    required String schoolID,
    required String nickID,
  });

  /// Ties a card to a student. Throws [AppError] when the card already belongs
  /// to somebody else.
  Future<void> linkCard({required String studentID, required String cardUID});

  /// Notes a finger that matched nobody, as the old app did.
  Future<void> recordFailedScan({
    required double amount,
    required Session session,
  });

  Stream<UpdateInfo> watchUpdate();

  /// Every enrolled fingerprint in the system, by student, with the school
  /// the student was enrolled at. Sent now and again whenever one changes.
  Stream<Map<String, KnownFinger>> watchAllFingerprints();

  /// One student's record (without history), or null if there is none.
  Future<Student?> fetchStudent(String studentID);

  /// Moves a student to the school of this till: new school, a new card
  /// number at this school, the old school kept in their history, class left
  /// for the office to set. Returns the student as they are now.
  Future<Student> transferStudent({
    required Student student,
    required Session session,
  });

  /// The attendants who work this vendor's till, kept up to date.
  Stream<List<Attendant>> watchAttendants(String vendorID);

  /// Lets a person work this vendor's till. A phone that already belongs to
  /// an attendant (of another vendor, even another school) is linked as it
  /// is; otherwise a new attendant is made. Returns the attendant, and
  /// whether they were new.
  Future<({Attendant attendant, bool created})> addAttendant({
    required String vendorID,
    required String firstName,
    required String lastName,
    required String phone,
  });

  /// Changes an attendant's name or phone, for one of this vendor's own
  /// attendants. A new phone becomes their sign-in and the old one stops
  /// working. Refuses a phone that belongs to another attendant, or the
  /// vendor's own.
  Future<Attendant> updateAttendant({
    required String vendorID,
    required String attendantID,
    required String firstName,
    required String lastName,
    required String phone,
  });

  /// Stops this attendant working this vendor's till. Their record and their
  /// other vendors are left alone.
  Future<void> removeAttendant({
    required String vendorID,
    required String attendantID,
  });

  /// Adds fields to a sale or withdrawal record. Used only when the server
  /// is too old to record the attendant or the visitor mark itself.
  Future<void> tagTransaction({
    required String transactionId,
    String studentID = '',
    required Map<String, Object?> fields,
  });
}

// ─── Signing the till in to the database ─────────────────────────────────────
// The person at the till still types only their phone number. Behind that, the
// till asks the server for a pass and shows it to the database, so the
// database knows it is talking to a till and not to a stranger. A server that
// does not give passes yet, or no connection, changes nothing: the till
// carries on as it always did.

/// What came of asking the server to sign this till in to the database.
class TillPass {
  /// The server knows the sign-in address and answered, yes or no. False for
  /// an older server, no connection, or an answer that came too late.
  final bool answered;

  /// The database now knows this till.
  final bool signedIn;

  /// The server's answer: 200 a pass, 404 not registered, 403 not active,
  /// 0 when there was none.
  final int status;

  /// "vendor", "attendant", "agent" or "admin"; '' when no pass was given.
  final String role;

  /// On the Field Agent tab, who the phone belongs to: a field agent, or a
  /// dashboard admin working as one ("ADMIN-" and their id).
  final String agentID;
  final String agentName;

  const TillPass({
    this.answered = false,
    this.signedIn = false,
    this.status = 0,
    this.role = '',
    this.agentID = '',
    this.agentName = '',
  });

  /// Nothing was asked, or nothing came back.
  static const none = TillPass();

  /// The server said plainly that this phone may not sign in on that tab.
  bool get refused => answered && (status == 404 || status == 403);
}

abstract class TillAuth {
  /// True when the database already knows this till (it remembers across
  /// restarts by itself).
  bool get signedIn;

  /// Completes when no sign-in is under way. The lists wait for this, so a
  /// list is never asked for a moment before the database has heard who is
  /// asking.
  Future<void> get settled;

  /// Asks the server for a pass for this phone and signs in with it. Never
  /// throws and never takes long: whatever goes wrong, the answer is simply
  /// "not signed in" and the till carries on.
  Future<TillPass> signIn({required Role tab, required String phone});

  /// Never throws.
  Future<void> signOut();
}

/// For the PC preview and for tests: there is nothing to sign in to.
class NoTillAuth implements TillAuth {
  const NoTillAuth();
  @override
  bool get signedIn => false;
  @override
  Future<void> get settled => Future<void>.value();
  @override
  Future<TillPass> signIn({required Role tab, required String phone}) async =>
      TillPass.none;
  @override
  Future<void> signOut() async {}
}

// ─── Backend (School Vault API) ──────────────────────────────────────────────

enum RequestState {
  /// The server never received it. Nothing was moved.
  unknown,

  /// Still being worked on.
  processing,

  /// Finished; the saved answer is attached.
  done,

  /// The server cannot say: it is an older server without this check, or the
  /// request stopped half-way. A person has to look.
  cannotTell,
}

class RequestStatus {
  final RequestState state;
  final int code;
  final Map<String, dynamic> result;
  const RequestStatus(this.state, {this.code = 0, this.result = const {}});
}

abstract class BackendApi {
  Future<ChargePreview> charge(String txnType, double amount);

  /// [attendantID] is '' when the vendor is selling; otherwise the server
  /// checks the attendant works for this vendor and records them on the sale.
  Future<PurchaseResult> purchase({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  });

  Future<WithdrawResult> withdraw({
    required String vendorID,
    required double amount,
    required String note,
    required String requestId,
    String attendantID = '',
  });

  /// A student hands the vendor cash: their account goes up and the vendor's
  /// balance goes down by the same amount. No charge.
  Future<PurchaseResult> cashDeposit({
    required String studentID,
    required String vendorID,
    required double amount,
    required String ref,
    required String requestId,
    String attendantID = '',
  });

  /// A student takes cash from the vendor, by fingerprint only: their
  /// account goes down and the vendor's balance goes up. No charge.
  Future<PurchaseResult> cashWithdraw({
    required String studentID,
    required String vendorID,
    required double amount,
    required String requestId,
    String attendantID = '',
  });

  /// Finds the student a card belongs to when the card is not known locally
  /// (for example a visitor from another school). Null when nobody has it.
  Future<Student?> cardLookup(String cardKey);

  /// What became of a purchase or withdrawal sent earlier with this id.
  Future<RequestStatus> requestStatus(String scope, String requestId);
}

// ─── Fingerprint reader ──────────────────────────────────────────────────────

enum ReaderStatus { disconnected, connecting, connected, denied }

sealed class ReaderEvent {
  const ReaderEvent();
}

class FingerMatched extends ReaderEvent {
  final String studentID;
  final int score;
  const FingerMatched(this.studentID, this.score);
}

class FingerUnknown extends ReaderEvent {
  const FingerUnknown();
}

/// The reader saw a finger but could not make it out. Not a fault: ask the
/// student to press again.
class PoorScan extends ReaderEvent {
  const PoorScan();
}

class EnrollProgress extends ReaderEvent {
  final int remaining;
  const EnrollProgress(this.remaining);
}

class EnrollDuplicate extends ReaderEvent {
  final String existingStudentID;
  const EnrollDuplicate(this.existingStudentID);
}

class EnrollWrongFinger extends ReaderEvent {
  const EnrollWrongFinger();
}

class EnrollDone extends ReaderEvent {
  final String template;
  const EnrollDone(this.template);
}

class EnrollFailed extends ReaderEvent {
  final String message;
  const EnrollFailed(this.message);
}

abstract class FingerReader {
  ValueListenable<ReaderStatus> get status;
  Stream<ReaderEvent> get events;

  /// Looks for the reader and asks for permission to use it.
  Future<void> start();

  /// Replaces everything the reader matches against.
  Future<void> setTemplates(Map<String, String> templatesByStudent);
  Future<void> upsertTemplate(String studentID, String template);
  Future<void> removeTemplate(String studentID);

  /// The next three scans belong to this student.
  Future<void> startEnroll(String studentID);
  Future<void> cancelEnroll();
}

// ─── Card reader ─────────────────────────────────────────────────────────────

abstract class CardReader {
  /// True when the device has a built-in card reader that is switched on.
  ValueListenable<bool> get available;

  /// The value read off each card that is tapped.
  Stream<String> get taps;
  Future<void> start();
}

// ─── The screen facing the student ───────────────────────────────────────────

enum CustomerPhase { idle, pay, confirm, processing, paid, failed }

class CustomerView {
  final CustomerPhase phase;

  /// A payment, or cash going on to / off the student's account.
  final SaleKind kind;
  final String vendorName;
  final String schoolName;
  final String studentName;
  final double amount;
  final double charge;

  /// Null when the balance is not known.
  final double? balance;
  final String message;

  /// The till is a bursar's, so the wording says "bursar", not "vendor".
  final bool bursar;

  const CustomerView({
    this.phase = CustomerPhase.idle,
    this.kind = SaleKind.sale,
    this.vendorName = '',
    this.schoolName = '',
    this.studentName = '',
    this.amount = 0,
    this.charge = 0,
    this.balance,
    this.message = '',
    this.bursar = false,
  });

  double get total => amount + charge;

  Map<String, Object?> toMap() => {
    'phase': phase.name,
    'kind': kind.name,
    'vendorName': vendorName,
    'schoolName': schoolName,
    'studentName': studentName,
    'amount': amount,
    'charge': charge,
    'balance': balance,
    'message': message,
    'bursar': bursar,
  };

  factory CustomerView.fromMap(Map<Object?, Object?> m) => CustomerView(
    phase: CustomerPhase.values.firstWhere(
      (p) => p.name == m['phase'],
      orElse: () => CustomerPhase.idle,
    ),
    kind: SaleKind.values.firstWhere(
      (k) => k.name == m['kind'],
      orElse: () => SaleKind.sale,
    ),
    vendorName: '${m['vendorName'] ?? ''}',
    schoolName: '${m['schoolName'] ?? ''}',
    studentName: '${m['studentName'] ?? ''}',
    amount: (m['amount'] as num?)?.toDouble() ?? 0,
    charge: (m['charge'] as num?)?.toDouble() ?? 0,
    balance: (m['balance'] as num?)?.toDouble(),
    message: '${m['message'] ?? ''}',
    bursar: m['bursar'] == true,
  );
}

abstract class CustomerDisplay {
  /// True when the device has a second physical screen and it is showing.
  ValueListenable<bool> get secondScreen;

  /// What the student is being shown right now.
  ValueListenable<CustomerView> get view;
  Future<void> start();
  void show(CustomerView view);
}

// ─── App updates ─────────────────────────────────────────────────────────────

enum UpdateStage { none, available, downloading, ready, failed }

class UpdateState {
  final UpdateStage stage;
  final UpdateInfo info;

  /// True when this build is older than the office allows. The app then asks
  /// for the update before anything else.
  final bool required;
  final double progress;
  final String error;

  const UpdateState({
    this.stage = UpdateStage.none,
    this.info = const UpdateInfo(),
    this.required = false,
    this.progress = 0,
    this.error = '',
  });

  UpdateState copyWith({UpdateStage? stage, double? progress, String? error}) =>
      UpdateState(
        stage: stage ?? this.stage,
        info: info,
        required: required,
        progress: progress ?? this.progress,
        error: error ?? this.error,
      );
}

abstract class AppUpdater {
  String get installedVersion;
  ValueListenable<UpdateState> get state;
  Future<void> start();

  /// Downloads the new build and opens the installer.
  Future<void> downloadAndInstall();

  /// Opens the download link in the browser instead.
  Future<void> openLink();
}

// ─── Session, kept across restarts ───────────────────────────────────────────

abstract class SessionStore {
  Future<Session?> load();
  Future<void> save(Session session);
  Future<void> clear();
}

/// Where the school's students are kept on the device between starts.
abstract class StudentCache {
  Future<List<Student>?> read(String schoolID);
  Future<void> write(String schoolID, List<Student> students);
  Future<void> clear();
}

// ─── Where the device is ─────────────────────────────────────────────────────

/// The device's position right now. Throws [AppError] with a plain message
/// when location is off, refused, or no fix comes in time.
abstract class LocationService {
  Future<GeoFix> current();
}

/// For builds and tests that have no way to find the device.
class NoLocation implements LocationService {
  const NoLocation();
  @override
  Future<GeoFix> current() async =>
      throw const AppError('Location is not available on this device');
}

// ─── Everything, bundled ─────────────────────────────────────────────────────

class Services {
  final bool demo;
  final DataService data;
  final BackendApi api;
  final FingerReader reader;
  final CardReader cards;
  final CustomerDisplay customer;
  final AppUpdater updater;
  final SessionStore sessions;
  final StudentCache cache;
  final LocationService location;
  final TillAuth auth;

  const Services({
    required this.demo,
    required this.data,
    required this.api,
    required this.reader,
    required this.cards,
    required this.customer,
    required this.updater,
    required this.sessions,
    required this.cache,
    this.location = const NoLocation(),
    this.auth = const NoTillAuth(),
  });
}
