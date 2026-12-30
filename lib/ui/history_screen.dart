import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// Transaction History, as before: one card per record, newest first.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.app});
  final AppState app;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<Txn>? _txns;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final session = widget.app.session!;
      final list = await widget.app.services.data.vendorTransactions(
        session.vendorID,
      );
      // An attendant sees only what they did; the vendor sees everything.
      if (mounted) setState(() => _txns = list.where(session.sees).toList());
    } catch (e) {
      if (!mounted) return;
      setState(() => _txns = const []);
      showToast(context, 'Failed to load transactions: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final txns = _txns;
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
                    'Transaction History',
                    style: TextStyle(
                      color: C.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: txns == null
                  ? const Center(child: CircularProgressIndicator())
                  : txns.isEmpty
                  ? Center(
                      child: Text(
                        'No transactions yet',
                        style: TextStyle(color: C.text2, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: txns.length,
                      itemBuilder: (_, i) => _item(txns[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(Txn t) {
    final String name, account, status;
    final Color statusColor;
    // The vendor sees who made each sale; an attendant only sees their own.
    final by = !widget.app.session!.isAttendant && t.attendantName.isNotEmpty
        ? ' · ${t.attendantName}'
        : '';
    if (t.isWithdrawal) {
      name = '↑ Withdrawal';
      account = '${t.ref.isNotEmpty ? t.ref : 'Cash withdrawal'}$by';
      status = 'WITHDRAWAL';
      statusColor = C.amber;
    } else if (t.isCashDeposit || t.isCashWithdrawal) {
      name = t.studentName.isNotEmpty ? t.studentName : 'Unknown';
      account =
          '${t.studentID} · '
          '${t.isCashDeposit ? 'Cash deposit' : 'Cash withdrawal'}'
          '${t.visitor ? ' · Visitor' : ''}$by';
      status = t.isCashDeposit ? 'CASH DEPOSIT' : 'CASH WITHDRAWAL';
      statusColor = C.accent;
    } else {
      name = t.studentName.isNotEmpty ? t.studentName : 'Unknown';
      account =
          '${t.studentID.isNotEmpty ? t.studentID : 'N/A'} · ${t.ref}'
          '${t.visitor ? ' · Visitor' : ''}$by';
      status = t.isCompleted ? 'COMPLETED' : 'FAILED';
      statusColor = t.isCompleted ? C.green : C.red;
    }
    return PosCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: C.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(account, style: TextStyle(color: C.text2, fontSize: 13)),
                // The transaction number, to trace it with the office,
                // the parent's SMS or Pivot.
                SelectableText(
                  'ID: ${t.id}',
                  style: TextStyle(
                    color: C.text2,
                    fontSize: 12,
                    letterSpacing: 0.4,
                  ),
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
                  color: C.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                whenText(t.timestamp, t.date),
                style: TextStyle(color: C.text2, fontSize: 12),
              ),
              Text(
                status,
                style: TextStyle(
                  color: statusColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
