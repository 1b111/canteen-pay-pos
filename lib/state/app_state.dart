import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../services/services.dart';
import '../services/till_auth.dart';

/// What was read off a card, turned into something we can look up.
class CardRead {
  /// Set when the card itself names the student ("schoolcard.comSVT00001").
  final String? studentID;

  /// The key the card is filed under in the database.
  final String key;
  const CardRead({this.studentID, required this.key});

  static CardRead parse(String raw) {
    final value = raw.trim();
    final named = RegExp(
      r'schoolcard[.\-]com([A-Za-z0-9]+)',
      caseSensitive: false,
    ).firstMatch(value);
    if (named != null) {
      return CardRead(studentID: named[1], key: 'schoolcard-com${named[1]}');
    }
    return CardRead(
      key: value.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase(),
    );
  }
}

/// The school's students, held on the device.
///
/// Opens from the copy saved on the device, so the till can match fingers the
/// moment it starts, then keeps itself up to date in the background.
class StudentStore extends ChangeNotifier {
  StudentStore(this._s);

  final Services _s;

  String schoolID = '';
  List<Student> _students = const [];
  Map<String, Student> _byId = const {};
  Map<String, Student> _byCard = const {};

  /// The templates the reader currently holds.
  Map<String, String> _inReader = {};
  bool _readerPrimed = false;

  /// Enrolled fingers of students who are not on this school's list, so a
  /// visitor or a student who has just moved here can still be recognised.
  /// They sit in the reader beside this school's, but a match on one of them
  /// is only accepted with a stricter score (see SaleController).
  Map<String, KnownFinger> _others = const {};

  StreamSubscription<List<Student>>? _sub;
  StreamSubscription<Map<String, KnownFinger>>? _othersSub;
  Timer? _saveTimer;

  /// When fresh data last arrived from the server. Null until it has.
  DateTime? lastSync;

  /// True once there is something to work with (saved copy or fresh data).
  bool ready = false;
  bool syncFailed = false;

  /// The database refused the list because it does not know who is asking.
  bool syncDenied = false;

  List<Student> get students => _students;
  int get enrolledCount => _students.where((s) => s.enrolled).length;
  bool get usingSavedCopy => ready && lastSync == null;

  /// True when this finger belongs to a student enrolled at another school.
  bool isOtherSchool(String studentID) =>
      !_byId.containsKey(studentID) && _others.containsKey(studentID);

  Future<void> open(String id) async {
    if (id.isEmpty || (schoolID == id && _sub != null)) return;
    await close();
    schoolID = id;

    final saved = await _s.cache.read(id);
    if (schoolID != id) return;
    if (saved != null && saved.isNotEmpty) _apply(saved);
    _listen(id);
  }

  void _listen(String id) {
    _sub = _s.data
        .watchStudents(id)
        .listen(
          (list) {
            lastSync = DateTime.now();
            syncFailed = false;
            syncDenied = false;
            _apply(list);
            // Many small changes in a row (a busy break time) become one save.
            _saveTimer?.cancel();
            _saveTimer = Timer(const Duration(seconds: 3), () {
              _s.cache.write(id, _students).catchError((Object _) {});
            });
          },
          onError: (Object e) {
            syncFailed = true;
            syncDenied = '$e'.toLowerCase().contains('permission');
            notifyListeners();
          },
        );

    _othersSub = _s.data.watchAllFingerprints().listen((all) {
      _others = all;
      if (ready) _syncReader();
    }, onError: (Object _) {});
  }

  /// Asks the database for the lists again, keeping everything on screen and
  /// in the reader as it is. For a till that has only now been able to sign
  /// in to the database.
  void listenAgain() {
    final id = schoolID;
    if (id.isEmpty) return;
    unawaited(_sub?.cancel());
    unawaited(_othersSub?.cancel());
    syncDenied = false;
    _listen(id);
  }

  Future<void> close() async {
    _saveTimer?.cancel();
    // Not awaited: some streams only finish closing when their next event
    // arrives, and logging out must never wait on that.
    final old = _sub;
    _sub = null;
    unawaited(old?.cancel());
    final oldOthers = _othersSub;
    _othersSub = null;
    unawaited(oldOthers?.cancel());
    _others = const {};
    schoolID = '';
    _students = const [];
    _byId = const {};
    _byCard = const {};
    lastSync = null;
    ready = false;
    syncFailed = false;
    syncDenied = false;
    // Another school's fingerprints must never linger in the reader.
    resetReader();
  }

  void _apply(List<Student> list) {
    _students = list;
    _byId = {for (final s in list) s.id: s};
    _byCard = {
      for (final s in list)
        if (s.hasCard) s.cardUID.toUpperCase(): s,
    };
    ready = true;
    _syncReader();
    notifyListeners();
  }

  /// Sends the reader only what changed since last time.
  void _syncReader() {
    final next = {
      for (final e in _others.entries) e.key: e.value.template,
      // This school's own copy wins over the shared list.
      for (final s in _students)
        if (s.enrolled) s.id: s.template,
    };
    if (!_readerPrimed) {
      _readerPrimed = true;
      _s.reader.setTemplates(next);
    } else {
      for (final id in _inReader.keys) {
        if (!next.containsKey(id)) _s.reader.removeTemplate(id);
      }
      next.forEach((id, template) {
        if (_inReader[id] != template) _s.reader.upsertTemplate(id, template);
      });
    }
    _inReader = next;
  }

  /// Forgets what the reader holds, so the next list is sent in full.
  void resetReader() {
    _readerPrimed = false;
    _inReader = {};
  }

  /// Puts a student's saved fingerprint back after an enrolment was abandoned.
  void restoreTemplate(String studentID) {
    final template = _inReader[studentID];
    if (template != null) _s.reader.upsertTemplate(studentID, template);
  }

  Student? byId(String id) => _byId[id];

  /// The short number printed on the card. "7" and "0007" find the same card.
  Student? byCardNumber(String input) {
    if (input.isEmpty) return null;
    final n = int.tryParse(input);
    final padded = input.length < 4 && n != null
        ? n.toString().padLeft(4, '0')
        : input;
    for (final s in _students) {
      if (s.nickID.isEmpty) continue;
      if (s.nickID == input || s.nickID == padded) return s;
    }
    return null;
  }

  Student? byCard(CardRead card) {
    final id = card.studentID;
    if (id != null) return _byId[id];
    return _byCard[card.key];
  }

  /// Shows the new balance straight away, without waiting for the next sync.
  void applyBalance(String studentID, double balance) {
    final current = _byId[studentID];
    if (current == null) return;
    final updated = current.copyWith(balance: balance);
    _students = [for (final s in _students) s.id == studentID ? updated : s];
    _byId = {..._byId, studentID: updated};
    if (updated.hasCard) {
      _byCard = {..._byCard, updated.cardUID.toUpperCase(): updated};
    }
    notifyListeners();
  }

  /// "17:42" once fresh data has arrived, "saved copy" until then.
  String get syncShort {
    final t = lastSync;
    return t == null ? 'saved copy' : clock(t);
  }
}

/// Who is signed in, and the pieces that live as long as the app does.
class AppState extends ChangeNotifier {
  AppState(this.services, {this.signInAgainAfter = const Duration(seconds: 30)})
    : store = StudentStore(services) {
    store.addListener(_listsChanged);
  }

  final Services services;
  final StudentStore store;

  /// The least time between two tries of [_listsChanged].
  final Duration signInAgainAfter;

  Session? session;
  bool booting = true;
  StreamSubscription<VendorAccount>? _kindSub;

  bool _signingInAgain = false;
  int _signInAgainTries = 0;
  DateTime? _signInAgainAt;

  /// A till that could not sign in to the database when it started (no
  /// connection at that moment) has its lists turned away once the database
  /// answers signed-in tills only. That refusal means the database can be
  /// reached now, so the till signs in and asks for the lists again. A few
  /// tries at most, well apart; while the database answers everybody this
  /// never happens at all.
  void _listsChanged() {
    final s = session;
    if (s == null || !store.syncDenied || _signingInAgain) return;
    if (s.contact.isEmpty || services.auth.signedIn) return;
    if (_signInAgainTries >= 5) return;
    final last = _signInAgainAt;
    final now = DateTime.now();
    if (last != null && now.difference(last) < signInAgainAfter) return;
    _signingInAgain = true;
    _signInAgainTries++;
    _signInAgainAt = now;
    unawaited(() async {
      try {
        final pass = await services.auth.signIn(tab: s.role, phone: s.contact);
        final current = session;
        if (current == null || current.contact != s.contact) {
          // Logged out in the meantime: nobody is at the till.
          if (pass.signedIn && current == null) {
            unawaited(services.auth.signOut());
          }
          return;
        }
        if (!pass.signedIn) return;
        store.listenAgain();
        if (current.isVendor) {
          unawaited(_kindSub?.cancel());
          _followKind(current.vendorID);
        }
      } finally {
        _signingInAgain = false;
      }
    }());
  }

  Future<void> boot() async {
    session = await services.sessions.load();
    // None of these may hold the first screen back.
    unawaited(services.reader.start());
    unawaited(services.cards.start());
    unawaited(services.customer.start());
    unawaited(services.updater.start());
    // A till that was left signed in is signed in to the database again, in
    // case the database has forgotten it (or never knew it: the first start
    // after this version was installed). Not waited for here, so the first
    // screen and the saved copy of the students come up as fast as ever; the
    // lists themselves wait for it before they ask the database (GatedData).
    final saved = session;
    if (saved != null && saved.contact.isNotEmpty && !services.auth.signedIn) {
      unawaited(services.auth.signIn(tab: saved.role, phone: saved.contact));
    }
    _afterSignIn();
    booting = false;
    notifyListeners();
  }

  void _afterSignIn() {
    final s = session;
    unawaited(_kindSub?.cancel());
    _kindSub = null;
    if (s != null && s.isVendor) {
      unawaited(store.open(s.schoolID));
      services.customer.show(
        CustomerView(
          vendorName: s.vendorName,
          schoolName: s.schoolName,
          bursar: s.isBursar,
        ),
      );
      _followKind(s.vendorID);
    } else {
      services.customer.show(const CustomerView());
    }
  }

  /// The office decides whether an account is a vendor's or a bursar's, and
  /// can change it. The till follows without anyone signing in again (this
  /// also covers a sign-in saved by an older version of the app).
  void _followKind(String vendorID) {
    _kindSub = services.data.watchVendor(vendorID).listen((account) {
      final kind = account.kind;
      final now = session;
      if (kind == null || now == null) return;
      if (now.vendorID != vendorID || now.kind == kind) return;
      final next = now.withKind(kind);
      session = next;
      unawaited(services.sessions.save(next).catchError((Object _) {}));
      services.customer.show(
        CustomerView(
          vendorName: next.vendorName,
          schoolName: next.schoolName,
          bursar: next.isBursar,
        ),
      );
      notifyListeners();
    }, onError: (Object _) {});
  }

  /// Signs in. Returns the tills to choose from when this phone works more
  /// than one (an attendant for several vendors), or null once signed in.
  Future<List<Session>?> login(Role role, String rawPhone) async {
    final phone = normalizeUg(rawPhone);
    if (phone.length < 8) {
      throw const AppError('Enter your phone number');
    }
    // First the till itself signs in to the database, with a pass from the
    // server. Whatever comes of that, the lookups below run as they always
    // have; with no pass the till is simply not signed in, as before.
    final pass = await services.auth.signIn(tab: role, phone: phone);
    try {
      if (role == Role.agent) {
        await signInAs(await services.data.loginAgent(phone, pass: pass));
        return null;
      }
      final options = await services.data.loginVendor(phone);
      if (options.length == 1) {
        await signInAs(options.single);
        return null;
      }
      return options;
    } on AppError catch (e) {
      // Nobody was signed in: the database forgets the till again.
      if (pass.signedIn) unawaited(services.auth.signOut());
      final same = sameWordsAsBefore(role, pass, e);
      if (same != null) throw same;
      rethrow;
    }
  }

  /// Finishes signing in with one of the tills [login] offered.
  Future<void> signInAs(Session chosen) async {
    await services.sessions.save(chosen);
    _signInAgainTries = 0;
    _signInAgainAt = null;
    session = chosen;
    _afterSignIn();
    notifyListeners();
  }

  Future<void> logout() async {
    unawaited(_kindSub?.cancel());
    _kindSub = null;
    await services.sessions.clear();
    await store.close();
    store.resetReader();
    unawaited(services.reader.setTemplates(const {}));
    await services.cache.clear();
    // The database forgets this till as well (never throws, never long).
    await services.auth.signOut();
    session = null;
    services.customer.show(const CustomerView());
    notifyListeners();
  }
}
