import 'package:flutter/material.dart';

import '../core/models.dart';
import '../services/demo.dart';
import '../services/preview_link.dart';
import '../services/services.dart';
import 'app.dart';
import 'customer_screen.dart';
import 'theme.dart';

const _bg = Color(0xFF000000);
const _card = Color(0xFF14161D);
const _line = Color(0xFF30333F);
const _text = Color(0xFFE6E8EE);
const _soft = Color(0xFF9EA3B0);

/// The PC preview of the vendor's screen: the till, and buttons that stand in
/// for the fingerprint reader and the card reader.
///
/// The student's screen is NOT drawn here. On the till it is a second,
/// separate screen; in the preview it is a second, separate window
/// ([StudentWindowApp]) that follows this one.
class PreviewShell extends StatefulWidget {
  const PreviewShell({super.key, required this.services});
  final Services services;

  @override
  State<PreviewShell> createState() => _PreviewShellState();
}

class _PreviewShellState extends State<PreviewShell> {
  Services get services => widget.services;

  @override
  void initState() {
    super.initState();
    // Everything the till would send to its second screen goes to the
    // student window instead.
    services.customer.view.addListener(_send);
    onStudentWindowOpened(_send);
  }

  @override
  void dispose() {
    services.customer.view.removeListener(_send);
    super.dispose();
  }

  void _send() => sendToStudentWindow(services.customer.view.value.toMap());

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Canteen Pay · vendor screen (preview)',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(
        backgroundColor: _bg,
        body: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: _Frame(
                  // The size of a common 10-inch Android till screen.
                  width: 960,
                  height: 600,
                  child: VaultPosApp(services: services),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _StudentWindowCard(),
                    const SizedBox(height: 12),
                    Expanded(child: _Simulator(services: services)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The student's screen, alone in its own browser window. It shows whatever
/// the vendor's window tells it to, exactly as the till's second screen does.
class StudentWindowApp extends StatefulWidget {
  const StudentWindowApp({super.key});

  @override
  State<StudentWindowApp> createState() => _StudentWindowAppState();
}

class _StudentWindowAppState extends State<StudentWindowApp> {
  CustomerView _view = const CustomerView();

  @override
  void initState() {
    super.initState();
    listenInStudentWindow((view) {
      if (mounted) setState(() => _view = CustomerView.fromMap(view));
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Canteen Pay · student screen (preview)',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(body: CustomerScreen(view: _view)),
    );
  }
}

class _StudentWindowCard extends StatelessWidget {
  const _StudentWindowCard();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: C.accent,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: openStudentWindow,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Text(
              "Open the student's screen",
              style: TextStyle(
                color: C.text,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A "device" that shows its child at a fixed screen size, scaled to fit the
/// space it is given.
class _Frame extends StatelessWidget {
  const _Frame({
    required this.width,
    required this.height,
    required this.child,
  });
  final double width;
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: AspectRatio(
        aspectRatio: width / height,
        child: Container(
          decoration: BoxDecoration(border: Border.all(color: _line, width: 2)),
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: width,
              height: height,
              // The app inside must believe this is its whole screen.
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: Size(width, height),
                  padding: EdgeInsets.zero,
                  viewPadding: EdgeInsets.zero,
                  viewInsets: EdgeInsets.zero,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Simulator extends StatelessWidget {
  const _Simulator({required this.services});
  final Services services;

  DemoWorld get world => services.data as DemoWorld;

  @override
  Widget build(BuildContext context) {
    final reader = world.reader;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _card,
        border: Border.all(color: _line),
      ),
      child: StreamBuilder<void>(
        stream: world.changes,
        builder: (context, _) {
          final students = world.studentsOf('SCH001');
          final visitor = world.student('SVT00101');
          return ListView(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            children: [
              _heading('Fingerprint reader'),
              ValueListenableBuilder<ReaderStatus>(
                valueListenable: reader.status,
                builder: (_, status, _) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _chip(
                      status == ReaderStatus.connected
                          ? 'Unplug the reader'
                          : 'Plug the reader in',
                      reader.togglePlug,
                      strong: true,
                    ),
                    _chip('Finger nobody knows', reader.pressUnknownFinger),
                    _chip('Smudged scan', reader.pressBadly),
                  ],
                ),
              ),
              _heading('A student presses a finger'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final st in students)
                    _chip(
                      '${_short(st)}${st.enrolled ? '' : ' (not enrolled)'}',
                      () => reader.pressFinger(st.id),
                    ),
                  if (visitor != null && visitor.activeSchoolID != 'SCH001')
                    _chip(
                      '${_short(visitor)} (other school)',
                      () => reader.pressFinger(visitor.id),
                    ),
                ],
              ),
              _heading('A student taps a card'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final st in students.where((s) => s.hasCard))
                    _chip(_short(st), () => world.cards.tap(st.cardUID)),
                  if (visitor != null && visitor.activeSchoolID != 'SCH001')
                    _chip(
                      '${_short(visitor)} (other school)',
                      () => world.cards.tap(visitor.cardUID),
                    ),
                  _chip(
                    'Blank card (to link)',
                    () => world.cards.tap('04C0FFEE${DateTime.now().second}'),
                  ),
                ],
              ),
              _heading('The office'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _chip('Publish a new app version', world.updater.publish),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  static String _short(Student s) {
    final parts = s.fullName.split(' ');
    return parts.length > 1 ? '${parts.first} ${parts.last[0]}.' : s.fullName;
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        color: _soft,
        fontSize: 11.5,
        letterSpacing: 0.8,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _chip(String label, VoidCallback onTap, {bool strong = false}) {
    return Material(
      color: strong ? const Color(0xFF3A3D48) : const Color(0xFF22252E),
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Text(
            label,
            style: const TextStyle(
              color: _text,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
