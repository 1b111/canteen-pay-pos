// Withdrawals. The boxes, their order and their wording are the previous
// app's; what is new is that they name the number the money goes to, and that
// a withdrawal can never be sent twice.
//
// The money goes to the number saved against the vendor by the office. It is
// shown here but cannot be typed or changed, and it is not part of what the
// app sends: the server looks it up itself.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../services/services.dart';
import 'theme.dart';
import 'widgets.dart';

Future<VendorAccount?> _loadAccount(
  BuildContext context,
  Services s,
  Session session,
) async {
  try {
    return await s.data
        .watchVendor(session.vendorID)
        .first
        .timeout(const Duration(seconds: 12));
  } catch (e) {
    if (context.mounted) showToast(context, 'Could not load balance: $e');
    return null;
  }
}

String _registered(VendorAccount account) => account.contact.isEmpty
    ? 'your registered mobile number'
    : 'your registered mobile number ${prettyPhone(account.contact)}';

/// The Withdraw button on the till's top bar.
Future<void> withdrawFromTill(
  BuildContext context,
  Services s,
  Session session,
) async {
  final account = await _loadAccount(context, s, session);
  if (account == null || !context.mounted) return;

  final input = TextEditingController();
  final go = await askYesNo(
    context,
    title: 'Withdraw Funds',
    dismissible: true,
    yes: 'Withdraw',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Available balance: ${ugx(account.balance)}\n\n'
          'Funds will be sent to ${_registered(account)} via mobile money.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: input,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          style: TextStyle(color: C.text, fontSize: 18),
          decoration: const InputDecoration(hintText: 'Amount (UGX)'),
        ),
      ],
    ),
  );
  final raw = input.text.trim();
  if (!go || !context.mounted) return;

  if (raw.isEmpty) return showToast(context, 'Enter an amount');
  final amount = double.tryParse(raw);
  if (amount == null) return showToast(context, 'Invalid amount');
  if (amount <= 0) {
    return showToast(context, 'Amount must be greater than zero');
  }
  if (amount > account.balance) {
    return showToast(context, 'Insufficient balance');
  }

  final sure = await askYesNo(
    context,
    title: 'Confirm Withdrawal',
    dismissible: true,
    yes: 'Confirm',
    content: Text(
      '${ugx(amount)} will be sent to ${_registered(account)}.\n\nProceed?',
    ),
  );
  if (!sure || !context.mounted) return;

  await _send(
    context,
    s,
    session,
    amount,
    'POS cash withdrawal',
    done: (r) => 'Withdrawal sent! New balance: ${ugx(r.newBalance)}',
  );
}

/// The Withdraw button on My Collections. Returns true if money was sent.
Future<bool> withdrawFromCollections(
  BuildContext context,
  Services s,
  Session session,
) async {
  final account = await _loadAccount(context, s, session);
  if (account == null || !context.mounted) return false;

  final amountBox = TextEditingController();
  final noteBox = TextEditingController();
  final label = TextStyle(color: C.text2, fontSize: 14);
  final go = await askYesNo(
    context,
    title: session.isBursar ? 'Withdraw Funds' : 'Withdraw Collected Funds',
    dismissible: true,
    yes: 'Withdraw',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Funds will be sent to ${_registered(account)}.', style: label),
        const SizedBox(height: 16),
        Text('Amount to Withdraw (UGX)', style: label),
        const SizedBox(height: 6),
        TextField(
          controller: amountBox,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          style: TextStyle(color: C.text, fontSize: 18),
          decoration: const InputDecoration(hintText: 'e.g. 50000'),
        ),
        const SizedBox(height: 16),
        Text('Note / Reference (optional)', style: label),
        const SizedBox(height: 6),
        TextField(
          controller: noteBox,
          maxLength: 60,
          style: TextStyle(color: C.text, fontSize: 16),
          decoration: const InputDecoration(
            hintText: 'e.g. End-of-day banking',
            counterText: '',
          ),
        ),
      ],
    ),
  );
  final raw = amountBox.text.trim();
  final note = noteBox.text.trim();
  if (!go || !context.mounted) return false;

  if (raw.isEmpty) {
    showToast(context, 'Enter an amount');
    return false;
  }
  final amount = double.tryParse(raw);
  if (amount == null) {
    showToast(context, 'Invalid amount');
    return false;
  }
  if (amount <= 0) {
    showToast(context, 'Amount must be greater than zero');
    return false;
  }

  return _send(
    context,
    s,
    session,
    amount,
    note.isEmpty ? 'Cash withdrawal' : note,
    done: (r) => 'Withdrawn ${ugx(amount)} · Balance: ${ugx(r.newBalance)}',
  );
}

enum _Outcome { sent, refused, notSent, unsure }

/// Sends one withdrawal and waits for a definite answer. The request carries
/// an id; if the answer is lost, the same id is used to ask what happened.
/// It is never sent a second time.
Future<bool> _send(
  BuildContext context,
  Services s,
  Session session,
  double amount,
  String note, {
  required String Function(WithdrawResult r) done,
}) async {
  final requestId = const Uuid().v4();
  WithdrawResult? result;
  var message = '';

  Future<_Outcome> settle() async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 3));
      RequestStatus answer;
      try {
        answer = await s.api.requestStatus('withdraw', requestId);
      } catch (_) {
        continue;
      }
      switch (answer.state) {
        case RequestState.done:
          if (answer.result['success'] == true) {
            result = WithdrawResult.fromJson(answer.result);
            return _Outcome.sent;
          }
          message = '${answer.result['message'] ?? 'Withdrawal failed'}';
          return _Outcome.refused;
        case RequestState.processing:
          continue;
        case RequestState.unknown:
          return _Outcome.notSent;
        case RequestState.cannotTell:
          return _Outcome.unsure;
      }
    }
    return _Outcome.unsure;
  }

  Future<_Outcome> attempt() async {
    try {
      result = await s.api.withdraw(
        vendorID: session.vendorID,
        amount: amount,
        note: note,
        requestId: requestId,
        attendantID: session.attendantID,
      );
      return _Outcome.sent;
    } on AppError catch (e) {
      if (!e.uncertain) {
        message = e.message;
        return _Outcome.refused;
      }
      return settle();
    } catch (_) {
      return settle();
    }
  }

  Future<_Outcome> busy(Future<_Outcome> Function() work) async {
    unawaited(
      showDialog<void>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
                SizedBox(width: 20),
                Text('Processing withdrawal…'),
              ],
            ),
          ),
        ),
      ),
    );
    final outcome = await work();
    if (context.mounted) Navigator.of(context).pop();
    return outcome;
  }

  var outcome = await busy(attempt);
  while (true) {
    if (!context.mounted) return false;
    switch (outcome) {
      case _Outcome.sent:
        final r = result!;
        // An older server records the withdrawal without the attendant.
        if (session.isAttendant && r.attendantID.isEmpty) {
          unawaited(
            s.data
                .tagTransaction(
                  transactionId: r.transactionId,
                  fields: {
                    'attendantID': session.attendantID,
                    'attendantName': session.attendantName,
                  },
                )
                .catchError((Object _) {}),
          );
        }
        showToast(context, done(r));
        return true;
      case _Outcome.refused:
        showToast(context, 'Withdrawal failed: $message');
        return false;
      case _Outcome.notSent:
        showToast(
          context,
          'Withdrawal failed: it did not reach the server. '
          'Nothing was taken from your balance.',
        );
        return false;
      case _Outcome.unsure:
        final again = await askYesNo(
          context,
          title: 'Withdrawal not confirmed',
          yes: 'Check Again',
          no: 'Close',
          content: const Text(
            'The connection dropped before the answer came back.\n\n'
            'Do not withdraw again yet. Check your balance and History first.',
          ),
        );
        if (!again || !context.mounted) return false;
        outcome = await busy(settle);
    }
  }
}
