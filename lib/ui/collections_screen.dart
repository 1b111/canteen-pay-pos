import 'dart:async';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'attendants_screen.dart';
import 'theme.dart';
import 'widgets.dart';
import 'withdraw_dialog.dart';

/// My Collections, as before: four summary cards, then the recent list.
class CollectionsScreen extends StatefulWidget {
  const CollectionsScreen({super.key, required this.app});
  final AppState app;

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  StreamSubscription<VendorAccount>? _sub;
  double? _balance;
  List<Txn>? _txns;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    _sub = app.services.data
        .watchVendor(app.session!.vendorID)
        .listen(
          (a) {
            if (mounted) setState(() => _balance = a.balance);
          },
          onError: (Object e) {
            if (mounted) showToast(context, 'Failed to load balance: $e');
          },
        );
    _load();
  }

  Future<void> _load() async {
    try {
      final session = app.session!;
      final list = await app.services.data.vendorTransactions(session.vendorID);
      // An attendant's totals are their own sales; the balance (below) is
      // the vendor's account, which is what a withdrawal draws on.
      if (mounted) setState(() => _txns = list.where(session.sees).toList());
    } catch (e) {
      if (!mounted) return;
      setState(() => _txns ??= const []);
      showToast(context, 'Failed to load transactions: $e');
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _withdraw() async {
    final sent = await withdrawFromCollections(
      context,
      app.services,
      app.session!,
    );
    if (sent) _load();
  }

  bool get _bursar => app.session!.isBursar;

  static String _count(int n) =>
      '$n ${n == 1 ? 'transaction' : 'transactions'}';

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    // Weeks start on Monday, as before.
    final startOfWeek = startOfDay.subtract(
      Duration(days: startOfDay.weekday - 1),
    );
    final dayMs = startOfDay.millisecondsSinceEpoch;
    final weekMs = startOfWeek.millisecondsSinceEpoch;

    double today = 0, week = 0, all = 0, withdrawn = 0;
    int todayN = 0, weekN = 0, allN = 0;
    // A bursar's day: cash taken in for students, and cash given out.
    double cashIn = 0, cashOut = 0;
    int cashInN = 0, cashOutN = 0;
    final history = <Txn>[];
    for (final t in _txns ?? const <Txn>[]) {
      if (t.type == Txn.purchase && t.isCompleted) {
        all += t.amount;
        allN++;
        if (t.timestamp >= weekMs) {
          week += t.amount;
          weekN++;
        }
        if (t.timestamp >= dayMs) {
          today += t.amount;
          todayN++;
        }
        history.add(t);
      } else if (t.isWithdrawal) {
        // Only withdrawals that went through count as withdrawn.
        if (t.isCompleted) withdrawn += t.amount;
        history.add(t);
      } else if (t.isCashDeposit || t.isCashWithdrawal) {
        // Cash for students moves the balance but is not a collection.
        history.add(t);
        if (t.isCompleted && t.timestamp >= dayMs) {
          if (t.isCashDeposit) {
            cashIn += t.amount;
            cashInN++;
          } else {
            cashOut += t.amount;
            cashOutN++;
          }
        }
      }
    }
    final balance = _balance ?? 0;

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
                    _bursar ? 'My Account' : 'My Collections',
                    style: TextStyle(
                      color: C.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                // The vendor manages who works their till; attendants cannot.
                if (!app.session!.isAttendant) ...[
                  PosButton.text(
                    'Attendants',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AttendantsScreen(app: app),
                      ),
                    ),
                    textColor: C.text2,
                    height: 40,
                  ),
                  const SizedBox(width: 8),
                ],
                PosButton.filled(
                  '↑ Withdraw',
                  onTap: _withdraw,
                  color: C.red,
                  height: 40,
                  bold: true,
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _bursar
                              ? _card(
                                  'CASH DEPOSITS TODAY',
                                  ugx(cashIn),
                                  _count(cashInN),
                                )
                              : _card('TODAY', ugx(today), _count(todayN)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _bursar
                              ? _card(
                                  'CASH WITHDRAWALS TODAY',
                                  ugx(cashOut),
                                  _count(cashOutN),
                                )
                              : _card(
                                  'THIS WEEK',
                                  ugx(week),
                                  _count(weekN),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_bursar) ...[
                          Expanded(
                            child: _card(
                              'ALL TIME COLLECTED',
                              ugx(all),
                              _count(allN),
                              amountColor: C.green,
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: _card(
                            'AVAILABLE BALANCE',
                            ugx(balance),
                            'Withdrawn: ${ugx(withdrawn)}',
                            amountColor: balance >= 0 ? C.green : C.red,
                            background: C.surfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: 20, bottom: 8),
                    child: Text(
                      _bursar ? 'RECENT TRANSACTIONS' : 'RECENT COLLECTIONS',
                      style: TextStyle(
                        color: C.text2,
                        fontSize: 12,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  if (_txns == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (history.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        _bursar
                            ? 'No transactions recorded yet'
                            : 'No collections recorded yet',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: C.text2, fontSize: 15),
                      ),
                    )
                  else
                    for (final t in history) _item(t),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(
    String label,
    String amount,
    String detail, {
    Color? amountColor,
    Color? background,
  }) {
    amountColor ??= C.accent;
    return Container(
      color: background ?? C.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: C.text2, fontSize: 11, letterSpacing: 1.1),
          ),
          const SizedBox(height: 8),
          Text(
            amount,
            style: TextStyle(
              color: amountColor,
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(detail, style: TextStyle(color: C.text2, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _item(Txn t) {
    if (t.isCashDeposit || t.isCashWithdrawal) return _cashItem(t);
    final out = t.isWithdrawal;
    final by = !app.session!.isAttendant && t.attendantName.isNotEmpty
        ? ' · ${t.attendantName}'
        : '';
    return Container(
      color: C.surface,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  out ? '↑ Withdrawal' : t.studentName,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  out
                      ? '${t.ref.isNotEmpty ? t.ref : 'Cash withdrawal'}$by'
                      : '${t.studentID} · ${t.ref}'
                            '${t.visitor ? ' · Visitor' : ''}$by',
                  style: TextStyle(color: C.text2, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  whenText(t.timestamp, t.date),
                  style: TextStyle(color: C.text2, fontSize: 11),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                ugx(t.amount),
                style: TextStyle(
                  color: out ? C.red : C.green,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                out ? 'WITHDRAWAL' : 'COLLECTED',
                style: TextStyle(
                  color: out ? C.amber : C.green,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Cash put on or taken off a student's account at this till. A deposit
  /// lowers the vendor's balance (they kept the cash); a withdrawal raises it.
  Widget _cashItem(Txn t) {
    final deposit = t.isCashDeposit;
    final by = !app.session!.isAttendant && t.attendantName.isNotEmpty
        ? ' · ${t.attendantName}'
        : '';
    return Container(
      color: C.surface,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.studentName,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${t.studentID} · ${deposit ? 'Cash deposit' : 'Cash withdrawal'}'
                  '${t.visitor ? ' · Visitor' : ''}$by',
                  style: TextStyle(color: C.text2, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  whenText(t.timestamp, t.date),
                  style: TextStyle(color: C.text2, fontSize: 11),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${deposit ? '−' : '+'} ${ugx(t.amount)}',
                style: TextStyle(
                  color: deposit ? C.red : C.green,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                deposit ? 'CASH DEPOSIT' : 'CASH WITHDRAWAL',
                style: TextStyle(
                  color: C.accent,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
