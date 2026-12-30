import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// The vendor's own list of the people who work their till. Only the vendor
/// (not an attendant) reaches this screen, from My Collections. Drawn like the
/// app's other lists: the top bar, then cards.
class AttendantsScreen extends StatefulWidget {
  const AttendantsScreen({super.key, required this.app});
  final AppState app;

  @override
  State<AttendantsScreen> createState() => _AttendantsScreenState();
}

class _AttendantsScreenState extends State<AttendantsScreen> {
  StreamSubscription<List<Attendant>>? _sub;
  List<Attendant>? _list;

  Session get session => widget.app.session!;

  @override
  void initState() {
    super.initState();
    _sub = widget.app.services.data
        .watchAttendants(session.vendorID)
        .listen(
          (list) {
            if (mounted) setState(() => _list = list);
          },
          onError: (Object e) {
            if (!mounted) return;
            setState(() => _list ??= const []);
            showToast(context, 'Failed to load attendants: $e');
          },
        );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// The box for adding or editing an attendant: names side by side, then
  /// the phone, so it stays short above the keyboard.
  Future<bool> _form({
    required String title,
    required String yes,
    required TextEditingController first,
    required TextEditingController last,
    required TextEditingController phone,
  }) {
    final label = TextStyle(color: C.text2, fontSize: 14);
    return askYesNo(
      context,
      title: title,
      dismissible: true,
      yes: yes,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'They sign in to the app with this phone number. '
            'Withdrawals still go only to your registered number.',
            style: label,
          ),
          const SizedBox(height: 12),
          // Side by side, so the box stays short above the keyboard.
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: first,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  style: TextStyle(color: C.text, fontSize: 16),
                  decoration: const InputDecoration(labelText: 'First Name'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: last,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  style: TextStyle(color: C.text, fontSize: 16),
                  decoration: const InputDecoration(labelText: 'Last Name'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
              LengthLimitingTextInputFormatter(16),
            ],
            style: TextStyle(color: C.text, fontSize: 16),
            decoration: const InputDecoration(
              labelText: 'Phone Number (e.g. 0772123456)',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final first = TextEditingController();
    final last = TextEditingController();
    final phone = TextEditingController();
    final go = await _form(
      title: 'Add Attendant',
      yes: 'Add',
      first: first,
      last: last,
      phone: phone,
    );
    if (!go || !mounted) return;
    try {
      final r = await widget.app.services.data.addAttendant(
        vendorID: session.vendorID,
        firstName: first.text,
        lastName: last.text,
        phone: phone.text,
      );
      if (!mounted) return;
      final a = r.attendant;
      showToast(
        context,
        r.created
            ? '${a.fullName} added. They can sign in with ${prettyPhone(a.contact)}.'
            : a.active
            ? '${a.fullName} already works for another vendor and now works for you too.'
            : '${a.fullName} added, but the office has switched their account off.',
      );
    } on AppError catch (e) {
      if (mounted) showToast(context, e.message);
    } catch (e) {
      if (mounted) showToast(context, 'Could not add the attendant: $e');
    }
  }

  Future<void> _edit(Attendant a) async {
    final names = a.fullName.trim().split(RegExp(r'\s+'));
    final first = TextEditingController(text: names.first);
    final last = TextEditingController(text: names.skip(1).join(' '));
    final phone = TextEditingController(
      text: a.contact.startsWith('+256') && a.contact.length == 13
          ? '0${a.contact.substring(4)}'
          : a.contact,
    );
    final go = await _form(
      title: 'Edit Attendant',
      yes: 'Save',
      first: first,
      last: last,
      phone: phone,
    );
    if (!go || !mounted) return;
    try {
      final b = await widget.app.services.data.updateAttendant(
        vendorID: session.vendorID,
        attendantID: a.id,
        firstName: first.text,
        lastName: last.text,
        phone: phone.text,
      );
      if (!mounted) return;
      showToast(
        context,
        b.contact == a.contact
            ? '${b.fullName} saved'
            : '${b.fullName} saved. They now sign in with ${prettyPhone(b.contact)}.',
      );
    } on AppError catch (e) {
      if (mounted) showToast(context, e.message);
    } catch (e) {
      if (mounted) showToast(context, 'Could not save the attendant: $e');
    }
  }

  Future<void> _remove(Attendant a) async {
    final sure = await askYesNo(
      context,
      title: 'Remove Attendant',
      yes: 'Remove',
      content: Text(
        '${a.fullName} will no longer be able to sign in to your till.\n\n'
        'Their past sales stay in your records.',
      ),
    );
    if (!sure || !mounted) return;
    try {
      await widget.app.services.data.removeAttendant(
        vendorID: session.vendorID,
        attendantID: a.id,
      );
      if (mounted) showToast(context, '${a.fullName} removed');
    } on AppError catch (e) {
      if (mounted) showToast(context, e.message);
    } catch (e) {
      if (mounted) showToast(context, 'Could not remove the attendant: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      // A box with a text field may bring the keyboard up over this screen;
      // the screen stays as it is underneath instead of squashing.
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            PosTopBar(
              children: [
                PosButton.text(
                  '← Back',
                  onTap: () => Navigator.of(context).maybePop(),
                  textColor: C.text2,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Attendants',
                    style: TextStyle(
                      color: C.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                PosButton.filled(
                  '+ Add Attendant',
                  onTap: _add,
                  height: 40,
                  bold: true,
                ),
              ],
            ),
            Expanded(
              child: list == null
                  ? const Center(child: CircularProgressIndicator())
                  : list.isEmpty
                  ? Center(
                      child: Text(
                        'No attendants yet',
                        style: TextStyle(color: C.text2, fontSize: 16),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [for (final a in list) _item(a)],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(Attendant a) {
    return PosCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.fullName,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${a.id} · ${prettyPhone(a.contact)}'
                  '${a.active ? '' : ' · switched off by the office'}',
                  style: TextStyle(color: C.text2, fontSize: 13),
                ),
              ],
            ),
          ),
          PosButton(
            'Edit',
            onTap: () => _edit(a),
            height: 40,
            stroke: C.accent,
            textColor: C.accent,
          ),
          const SizedBox(width: 8),
          PosButton(
            'Remove',
            onTap: () => _remove(a),
            height: 40,
            stroke: C.red,
            textColor: C.red,
          ),
        ],
      ),
    );
  }
}
