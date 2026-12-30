// The till signs in to the database with a pass from the server. These tests
// run the real logic (TillGate, GatedData, agentSession, AppState) against a
// pretend server and a pretend database sign-in; nothing here is Firebase.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/core/models.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/services/services.dart';
import 'package:vault_pos/services/till_auth.dart';
import 'package:vault_pos/state/app_state.dart';

const vendorPhone = '+256772000111';
const agentPhone = '+256772000222';

TillAnswer passFor(String role, {String agentID = '', String agentName = ''}) =>
    TillAnswer(200, {
      'success': true,
      'token': 'pass-for-$role',
      'role': role,
      if (agentID.isNotEmpty) 'agentID': agentID,
      if (agentName.isNotEmpty) 'agentName': agentName,
    });

/// What an older server (no sign-in address) answers to any unknown address.
const olderServer = TillAnswer(404, {'success': false, 'message': 'Not found'});
const notRegistered = TillAnswer(404, {
  'success': false,
  'message': 'This phone number is not registered',
});
const notActive = TillAnswer(403, {
  'success': false,
  'message': 'This account is not active',
});

class FakeDatabase implements DatabaseSignIn {
  FakeDatabase({this.log});
  final List<String>? log;
  final tokens = <String>[];
  int signOuts = 0;
  bool known = false;
  Object? refuseWith;
  bool hang = false;
  bool signOutThrows = false;

  @override
  bool get signedIn => known;

  @override
  Future<void> signInWithToken(String token) async {
    if (hang) return Completer<void>().future;
    if (refuseWith != null) throw refuseWith!;
    tokens.add(token);
    known = true;
    log?.add('database signed in');
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    if (signOutThrows) throw StateError('sign-out failed');
    known = false;
    log?.add('database signed out');
  }
}

/// The sample world, noting when each thing is asked of it.
class SpyWorld extends DemoWorld {
  SpyWorld(this.log);
  final List<String> log;
  TillPass? agentPass;
  AppError? failLogin;

  @override
  Future<List<Session>> loginVendor(String phone) {
    log.add('loginVendor');
    if (failLogin != null) return Future.error(failLogin!);
    return super.loginVendor(phone);
  }

  @override
  Future<Session> loginAgent(String phone, {TillPass pass = TillPass.none}) {
    log.add('loginAgent');
    agentPass = pass;
    if (failLogin != null) return Future.error(failLogin!);
    return super.loginAgent(phone, pass: pass);
  }

  /// While this says so, the database turns the students list away, as it
  /// will turn away a till it does not know once it answers tills only.
  bool Function()? refuseStudents;

  @override
  Stream<List<Student>> watchStudents(String schoolID) {
    log.add('watchStudents');
    if (refuseStudents?.call() ?? false) {
      return Stream.error(
        StateError(
          '[firebase_database/permission-denied] Client does not have '
          'permission to access the desired data.',
        ),
      );
    }
    return super.watchStudents(schoolID);
  }

  @override
  Stream<Map<String, KnownFinger>> watchAllFingerprints() {
    log.add('watchAllFingerprints');
    return super.watchAllFingerprints();
  }

  @override
  Stream<VendorAccount> watchVendor(String vendorID) {
    log.add('watchVendor');
    return super.watchVendor(vendorID);
  }

  @override
  Future<List<School>> schools() {
    log.add('schools');
    return super.schools();
  }

  @override
  Stream<UpdateInfo> watchUpdate() {
    log.add('watchUpdate');
    return super.watchUpdate();
  }
}

Services servicesWith(
  DemoWorld world,
  TillAuth auth, {
  SessionStore? sessions,
}) => Services(
  demo: true,
  data: GatedData(world, auth),
  api: world,
  reader: world.reader,
  cards: world.cards,
  customer: DemoCustomerDisplay(),
  updater: world.updater,
  sessions: sessions ?? MemorySessionStore(),
  cache: MemoryStudentCache(),
  auth: auth,
);

TillGate gateWith(
  FutureOr<TillAnswer> Function(String tab, String phone) server,
  FakeDatabase database, {
  List<String>? log,
  Duration timeout = const Duration(seconds: 6),
}) => TillGate(
  fetch: (tab, phone) async {
    log?.add('server asked: $tab $phone');
    return server(tab, phone);
  },
  database: database,
  timeout: timeout,
  settle: Duration.zero,
);

Future<void> tick([int ms = 350]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

const savedVendor = Session.vendor(
  contact: vendorPhone,
  vendorID: 'VND001',
  vendorName: "Sarah's Canteen",
  schoolID: 'SCH001',
  schoolName: 'Greenhill Primary School',
);

void main() {
  group("reading the server's answer", () {
    test('a pass', () {
      final r = readTillAnswer(passFor('vendor'));
      expect(r.token, 'pass-for-vendor');
      expect(r.pass.answered, isTrue);
      expect(r.pass.refused, isFalse);
      expect(r.pass.role, 'vendor');
      expect(r.pass.status, 200);
    });

    test('an admin working as field agent is named', () {
      final r = readTillAnswer(
        passFor('admin', agentID: 'ADMIN-u1', agentName: 'Jane'),
      );
      expect(r.pass.role, 'admin');
      expect(r.pass.agentID, 'ADMIN-u1');
      expect(r.pass.agentName, 'Jane');
    });

    test('an older server that has no such address is "no answer"', () {
      final r = readTillAnswer(olderServer);
      expect(r.token, '');
      expect(r.pass.answered, isFalse);
      expect(r.pass.refused, isFalse);
    });

    test('"not registered" and "not active" are plain refusals', () {
      final a = readTillAnswer(notRegistered).pass;
      expect(a.answered, isTrue);
      expect(a.refused, isTrue);
      expect(a.status, 404);
      final b = readTillAnswer(notActive).pass;
      expect(b.refused, isTrue);
      expect(b.status, 403);
      // A server that marks its refusal is believed whatever its wording.
      final c = readTillAnswer(
        const TillAnswer(404, {
          'success': false,
          'message': 'Not found',
          'registered': false,
        }),
      ).pass;
      expect(c.refused, isTrue);
    });

    test('anything else is "no answer"', () {
      for (final answer in const [
        TillAnswer.nothing,
        TillAnswer(404), // an error page, not JSON
        TillAnswer(500, {'success': false, 'message': 'Internal server error'}),
        TillAnswer(502),
        TillAnswer(200, {'success': false}),
        TillAnswer(200, {'hello': 'world'}),
      ]) {
        final r = readTillAnswer(answer);
        expect(r.token, '', reason: '${answer.status}');
        expect(r.pass.answered, isFalse, reason: '${answer.status}');
      }
      // A yes with no pass in it: answered, but nothing to sign in with.
      final r = readTillAnswer(
        const TillAnswer(200, {'success': true, 'role': 'vendor'}),
      );
      expect(r.token, '');
      expect(r.pass.answered, isTrue);
    });
  });

  group('asking for a pass (TillGate)', () {
    test('a pass comes back: the database is signed in with it', () async {
      final db = FakeDatabase();
      final asked = <String>[];
      final gate = gateWith((tab, phone) {
        asked.add('$tab $phone');
        return passFor('vendor');
      }, db);
      final pass = await gate.signIn(tab: Role.vendor, phone: vendorPhone);
      expect(asked, ['vendor $vendorPhone']);
      expect(db.tokens, ['pass-for-vendor']);
      expect(pass.signedIn, isTrue);
      expect(pass.answered, isTrue);
      expect(pass.role, 'vendor');
      expect(gate.signedIn, isTrue);

      await gate.signIn(tab: Role.agent, phone: agentPhone);
      expect(asked.last, 'agent $agentPhone');
    });

    test('no pass, for any reason: not signed in, database untouched', () async {
      final cases = <String, FutureOr<TillAnswer> Function(String, String)>{
        'older server': (_, _) => olderServer,
        'not registered': (_, _) => notRegistered,
        'not active': (_, _) => notActive,
        'error page': (_, _) => const TillAnswer(502),
        'no connection': (_, _) => throw StateError('no route to host'),
        'nothing': (_, _) => TillAnswer.nothing,
      };
      for (final entry in cases.entries) {
        final db = FakeDatabase();
        final gate = gateWith(entry.value, db);
        final pass = await gate.signIn(tab: Role.vendor, phone: vendorPhone);
        expect(pass.signedIn, isFalse, reason: entry.key);
        expect(db.tokens, isEmpty, reason: entry.key);
        expect(gate.signedIn, isFalse, reason: entry.key);
      }
    });

    test('a server that never answers is not waited for', () async {
      final db = FakeDatabase();
      final gate = gateWith(
        (_, _) => Completer<TillAnswer>().future,
        db,
        timeout: const Duration(milliseconds: 80),
      );
      final clock = Stopwatch()..start();
      final pass = await gate.signIn(tab: Role.vendor, phone: vendorPhone);
      expect(clock.elapsedMilliseconds, lessThan(1500));
      expect(pass.answered, isFalse);
      expect(pass.signedIn, isFalse);
      expect(db.tokens, isEmpty);
    });

    test(
      'the database will not take the pass: not signed in, but who the '
      'server said it is still stands',
      () async {
        final db = FakeDatabase()..refuseWith = StateError('invalid token');
        final gate = gateWith(
          (_, _) => passFor('admin', agentID: 'ADMIN-u1', agentName: 'Jane'),
          db,
        );
        final pass = await gate.signIn(tab: Role.agent, phone: agentPhone);
        expect(pass.signedIn, isFalse);
        expect(pass.answered, isTrue);
        expect(pass.agentID, 'ADMIN-u1');

        final slow = FakeDatabase()..hang = true;
        final gate2 = gateWith(
          (_, _) => passFor('vendor'),
          slow,
          timeout: const Duration(milliseconds: 80),
        );
        final clock = Stopwatch()..start();
        final pass2 = await gate2.signIn(tab: Role.vendor, phone: vendorPhone);
        expect(clock.elapsedMilliseconds, lessThan(1500));
        expect(pass2.signedIn, isFalse);
      },
    );

    test('"settled" waits for a sign-in that is under way', () async {
      final db = FakeDatabase();
      final answer = Completer<TillAnswer>();
      final gate = gateWith((_, _) => answer.future, db);
      var settled = false;
      // Nothing under way: settled at once.
      await gate.settled;
      final signing = gate.signIn(tab: Role.vendor, phone: vendorPhone);
      unawaited(gate.settled.then((_) => settled = true));
      await tick(60);
      expect(settled, isFalse);
      answer.complete(passFor('vendor'));
      await signing;
      await tick(20);
      expect(settled, isTrue);
      expect(db.tokens, ['pass-for-vendor']);
      await gate.settled; // and stays so
    });

    test('signing out never throws', () async {
      final db = FakeDatabase()..signOutThrows = true;
      final gate = gateWith((_, _) => passFor('vendor'), db);
      await gate.signOut();
      expect(db.signOuts, 1);
    });
  });

  group('Field Agent tab (agentSession)', () {
    Future<Session> agent({
      required bool exists,
      Object? value,
      TillPass pass = TillPass.none,
      Object? admins,
      List<String>? reads,
    }) => agentSession(
      phone: agentPhone,
      exists: exists,
      value: value,
      pass: pass,
      readAdmins: () async {
        reads?.add('Admins');
        return admins;
      },
    );

    test('a field agent on the list signs in as before', () async {
      final reads = <String>[];
      final s = await agent(
        exists: true,
        value: {'agentID': 'AGT001', 'name': 'Brian T'},
        reads: reads,
      );
      expect(s.role, Role.agent);
      expect(s.agentID, 'AGT001');
      expect(s.agentName, 'Brian T');
      expect(s.contact, agentPhone);
      expect(reads, isEmpty);

      final bare = await agent(exists: true, value: 'yes');
      expect(bare.agentID, agentPhone);
      expect(bare.agentName, 'Field Agent');
    });

    test('an admin named by the server: the list of admins is not read', () async {
      final reads = <String>[];
      final s = await agent(
        exists: false,
        pass: const TillPass(
          answered: true,
          signedIn: true,
          status: 200,
          role: 'admin',
          agentID: 'ADMIN-u1',
          agentName: 'Jane Admin',
        ),
        admins: {
          'u1': {'role': 'super', 'phone': agentPhone, 'name': 'Jane Admin'},
        },
        reads: reads,
      );
      expect(s.agentID, 'ADMIN-u1');
      expect(s.agentName, 'Jane Admin');
      expect(reads, isEmpty);

      final unnamed = await agent(
        exists: false,
        pass: const TillPass(
          answered: true,
          status: 200,
          role: 'admin',
          agentID: 'ADMIN-u2',
        ),
      );
      expect(unnamed.agentName, 'Admin');
    });

    test('the server said no: not registered, the list of admins is not read', () async {
      final reads = <String>[];
      for (final status in [404, 403]) {
        await expectLater(
          agent(
            exists: false,
            pass: TillPass(answered: true, status: status),
            admins: {
              'u1': {'role': 'super', 'phone': agentPhone, 'name': 'Jane'},
            },
            reads: reads,
          ),
          throwsA(
            isA<AppError>().having((e) => e.message, 'message', notAFieldAgent),
          ),
        );
      }
      expect(reads, isEmpty);
    });

    test('the server gave no answer: the list of admins is read, as before', () async {
      final reads = <String>[];
      final s = await agent(
        exists: false,
        admins: {
          'u9': {'role': 'school', 'phone': agentPhone, 'name': 'Not Office'},
          'u1': {'role': 'sub', 'phone': '0772000222', 'name': 'Jane Admin'},
        },
        reads: reads,
      );
      expect(s.agentID, 'ADMIN-u1');
      expect(s.agentName, 'Jane Admin');
      expect(reads, ['Admins']);

      await expectLater(
        agent(exists: false, admins: const {}, reads: reads),
        throwsA(
          isA<AppError>().having((e) => e.message, 'message', notAFieldAgent),
        ),
      );
      expect(reads, ['Admins', 'Admins']);
    });
  });

  group('signing in at the till (AppState)', () {
    test('the database is signed in before any lookup, then all as before', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final world = SpyWorld(log);
      final app = AppState(
        servicesWith(world, gateWith((_, _) => passFor('vendor'), db, log: log)),
      );
      await app.boot();
      expect(log, isEmpty); // nothing is asked before a phone is typed
      await app.login(Role.vendor, '0772000111');
      await tick(900);
      expect(log.first, 'server asked: vendor $vendorPhone');
      expect(
        log.indexOf('database signed in'),
        lessThan(log.indexOf('loginVendor')),
      );
      expect(log.indexOf('loginVendor'), lessThan(log.indexOf('watchStudents')));
      expect(log, contains('watchAllFingerprints'));
      expect(log, contains('watchVendor'));
      expect(app.session?.vendorID, 'VND001');
      expect(app.session?.contact, vendorPhone);
      expect(app.store.ready, isTrue);
      await app.logout();
    });

    test('no pass (older server, refusal, silence): signs in exactly as before', () async {
      final plain = AppState(buildDemoServices());
      await plain.boot();
      await plain.login(Role.vendor, '0772000111');
      final expected = plain.session!.toMap();
      await plain.logout();

      final servers = <String, FutureOr<TillAnswer> Function(String, String)>{
        'older server': (_, _) => olderServer,
        'not registered': (_, _) => notRegistered,
        'not active': (_, _) => notActive,
        'no connection': (_, _) => throw StateError('offline'),
      };
      for (final entry in servers.entries) {
        final log = <String>[];
        final db = FakeDatabase(log: log);
        final app = AppState(
          servicesWith(SpyWorld(log), gateWith(entry.value, db, log: log)),
        );
        await app.boot();
        await app.login(Role.vendor, '0772000111');
        await tick(900);
        expect(app.session?.toMap(), expected, reason: entry.key);
        expect(db.tokens, isEmpty, reason: entry.key);
        expect(log, contains('watchStudents'), reason: entry.key);
        expect(app.store.ready, isTrue, reason: entry.key);
        await app.logout();
      }
    });

    test('the Field Agent tab hands the server\'s answer to the lookup', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final world = SpyWorld(log);
      final app = AppState(
        servicesWith(
          world,
          gateWith(
            (_, _) => passFor('admin', agentID: 'ADMIN-u1', agentName: 'Jane'),
            db,
            log: log,
          ),
        ),
      );
      await app.boot();
      await app.login(Role.agent, '0772000222');
      expect(log.first, 'server asked: agent $agentPhone');
      expect(
        log.indexOf('database signed in'),
        lessThan(log.indexOf('loginAgent')),
      );
      expect(world.agentPass?.signedIn, isTrue);
      expect(world.agentPass?.role, 'admin');
      expect(world.agentPass?.agentID, 'ADMIN-u1');
      expect(app.session?.role, Role.agent);
      await app.logout();
    });

    test('a lookup that fails after a pass: the database forgets the till', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final world = SpyWorld(log)..failLogin = const AppError('Record missing');
      final app = AppState(
        servicesWith(world, gateWith((_, _) => passFor('vendor'), db)),
      );
      await app.boot();
      await expectLater(
        app.login(Role.vendor, '0772000111'),
        throwsA(
          isA<AppError>().having((e) => e.message, 'message', 'Record missing'),
        ),
      );
      await tick(50);
      expect(db.signOuts, 1);
      expect(db.signedIn, isFalse);
      expect(app.session, isNull);
    });

    test('refused by the server and then by the database: the usual words', () async {
      const denied = AppError(
        'Could not read from the database. (permission-denied)',
        details: {'denied': true},
      );
      Future<String> message(TillAnswer answer, Role tab, {AppError? fail}) async {
        final world = SpyWorld([])..failLogin = fail ?? denied;
        final app = AppState(
          servicesWith(world, gateWith((_, _) => answer, FakeDatabase())),
        );
        await app.boot();
        try {
          await app.login(tab, '0772000111');
          return 'signed in';
        } on AppError catch (e) {
          return e.message;
        }
      }

      expect(await message(notRegistered, Role.vendor), notAVendor);
      expect(await message(notActive, Role.vendor), attendantNotActive);
      expect(await message(notRegistered, Role.agent), notAFieldAgent);
      expect(await message(notActive, Role.agent), notAFieldAgent);
      // An older server said nothing, so the database's own error is shown.
      expect(await message(olderServer, Role.vendor), denied.message);
      // Any other failure keeps its own words.
      expect(
        await message(
          notRegistered,
          Role.vendor,
          fail: const AppError('No connection. Check the internet and try again.'),
        ),
        'No connection. Check the internet and try again.',
      );
    });
  });

  group('a till that was left signed in (app restart)', () {
    test(
      'first start after the update: signs in silently with the saved phone; '
      'the lists wait for it, the first screen does not',
      () async {
        final log = <String>[];
        final db = FakeDatabase(log: log);
        final answer = Completer<TillAnswer>();
        final sessions = MemorySessionStore();
        await sessions.save(savedVendor);
        final app = AppState(
          servicesWith(
            SpyWorld(log),
            gateWith((_, _) => answer.future, db, log: log),
            sessions: sessions,
          ),
        );
        await app.boot();
        expect(app.booting, isFalse); // the first screen is not held back
        expect(app.session?.vendorID, 'VND001');
        await tick(400);
        expect(log, ['server asked: vendor $vendorPhone']); // no list yet

        answer.complete(passFor('vendor'));
        await tick(900);
        expect(db.tokens, ['pass-for-vendor']);
        for (final list in ['watchStudents', 'watchAllFingerprints', 'watchVendor']) {
          expect(log, contains(list));
          expect(
            log.indexOf('database signed in'),
            lessThan(log.indexOf(list)),
            reason: list,
          );
        }
        expect(app.store.ready, isTrue);
        await app.logout();
      },
    );

    test('the server gives no pass: the lists start anyway, unsigned', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final sessions = MemorySessionStore();
      await sessions.save(savedVendor);
      final app = AppState(
        servicesWith(
          SpyWorld(log),
          gateWith((_, _) => olderServer, db, log: log),
          sessions: sessions,
        ),
      );
      await app.boot();
      await tick(900);
      expect(db.tokens, isEmpty);
      expect(log, contains('watchStudents'));
      expect(app.session?.vendorID, 'VND001'); // nobody was logged out
      expect(app.store.ready, isTrue);
      await app.logout();
    });

    test('the database still knows the till: the server is not asked', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log)..known = true;
      final sessions = MemorySessionStore();
      await sessions.save(savedVendor);
      final app = AppState(
        servicesWith(
          SpyWorld(log),
          gateWith((_, _) => passFor('vendor'), db, log: log),
          sessions: sessions,
        ),
      );
      await app.boot();
      await tick(900);
      expect(log.where((l) => l.startsWith('server asked')), isEmpty);
      expect(db.tokens, isEmpty);
      expect(log, contains('watchStudents'));
      await app.logout();
    });

    test('a saved sign-in with no phone in it: carries on unsigned, nobody is logged out', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final sessions = MemorySessionStore();
      await sessions.save(
        const Session.vendor(
          contact: '',
          vendorID: 'VND001',
          vendorName: "Sarah's Canteen",
          schoolID: 'SCH001',
          schoolName: 'Greenhill Primary School',
        ),
      );
      final app = AppState(
        servicesWith(
          SpyWorld(log),
          gateWith((_, _) => passFor('vendor'), db, log: log),
          sessions: sessions,
        ),
      );
      await app.boot();
      await tick(900);
      expect(log.where((l) => l.startsWith('server asked')), isEmpty);
      expect(db.tokens, isEmpty);
      expect(app.session?.vendorID, 'VND001');
      expect(log, contains('watchStudents'));
      await app.logout();
    });

    test('a saved field agent sign-in asks on the agent tab', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final sessions = MemorySessionStore();
      await sessions.save(
        const Session.agent(
          contact: agentPhone,
          agentID: 'FA001',
          agentName: 'Peter Ochieng',
        ),
      );
      final answer = Completer<TillAnswer>();
      final world = SpyWorld(log);
      final services = servicesWith(
        world,
        gateWith((_, _) => answer.future, db, log: log),
        sessions: sessions,
      );
      final app = AppState(services);
      await app.boot();
      expect(log, ['server asked: agent $agentPhone']);
      // The agent's first screen asks for the schools: it waits too.
      final schools = services.data.schools();
      await tick(300);
      expect(log, isNot(contains('schools')));
      answer.complete(passFor('agent', agentID: 'FA001'));
      expect((await schools).length, greaterThan(0));
      expect(
        log.indexOf('database signed in'),
        lessThan(log.indexOf('schools')),
      );
      await app.logout();
    });
  });

  group('a till that started with no connection', () {
    test(
      'signs in as soon as the database turns its lists away, and asks again',
      () async {
        final log = <String>[];
        final db = FakeDatabase(log: log);
        final sessions = MemorySessionStore();
        await sessions.save(savedVendor);
        var asks = 0;
        final world = SpyWorld(log)..refuseStudents = () => !db.signedIn;
        final app = AppState(
          servicesWith(
            world,
            // nothing the first time (no connection), a pass after that
            gateWith(
              (_, _) => ++asks == 1 ? TillAnswer.nothing : passFor('vendor'),
              db,
              log: log,
            ),
            sessions: sessions,
          ),
          signInAgainAfter: Duration.zero,
        );
        await app.boot();
        await tick(1200);
        expect(asks, 2);
        expect(db.tokens, ['pass-for-vendor']);
        expect(log.where((l) => l == 'watchStudents').length, 2);
        expect(
          log.indexOf('database signed in'),
          lessThan(log.lastIndexOf('watchStudents')),
        );
        expect(app.store.syncDenied, isFalse);
        expect(app.store.lastSync, isNotNull);
        expect(app.store.ready, isTrue);
        expect(app.session?.vendorID, 'VND001'); // nobody was logged out
        await app.logout();
      },
    );

    test('still no pass: a few tries at most, never a loop', () async {
      final log = <String>[];
      final db = FakeDatabase(log: log);
      final sessions = MemorySessionStore();
      await sessions.save(savedVendor);
      var asks = 0;
      final world = SpyWorld(log)..refuseStudents = () => true;
      final app = AppState(
        servicesWith(
          world,
          gateWith((_, _) {
            asks++;
            return TillAnswer.nothing;
          }, db),
          sessions: sessions,
        ),
        signInAgainAfter: Duration.zero,
      );
      await app.boot();
      await tick(600);
      expect(asks, 2); // at start, and once when the list was turned away
      for (var i = 0; i < 12; i++) {
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        app.store.notifyListeners();
        await tick(40);
      }
      expect(asks, lessThanOrEqualTo(1 + 5));
      expect(db.tokens, isEmpty);
      expect(app.session?.vendorID, 'VND001');
      await app.logout();
    });

    test('tries are kept well apart', () async {
      final db = FakeDatabase();
      final sessions = MemorySessionStore();
      await sessions.save(savedVendor);
      var asks = 0;
      final app = AppState(
        servicesWith(
          SpyWorld([])..refuseStudents = () => true,
          gateWith((_, _) {
            asks++;
            return TillAnswer.nothing;
          }, db),
          sessions: sessions,
        ),
      ); // the usual 30 seconds between tries
      await app.boot();
      await tick(600);
      for (var i = 0; i < 6; i++) {
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        app.store.notifyListeners();
        await tick(40);
      }
      expect(asks, 2);
      await app.logout();
    });

    test('a till the database knows but still turns away does not ask again', () async {
      final db = FakeDatabase()..known = true;
      final sessions = MemorySessionStore();
      await sessions.save(savedVendor);
      var asks = 0;
      final app = AppState(
        servicesWith(
          SpyWorld([])..refuseStudents = () => true,
          gateWith((_, _) {
            asks++;
            return passFor('vendor');
          }, db),
          sessions: sessions,
        ),
        signInAgainAfter: Duration.zero,
      );
      await app.boot();
      await tick(600);
      expect(asks, 0);
      expect(app.store.syncDenied, isTrue);
      await app.logout();
    });
  });

  group('logging out', () {
    test('the database forgets the till', () async {
      final db = FakeDatabase();
      final app = AppState(
        servicesWith(SpyWorld([]), gateWith((_, _) => passFor('vendor'), db)),
      );
      await app.boot();
      await app.login(Role.vendor, '0772000111');
      expect(db.signedIn, isTrue);
      await app.logout();
      expect(db.signOuts, 1);
      expect(db.signedIn, isFalse);
      expect(app.session, isNull);
    });

    test('a sign-out that fails never holds logging out up', () async {
      final db = FakeDatabase()..signOutThrows = true;
      final app = AppState(
        servicesWith(SpyWorld([]), gateWith((_, _) => passFor('vendor'), db)),
      );
      await app.boot();
      await app.login(Role.vendor, '0772000111');
      var step = 'start';
      await app.logout().then((_) => step = 'done').timeout(
        const Duration(seconds: 5),
        onTimeout: () => step = 'HUNG',
      );
      expect(step, 'done');
      expect(app.session, isNull);
    });
  });

  group('the preview and the tests have nothing to sign in to', () {
    test('NoTillAuth does nothing, and the sample services use it', () async {
      final services = buildDemoServices();
      expect(services.auth, isA<NoTillAuth>());
      expect(services.auth.signedIn, isFalse);
      await services.auth.settled;
      final pass = await services.auth.signIn(
        tab: Role.vendor,
        phone: vendorPhone,
      );
      expect(pass.answered, isFalse);
      expect(pass.signedIn, isFalse);
      await services.auth.signOut();
    });
  });

  group('lists behind the gate (GatedData)', () {
    test('a list closed while it was still waiting never opens', () async {
      final log = <String>[];
      final answer = Completer<TillAnswer>();
      final gate = gateWith((_, _) => answer.future, FakeDatabase());
      final data = GatedData(SpyWorld(log), gate);
      unawaited(gate.signIn(tab: Role.vendor, phone: vendorPhone));
      final sub = data.watchStudents('SCH001').listen((_) {});
      await tick(50);
      await sub.cancel();
      answer.complete(passFor('vendor'));
      await tick(100);
      expect(log, isNot(contains('watchStudents')));
    });

    test('with no sign-in under way a list opens at once and passes everything on', () async {
      final log = <String>[];
      final data = GatedData(SpyWorld(log), const NoTillAuth());
      final students = await data.watchStudents('SCH001').first;
      expect(students, isNotEmpty);
      expect(log, ['watchStudents']);
      // The update notice is never held back.
      final gate = gateWith(
        (_, _) => Completer<TillAnswer>().future,
        FakeDatabase(),
      );
      unawaited(gate.signIn(tab: Role.vendor, phone: vendorPhone));
      final heldLog = <String>[];
      final held = GatedData(SpyWorld(heldLog), gate);
      final sub = held.watchUpdate().listen((_) {});
      final waiting = held.watchStudents('SCH001').listen((_) {});
      await tick(100);
      expect(heldLog, ['watchUpdate']); // opened at once; the students wait
      await sub.cancel();
      await waiting.cancel();
    });
  });
}
