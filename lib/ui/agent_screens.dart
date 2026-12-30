import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../services/services.dart';
import '../state/app_state.dart';
import 'school_details_screen.dart';
import 'theme.dart';
import 'widgets.dart';

TextStyle get _barTitle =>
    TextStyle(color: C.text, fontSize: 16, fontWeight: FontWeight.w700);

/// Field agent, step 1: SELECT SCHOOL. As before.
class SchoolsScreen extends StatefulWidget {
  const SchoolsScreen({super.key, required this.app});
  final AppState app;

  @override
  State<SchoolsScreen> createState() => _SchoolsScreenState();
}

class _SchoolsScreenState extends State<SchoolsScreen> {
  List<School>? _schools;
  String _error = '';
  final _search = TextEditingController();
  String _query = '';

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Schools whose name, district or ID holds what was typed. Names that
  /// start with it come first, so a few letters are enough among thousands.
  List<School> _matching(List<School> all) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    final first = <School>[], rest = <School>[];
    for (final s in all) {
      final name = s.name.toLowerCase();
      if (name.startsWith(q)) {
        first.add(s);
      } else if (name.contains(q) ||
          s.placeLabel.toLowerCase().contains(q) ||
          s.id.toLowerCase() == q) {
        rest.add(s);
      }
    }
    return first..addAll(rest);
  }

  Future<void> _load() async {
    try {
      final list = await app.services.data.schools();
      if (mounted) setState(() => _schools = list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _schools = const [];
          _error = 'Error: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final schools = _schools;
    final shown = schools == null ? const <School>[] : _matching(schools);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PosTopBar(
              children: [
                Expanded(
                  child: Text(
                    'SELECT SCHOOL',
                    style: TextStyle(
                      color: C.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const ThemeToggle(),
                const SizedBox(width: 8),
                Text(
                  app.session!.agentName,
                  style: TextStyle(color: C.text2, fontSize: 13),
                ),
                const SizedBox(width: 16),
                PosButton.text(
                  'Logout',
                  onTap: app.logout,
                  textColor: C.red,
                  height: 40,
                ),
              ],
            ),
            UpdateBanner(updater: app.services.updater),
            Padding(
              padding: EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  "Pick the school you're enrolling fingerprints for",
                  style: TextStyle(color: C.text2, fontSize: 13),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(color: C.text, fontSize: 16),
                decoration: const InputDecoration(
                  labelText: 'Search by school name or district',
                ),
              ),
            ),
            Expanded(
              child: schools == null
                  ? const Center(child: CircularProgressIndicator())
                  : schools.isEmpty
                  ? Center(
                      child: Text(
                        _error.isEmpty ? 'No schools found' : _error,
                        style: TextStyle(color: C.text2, fontSize: 14),
                      ),
                    )
                  : shown.isEmpty
                  ? Center(
                      child: Text(
                        'No matches',
                        style: TextStyle(color: C.text2, fontSize: 14),
                      ),
                    )
                  // Rows are built only as they scroll into view, so a list
                  // of thousands of schools opens and filters at once.
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: shown.length,
                      itemBuilder: (_, i) => _item(shown[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// A school with no location yet opens on its details, location first.
  Future<void> _open(School school) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => school.hasLocation
            ? StudentsScreen(app: app, school: school)
            : SchoolDetailsScreen(app: app, school: school, firstVisit: true),
      ),
    );
    if (mounted) _load();
  }

  Widget _item(School school) {
    final n = school.studentCount;
    return PosCard(
      onTap: () => _open(school),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  school.name,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  school.placeLabel,
                  style: TextStyle(color: C.text2, fontSize: 13),
                ),
              ],
            ),
          ),
          if (!school.hasLocation) ...[
            Container(
              color: C.amber.withValues(alpha: 0.2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                'NO LOCATION',
                style: TextStyle(
                  color: C.amber,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.55,
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Text(
            '$n ${n == 1 ? 'student' : 'students'}',
            style: TextStyle(
              color: C.accent,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Text('›', style: TextStyle(color: C.text2, fontSize: 22)),
        ],
      ),
    );
  }
}

/// Field agent, step 2: the school's students. As before.
class StudentsScreen extends StatefulWidget {
  const StudentsScreen({super.key, required this.app, required this.school});
  final AppState app;
  final School school;

  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  final _search = TextEditingController();
  String _query = '';
  late School _school = widget.school;

  AppState get app => widget.app;

  Future<void> _details() async {
    final saved = await Navigator.of(context).push<School>(
      MaterialPageRoute<School>(
        builder: (_) => SchoolDetailsScreen(app: app, school: _school),
      ),
    );
    if (saved != null && mounted) setState(() => _school = saved);
  }

  @override
  void initState() {
    super.initState();
    app.store.open(widget.school.id);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PosTopBar(
              children: [
                PosButton.text(
                  '‹ Schools',
                  onTap: () => Navigator.of(context).maybePop(),
                  height: 40,
                ),
                Expanded(
                  child: Text(
                    _school.name,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _barTitle,
                  ),
                ),
                PosButton.text('Details', onTap: _details, height: 40),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(color: C.text, fontSize: 16),
                decoration: const InputDecoration(
                  labelText: 'Search by name or student ID',
                ),
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: app.store,
                builder: (context, _) {
                  final store = app.store;
                  final mine = store.schoolID == widget.school.id;
                  if (!mine || !store.ready) {
                    return Center(
                      child: store.syncFailed
                          ? Text(
                              'Error: could not load students',
                              style: TextStyle(color: C.text2, fontSize: 14),
                            )
                          : const CircularProgressIndicator(),
                    );
                  }
                  final all = store.students;
                  final q = _query.trim().toLowerCase();
                  final shown = q.isEmpty
                      ? all
                      : all
                            .where(
                              (s) =>
                                  s.fullName.toLowerCase().contains(q) ||
                                  s.id.toLowerCase().contains(q),
                            )
                            .toList();
                  if (shown.isEmpty) {
                    return Center(
                      child: Text(
                        all.isEmpty
                            ? 'No students found for this school'
                            : 'No matches',
                        style: TextStyle(color: C.text2, fontSize: 14),
                      ),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: shown.length,
                    itemBuilder: (_, i) => _item(shown[i]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(Student st) {
    final color = st.enrolled ? C.green : C.amber;
    return PosCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EnrollScreen(app: app, studentID: st.id),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.fullName,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${st.id}  ·  ${st.displayClass}',
                  style: TextStyle(color: C.text2, fontSize: 13),
                ),
              ],
            ),
          ),
          Container(
            color: color.withValues(alpha: 0.2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              st.enrolled ? 'ENROLLED' : 'NOT ENROLLED',
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Field agent, step 3: ENROLL FINGERPRINT. As before, plus one button to tie
/// a card to the student (needed now that students can pay by tapping one).
class EnrollScreen extends StatefulWidget {
  const EnrollScreen({super.key, required this.app, required this.studentID});
  final AppState app;
  final String studentID;

  @override
  State<EnrollScreen> createState() => _EnrollScreenState();
}

class _EnrollScreenState extends State<EnrollScreen> {
  static const _scans = 3;
  static const _idle = "Tap 'Start Enrollment' to begin";

  StreamSubscription<ReaderEvent>? _readerSub;
  StreamSubscription<String>? _cardSub;

  bool _enrolling = false;
  bool _saving = false;
  bool _saveFailed = false;
  int _count = 0;
  String _status = _idle;
  String _template = '';

  /// True from the first screen on, as before: decided when the screen opens.
  late final bool _hadFingerprint = student?.enrolled ?? false;

  bool _linking = false;
  bool _linkBusy = false;

  // A USB card reader types the card's number and presses Enter.
  final _typed = StringBuffer();

  AppState get app => widget.app;
  Services get s => app.services;
  Student? get student => app.store.byId(widget.studentID);

  @override
  void initState() {
    super.initState();
    _readerSub = s.reader.events.listen(_onReader);
    _cardSub = s.cards.taps.listen(_onCard);
    s.reader.status.addListener(_onReaderStatus);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    s.reader.status.removeListener(_onReaderStatus);
    _readerSub?.cancel();
    _cardSub?.cancel();
    if (_enrolling) {
      s.reader.cancelEnroll();
      app.store.restoreTemplate(widget.studentID);
    }
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !_linking || _linkBusy) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final text = _typed.toString();
      _typed.clear();
      if (text.length >= 4) _onCard(text);
      return true;
    }
    final ch = event.character;
    if (ch != null && ch.length == 1 && RegExp(r'[0-9A-Za-z]').hasMatch(ch)) {
      _typed.write(ch);
      return true;
    }
    return false;
  }

  void _onReaderStatus() {
    final status = s.reader.status.value;
    if (status == ReaderStatus.denied && mounted) {
      showToast(
        context,
        'USB permission denied. Cannot use fingerprint device.',
      );
    }
    if (status != ReaderStatus.connected && _enrolling) {
      showToast(context, 'Fingerprint device disconnected');
      _reset();
    }
  }

  void _reset() {
    if (_enrolling) {
      s.reader.cancelEnroll();
      app.store.restoreTemplate(widget.studentID);
    }
    if (!mounted) return;
    setState(() {
      _enrolling = false;
      _saving = false;
      _saveFailed = false;
      _count = 0;
      _status = _idle;
    });
  }

  Future<void> _start() async {
    final st = student;
    if (st == null) return;
    if (s.reader.status.value != ReaderStatus.connected) {
      showToast(context, 'Fingerprint device not connected');
      return;
    }
    await s.reader.startEnroll(st.id);
    if (!mounted) return;
    setState(() {
      _enrolling = true;
      _linking = false;
      _saveFailed = false;
      _count = 0;
      _status = 'Scan 1 of $_scans — Place finger on scanner...';
    });
  }

  void _onReader(ReaderEvent event) {
    if (!_enrolling || !mounted) return;
    switch (event) {
      case EnrollProgress(:final remaining):
        setState(() {
          _count = _scans - remaining;
          _status =
              'Scan $_count captured! Lift your finger...\n'
              '$remaining more scan${remaining == 1 ? '' : 's'} needed.';
        });
      case EnrollDuplicate(:final existingStudentID):
        showToast(
          context,
          'This finger is already registered to student $existingStudentID',
        );
        _reset();
      case EnrollWrongFinger():
        showToast(
          context,
          'Different finger detected. Use the same finger for all 3 scans.',
        );
        _reset();
      case EnrollFailed(:final message):
        showToast(context, 'Enrollment error: $message');
        _reset();
      case PoorScan():
        // The old app threw away the scans already taken here. They are kept.
        setState(
          () => _status =
              'Could not read the finger. Place it on the scanner again...',
        );
      case EnrollDone(:final template):
        _template = template;
        setState(() {
          _enrolling = false;
          _count = _scans;
        });
        _save();
      default:
        break;
    }
  }

  Future<void> _save() async {
    final st = student;
    if (st == null) return;
    setState(() {
      _saving = true;
      _saveFailed = false;
      _status = 'Saving to Firebase...';
    });
    try {
      await s.data.saveFingerprint(
        studentID: st.id,
        template: _template,
        schoolID: st.schoolID,
        nickID: st.nickID,
      );
      if (!mounted) return;
      setState(() => _status = '✓ Fingerprint enrolled successfully!');
      showToast(context, '${st.fullName} enrolled successfully');
      // Back to the list after a second, as before.
      await Future<void>.delayed(const Duration(seconds: 1));
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
        _status = 'Failed to save: $e';
      });
    }
  }

  void _startLink() {
    if (_enrolling || _saving) return;
    _typed.clear();
    setState(() {
      _linking = true;
      _status = "Tap the student's card on the card reader...";
    });
  }

  Future<void> _onCard(String raw) async {
    if (!_linking || _linkBusy || !mounted) return;
    final card = CardRead.parse(raw);
    final st = student;
    if (st == null || card.key.isEmpty) return;
    if (card.studentID != null) {
      setState(() {
        _linking = false;
        _status = card.studentID == st.id
            ? "This is already this student's printed card."
            : 'This card is printed for student ${card.studentID}.';
      });
      return;
    }
    setState(() {
      _linkBusy = true;
      _status = 'Linking card...';
    });
    try {
      await s.data.linkCard(studentID: st.id, cardUID: card.key);
      if (!mounted) return;
      setState(() => _status = '✓ Card linked to ${st.fullName}');
      showToast(context, 'Card linked');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '$e');
      showToast(context, '$e');
    } finally {
      if (mounted) {
        setState(() {
          _linking = false;
          _linkBusy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: app.store,
          builder: (context, _) {
            final st = student;
            return Column(
              children: [
                PosTopBar(
                  children: [
                    PosButton.text(
                      '‹ Students',
                      onTap: () => Navigator.of(context).maybePop(),
                      height: 40,
                    ),
                    Expanded(
                      child: Text(
                        'ENROLL FINGERPRINT',
                        textAlign: TextAlign.center,
                        style: _barTitle,
                      ),
                    ),
                    DeviceStatusText(reader: s.reader, size: 12),
                  ],
                ),
                if (st != null)
                  PosCard(
                    radius: 10,
                    margin: const EdgeInsets.all(20),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.fullName,
                            style: TextStyle(
                              color: C.text,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${st.id}  ·  ${st.displayClass}',
                            style: TextStyle(color: C.text2, fontSize: 14),
                          ),
                          if (_hadFingerprint)
                            Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                '⚠ This student already has a fingerprint '
                                'enrolled. Continuing will replace it.',
                                style: TextStyle(color: C.amber, fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(child: _panel(st)),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _panel(Student? st) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Blink(
          active: _enrolling,
          child: Icon(Icons.fingerprint, color: C.accent, size: 120),
        ),
        const SizedBox(height: 16),
        Text(
          '$_count/$_scans scans',
          style: TextStyle(
            color: C.accent,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (_enrolling || _saving)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SizedBox(
              width: 240,
              height: 8,
              child: LinearProgressIndicator(
                value: _count / _scans,
                color: C.accent,
                backgroundColor: C.surfaceVariant,
              ),
            ),
          ),
        SizedBox(
          width: 280,
          child: Text(
            _status,
            textAlign: TextAlign.center,
            style: TextStyle(color: C.text2, fontSize: 15),
          ),
        ),
        const SizedBox(height: 28),
        PosButton.filled(
          _saveFailed ? 'Retry' : 'Start Enrollment',
          onTap: st == null || _enrolling || _saving || _linkBusy
              ? null
              : (_saveFailed ? _save : _start),
          width: 220,
          height: 52,
        ),
        PosButton(
          _linking
              ? 'Cancel'
              : (st?.hasCard ?? false)
              ? 'Link Another Card'
              : 'Link Card',
          onTap: st == null || _enrolling || _saving || _linkBusy
              ? null
              : _linking
              ? () => setState(() {
                  _linking = false;
                  _status = _idle;
                })
              : _startLink,
          width: 220,
          height: 52,
          stroke: C.surfaceVariant,
          textColor: C.accent,
        ),
      ],
    );
  }
}

/// The fingerprint picture fades to 40% and back while enrolling, as before.
class _Blink extends StatefulWidget {
  const _Blink({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void didUpdateWidget(covariant _Blink old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.4).animate(_c),
      child: widget.child,
    );
  }
}
