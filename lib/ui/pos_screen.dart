import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../services/services.dart';
import '../state/app_state.dart';
import '../state/sale_controller.dart';
import 'collections_screen.dart';
import 'history_screen.dart';
import 'theme.dart';
import 'widgets.dart';
import 'withdraw_dialog.dart';

/// The till. Laid out as the previous app's POS screen: the bar on top, then
/// one of three panels (amount, finger-or-card, result).
class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.app});
  final AppState app;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  late final SaleController sale;
  StreamSubscription<String>? _toastSub;
  bool _confirmOpen = false;

  // A USB card reader behaves like a keyboard: it "types" the card's number
  // very fast and presses Enter. These tell that apart from a person typing.
  final _burst = StringBuffer();
  DateTime? _burstStart;
  DateTime? _lastKey;
  String _amountBeforeBurst = '';

  AppState get app => widget.app;
  Services get s => app.services;
  Session get session => app.session!;

  @override
  void initState() {
    super.initState();
    sale = SaleController(s, app.store, session);
    sale.addListener(_onSale);
    _toastSub = sale.toasts.listen((m) {
      if (mounted) showToast(context, m);
    });
    s.reader.status.addListener(_onReaderStatus);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    s.reader.status.removeListener(_onReaderStatus);
    _toastSub?.cancel();
    sale.removeListener(_onSale);
    sale.dispose();
    super.dispose();
  }

  void _onReaderStatus() {
    if (s.reader.status.value == ReaderStatus.denied && mounted) {
      showToast(
        context,
        'USB permission denied. Cannot use fingerprint device.',
      );
    }
    sale.readerChanged();
  }

  /// A student was found: ask the vendor, in the same two boxes as before.
  void _onSale() {
    if (sale.phase == SalePhase.confirm && !_confirmOpen) _askToConfirm();
  }

  Future<void> _askToConfirm() async {
    _confirmOpen = true;
    try {
      final warning = sale.warning;
      if (warning != null) {
        // A visiting student (an event at this school) buys as a visitor; a
        // student who now studies here is moved to this school first.
        final answer = await askChoice(
          context,
          title: '⚠ Different School',
          content: Text(
            '$warning\n\n'
            'Is this student visiting, or have they moved to this school?',
          ),
          buttons: const ['Cancel', 'Moved Here', 'Visitor'],
        );
        if (!mounted) return;
        if (answer == 1) {
          final sure = await askYesNo(
            context,
            title: 'Move Student',
            content: Text(
              'Move ${sale.student?.fullName ?? 'this student'} to '
              '${session.schoolName}?\n\n'
              'They will get a new card number at this school. '
              'The office will set their class.',
            ),
            yes: 'Move',
          );
          if (!mounted) return;
          if (!sure || !await sale.transferHere()) {
            if (mounted) sale.newSale();
            return;
          }
          if (!mounted) return;
        } else if (answer != 2) {
          sale.newSale();
          return;
        }
      }
      final (title, yes) = switch (sale.kind) {
        SaleKind.sale => ('Confirm Transaction', 'Confirm & Charge'),
        SaleKind.cashDeposit => ('Confirm Cash Deposit', 'Confirm Deposit'),
        SaleKind.cashWithdraw => (
          'Confirm Cash Withdrawal',
          'Confirm Withdrawal',
        ),
      };
      final go = await askYesNo(
        context,
        title: title,
        // Rebuilds if the fee or the fresh balance arrives while it is open.
        content: ListenableBuilder(
          listenable: sale,
          builder: (context, _) => Text(_confirmText()),
        ),
        yes: yes,
      );
      if (!mounted) return;
      if (go) {
        sale.confirm();
      } else {
        sale.newSale();
      }
    } finally {
      _confirmOpen = false;
    }
  }

  String _confirmText() {
    final st = sale.student;
    if (st == null) return '';
    final lines = StringBuffer()
      ..writeln('Student: ${st.fullName}')
      ..writeln('ID: ${st.id}')
      ..writeln('Class: ${st.displayClass}')
      ..writeln()
      ..write('Amount:  ${ugx(sale.amount)}');
    if (sale.kind == SaleKind.sale && sale.chargeShown > 0) {
      lines
        ..write('\nCharge:  ${ugx(sale.chargeShown)}')
        ..write('\nTotal:   ${ugx(sale.totalShown)}');
    }
    lines.write('\n\nBalance: ${ugx(sale.balanceShown)}');
    switch (sale.kind) {
      case SaleKind.sale:
        break;
      case SaleKind.cashDeposit:
        lines.write(
          '\n\nTake ${ugx(sale.amount)} cash from the student. '
          'It is added to their account from your balance.',
        );
      case SaleKind.cashWithdraw:
        lines.write(
          '\n\nAfter confirming, give the student ${ugx(sale.amount)} cash. '
          'It is taken from their account and added to your balance.',
        );
    }
    return lines.toString();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    // Only while the till itself is in front; never while a box with its own
    // text field (withdraw, for example) is open.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;

    final now = DateTime.now();
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final text = _burst.toString();
      final start = _burstStart;
      final typedByReader =
          text.length >= 8 &&
          start != null &&
          now.difference(start).inMilliseconds < text.length * 45;
      _burst.clear();
      _lastKey = null;
      if (typedByReader) {
        if (sale.phase == SalePhase.entry) {
          sale.restoreAmountText(_amountBeforeBurst);
        } else {
          sale.pressCardKey('clear');
        }
        sale.onCardValue(text);
      } else if (sale.phase == SalePhase.entry) {
        sale.charge();
      } else if (sale.phase == SalePhase.awaiting) {
        sale.submitCardNumber();
      }
      // Enter never confirms a charge: a second tap of a card must not be
      // able to approve the sale by itself.
      return true;
    }

    if (key == LogicalKeyboardKey.backspace) {
      _press('back');
      return true;
    }

    final ch = event.character;
    if (ch == null || ch.length != 1) return false;
    final last = _lastKey;
    if (last == null || now.difference(last).inMilliseconds > 250) {
      _burst.clear();
      _burstStart = now;
      _amountBeforeBurst = sale.amountText;
    }
    _lastKey = now;
    if (RegExp(r'[0-9A-Za-z]').hasMatch(ch)) _burst.write(ch);
    if (RegExp(r'[0-9.]').hasMatch(ch)) {
      _press(ch);
      return true;
    }
    return false;
  }

  void _press(String key) {
    if (sale.phase == SalePhase.entry) {
      sale.pressAmountKey(key);
    } else if (sale.phase == SalePhase.awaiting && key != '.') {
      sale.pressCardKey(key);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // A box with a text field may bring the keyboard up over this screen;
      // the screen stays as it is underneath instead of squashing.
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(),
            UpdateBanner(updater: s.updater),
            Expanded(
              child: ListenableBuilder(
                listenable: sale,
                builder: (context, _) => switch (sale.phase) {
                  SalePhase.entry => _amountEntry(),
                  SalePhase.awaiting ||
                  SalePhase.confirm ||
                  SalePhase.processing => _awaitingPayment(),
                  SalePhase.success ||
                  SalePhase.failed ||
                  SalePhase.unsure => _result(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Top bar: name, device, Logout, Withdraw, My Collections, History ──

  Widget _topBar() {
    return PosTopBar(
      children: [
        Expanded(
          child: Text(
            '${session.vendorName} · ${session.schoolName}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: C.text,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const ThemeToggle(),
        DeviceStatusText(reader: s.reader),
        const SizedBox(width: 16),
        PosButton(
          'Logout',
          onTap: app.logout,
          height: 40,
          stroke: C.red,
          textColor: C.red,
        ),
        const SizedBox(width: 8),
        PosButton.filled(
          'Withdraw',
          onTap: () => withdrawFromTill(context, s, session),
          color: C.purple,
          height: 40,
          fontSize: 12,
        ),
        const SizedBox(width: 8),
        PosButton.filled(
          session.isBursar ? 'My Account' : 'My Collections',
          onTap: () => _open(CollectionsScreen(app: app)),
          color: C.green,
          height: 40,
          fontSize: 12,
        ),
        const SizedBox(width: 8),
        PosButton.text(
          'History',
          onTap: () => _open(HistoryScreen(app: app)),
          textColor: C.text2,
          height: 40,
        ),
      ],
    );
  }

  // ── Panel 1: the amount and the number pad ──

  Widget _amountEntry() {
    // A bursar's till has no sale: only cash for a student, in or out.
    final bursar = session.isBursar;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    bursar ? 'Amount' : 'Amount to Charge',
                    style: TextStyle(color: C.text2, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  Text('UGX', style: TextStyle(color: C.accent, fontSize: 22)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      sale.amountText.isEmpty ? '0' : sale.amountText,
                      style: TextStyle(
                        color: C.text,
                        fontSize: 64,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (!bursar) ...[
                    PosButton.filled(
                      'CHARGE →',
                      onTap: sale.charge,
                      width: 280,
                      height: 60,
                      fontSize: 18,
                      bold: true,
                    ),
                    const SizedBox(height: 4),
                  ],
                  // Cash for a student: on to their account, or off it. On a
                  // bursar's till these are the only two things to do, so
                  // they take the size of the button they stand in for.
                  SizedBox(
                    width: 280,
                    child: Row(
                      children: [
                        Expanded(
                          child: PosButton(
                            'Cash Deposit',
                            onTap: sale.cashDeposit,
                            height: bursar ? 60 : 48,
                            fontSize: bursar ? 13 : 11,
                            bold: bursar,
                            padding: 6,
                            stroke: C.accent,
                            textColor: C.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: PosButton(
                            'Cash Withdraw',
                            onTap: sale.cashWithdraw,
                            height: bursar ? 60 : 48,
                            fontSize: bursar ? 13 : 11,
                            bold: bursar,
                            padding: 6,
                            stroke: C.accent,
                            textColor: C.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          PadGrid(
            keys: [
              for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9'])
                PadKey(k, onTap: () => sale.pressAmountKey(k)),
              PadKey('.', onTap: () => sale.pressAmountKey('.')),
              PadKey('0', onTap: () => sale.pressAmountKey('0')),
              PadKey(
                '⌫',
                onTap: () => sale.pressAmountKey('back'),
                fill: C.surfaceVariant,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Panel 2: fingerprint OR card number ──

  Widget _awaitingPayment() {
    final waiting = sale.phase == SalePhase.awaiting && sale.readerOn;
    // A cash withdrawal is by fingerprint only: no card, no card number.
    final fingerOnly = sale.kind == SaleKind.cashWithdraw;
    final heading = switch (sale.kind) {
      SaleKind.sale => 'Amount',
      SaleKind.cashDeposit => 'Cash Deposit',
      SaleKind.cashWithdraw => 'Cash Withdrawal',
    };
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$heading: ${ugx(sale.amount)}',
              style: TextStyle(
                color: C.accent,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Pulse(
                      active: waiting && !sale.lookingUpCard,
                      child: Icon(
                        Icons.fingerprint,
                        color: C.accent,
                        size: 120,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 220,
                      child: Text(
                        sale.status,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: C.text2, fontSize: 16),
                      ),
                    ),
                  ],
                ),
                if (!fingerOnly) ...[
                  const SizedBox(width: 36),
                  Text(
                    'OR',
                    style: TextStyle(
                      color: C.text2,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 36),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Tap Card or Enter Card Number',
                        style: TextStyle(color: C.text2, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        sale.cardInput.isEmpty ? '– – – –' : sale.cardInput,
                        style: TextStyle(
                          color: C.text,
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 4.2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      PadGrid(
                        keys: [
                          for (final k in [
                            '1',
                            '2',
                            '3',
                            '4',
                            '5',
                            '6',
                            '7',
                            '8',
                            '9',
                          ])
                            PadKey(
                              k,
                              small: true,
                              onTap: () => sale.pressCardKey(k),
                            ),
                          PadKey(
                            '⌫',
                            small: true,
                            onTap: () => sale.pressCardKey('back'),
                            fill: C.surfaceVariant,
                          ),
                          PadKey(
                            '0',
                            small: true,
                            onTap: () => sale.pressCardKey('0'),
                          ),
                          PadKey(
                            '✓',
                            small: true,
                            onTap: () => sale.pressCardKey('submit'),
                            fill: C.accent,
                            textColor: C.onFill,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ],
            ),
            const SizedBox(height: 24),
            PosButton(
              'Cancel',
              onTap: sale.phase == SalePhase.processing ? null : sale.newSale,
              width: 180,
              height: 48,
              stroke: C.surfaceVariant,
              textColor: C.red,
            ),
          ],
        ),
      ),
    );
  }

  // ── Panel 3: the result ──

  Widget _result() {
    final ok = sale.phase == SalePhase.success;
    final unsure = sale.phase == SalePhase.unsure;
    final st = sale.student;
    final String buyer;
    if (st == null) {
      buyer = '';
    } else if (ok) {
      buyer = '${st.fullName} • Bal: ${ugx(sale.result!.newBalance)}';
    } else {
      buyer = st.fullName;
    }
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              unsure
                  ? Icons.help
                  : ok
                  ? Icons.check_circle
                  : Icons.cancel,
              color: unsure
                  ? C.amber
                  : ok
                  ? C.green
                  : C.red,
              size: 100,
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                sale.resultText,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: C.text,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              buyer,
              textAlign: TextAlign.center,
              style: TextStyle(color: C.text2, fontSize: 16),
            ),
            if (ok && (sale.result?.transactionId ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Ref: ${sale.result!.transactionId}',
                style: TextStyle(
                  color: C.text2,
                  fontSize: 13,
                  letterSpacing: 0.4,
                ),
              ),
            ],
            const SizedBox(height: 32),
            if (unsure) ...[
              PosButton.filled(
                'Check Again',
                onTap: sale.checkAgain,
                width: 220,
                height: 52,
              ),
              PosButton.text(
                'New Transaction',
                onTap: sale.newSale,
                textColor: C.text2,
              ),
            ] else
              PosButton.filled(
                'New Transaction',
                onTap: sale.newSale,
                width: 220,
                height: 52,
              ),
          ],
        ),
      ),
    );
  }
}

/// The fingerprint picture grows and shrinks while the till is waiting, at
/// the same pace as before (to 1.15 times over 0.6 seconds, and back).
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _Pulse old) {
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
    return ScaleTransition(
      scale: Tween(begin: 1.0, end: 1.15).animate(_c),
      child: widget.child,
    );
  }
}
