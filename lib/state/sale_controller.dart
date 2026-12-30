import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../services/services.dart';
import 'app_state.dart';

enum SalePhase {
  /// Typing the amount.
  entry,

  /// Amount fixed; waiting for a finger or a card.
  awaiting,

  /// Student found; the vendor is looking at the "Confirm Transaction" box.
  confirm,

  /// The charge is with the server.
  processing,
  success,
  failed,

  /// The connection dropped mid-charge and we could not find out what
  /// happened. Never treated as "not charged".
  unsure,
}

/// One sale, from the first digit to the result screen. The steps, the
/// wording and the order are those of the previous app.
///
/// Rules this class exists to enforce:
///  * the amount cannot change once CHARGE is pressed;
///  * only one charge can be in flight at a time;
///  * each sale carries one id, and that same id is used for every retry, so
///    the server can never take the money twice for it.
class SaleController extends ChangeNotifier {
  SaleController(this._s, this._store, this._session) {
    _readerSub = _s.reader.events.listen(_onReader);
    _cardSub = _s.cards.taps.listen(onCardValue);
    // Not straight away: this runs while the till is still being drawn, and
    // the student's screen must not be told to redraw in the middle of that.
    scheduleMicrotask(() {
      if (!_disposed) _showCustomer();
    });
  }

  static const placeFinger = 'Place finger on the reader...';
  static const noScanner = 'Scanner not connected — use Card Number';

  /// A finger matched to a student of another school is accepted only at
  /// this score or above (this school's own students need the reader's 70).
  /// Among every school's students a near-miss is likelier, and the vendor
  /// still sees the student's name and school before anything is charged.
  static const otherSchoolMinScore = 80;

  final Services _s;
  final StudentStore _store;
  final Session _session;

  StreamSubscription<ReaderEvent>? _readerSub;
  StreamSubscription<String>? _cardSub;
  bool _disposed = false;

  final _toasts = StreamController<String>.broadcast();

  /// Short messages for the vendor, shown the way the old app showed toasts.
  Stream<String> get toasts => _toasts.stream;

  SalePhase phase = SalePhase.entry;

  /// A sale, or cash going on to (deposit) or off (withdrawal) a student's
  /// account. Fixed when the amount is fixed.
  SaleKind kind = SaleKind.sale;
  bool get isCash => kind != SaleKind.sale;

  static const fingerOnly = "Cash withdrawals need the student's fingerprint";

  /// The amount as typed ("2500", "12.5").
  String amountText = '';
  double amount = 0;

  /// Digits of the printed card number, typed on the small keypad.
  String cardInput = '';

  /// The line under the fingerprint picture.
  String status = placeFinger;

  Student? student;
  String ref = Txn.refFingerprint;

  /// The service fee for this amount, once the server has answered.
  ChargePreview? fee;

  /// The student's balance read from the database a moment ago.
  double? liveBalance;

  /// Set when the student belongs to a different school.
  String? warning;

  /// A card, or a finger from another school, is being looked up.
  bool lookingUpCard = false;

  /// The student is being moved to this school.
  bool transferring = false;

  /// What the result screen says.
  String resultText = '';
  PurchaseResult? result;

  String _requestId = '';
  bool _resent = false;

  /// Fees already looked up, by amount.
  final Map<double, ({ChargePreview fee, DateTime at})> _fees = {};

  double get balanceShown => liveBalance ?? student?.balance ?? 0;
  double get chargeShown => fee?.totalCharge ?? 0;
  double get totalShown => amount + chargeShown;
  bool get readerOn => _s.reader.status.value == ReaderStatus.connected;

  void _toast(String message) {
    if (!_disposed) _toasts.add(message);
  }

  // ── Amount entry ──

  void pressAmountKey(String key) {
    if (phase != SalePhase.entry) return;
    switch (key) {
      case 'back':
        if (amountText.isNotEmpty) {
          amountText = amountText.substring(0, amountText.length - 1);
        }
      case 'clear':
        amountText = '';
      case '.':
        if (!amountText.contains('.')) amountText += '.';
      default:
        if (amountText.length < 10) amountText += key;
    }
    notifyListeners();
  }

  void restoreAmountText(String text) {
    if (phase != SalePhase.entry) return;
    amountText = text;
    notifyListeners();
  }

  /// CHARGE: a sale. Never on a bursar's till, whatever asked for it (the
  /// button is not drawn there, and the Enter key must not stand in for it).
  void charge() {
    if (_session.isBursar) return;
    _begin(SaleKind.sale);
  }

  /// CASH DEPOSIT: the student hands over cash for their account.
  void cashDeposit() => _begin(SaleKind.cashDeposit);

  /// CASH WITHDRAW: the student takes cash; fingerprint only.
  void cashWithdraw() {
    if (phase == SalePhase.entry && !readerOn) {
      _toast('Connect the fingerprint reader. $fingerOnly.');
      return;
    }
    _begin(SaleKind.cashWithdraw);
  }

  void _begin(SaleKind what) {
    if (phase != SalePhase.entry) return;
    if (amountText.isEmpty || amountText == '.') {
      _toast('Please enter an amount');
      return;
    }
    final value = double.tryParse(amountText) ?? 0;
    if (value <= 0) {
      _toast('Amount must be greater than zero');
      return;
    }
    kind = what;
    amount = value;
    cardInput = '';
    fee = null;
    status = readerOn ? placeFinger : noScanner;
    phase = SalePhase.awaiting;
    // Cash in or out carries no charge; only a sale asks for its fee.
    if (what == SaleKind.sale) _loadFee(value);
    _changed();
  }

  /// Asked while the student is still reaching for the reader, so the fee is
  /// already there when the confirmation box opens.
  Future<void> _loadFee(double forAmount) async {
    // Canteen prices repeat all day. A fee looked up in the last ten minutes
    // is reused, which saves a round trip on most sales.
    final known = _fees[forAmount];
    if (known != null &&
        DateTime.now().difference(known.at) < const Duration(minutes: 10)) {
      fee = known.fee;
      return;
    }
    try {
      final preview = await _s.api.charge(Txn.purchase, forAmount);
      _fees[forAmount] = (fee: preview, at: DateTime.now());
      if (_disposed || amount != forAmount || phase == SalePhase.entry) return;
      fee = preview;
      _changed();
    } catch (_) {
      // The fee is shown when known; the server applies it either way.
    }
  }

  /// The reader was plugged in or pulled out.
  void readerChanged() {
    if (phase != SalePhase.awaiting || lookingUpCard) return;
    if (!readerOn) {
      // As before: losing the reader mid-wait goes back to the amount.
      _toast('Fingerprint device disconnected');
      newSale();
    } else {
      status = placeFinger;
      notifyListeners();
    }
  }

  // ── Finding the student ──

  void _onReader(ReaderEvent event) {
    if (phase != SalePhase.awaiting || lookingUpCard) return;
    switch (event) {
      case FingerMatched(:final studentID, :final score):
        final found = _store.byId(studentID);
        if (found != null) {
          status = 'Fingerprint captured. Verifying...';
          _matched(found, Txn.refFingerprint);
        } else if (_store.isOtherSchool(studentID) &&
            score >= otherSchoolMinScore) {
          _findOtherSchoolStudent(studentID);
        } else {
          _noMatch();
        }
      case FingerUnknown():
        _noMatch();
      case PoorScan():
        // The old app treated this as a broken reader and threw the sale
        // away. It is only a finger the reader could not make out.
        status = 'Could not read the finger. Place it on the reader again...';
        notifyListeners();
      default:
        break;
    }
  }

  /// The finger belongs to a student enrolled at another school. Fetch who
  /// it is; the vendor then sees their school and chooses Visitor or Moved.
  Future<void> _findOtherSchoolStudent(String studentID) async {
    lookingUpCard = true;
    status = 'Fingerprint captured. Finding student...';
    notifyListeners();
    final forAmount = amount;
    Student? remote;
    try {
      remote = await _s.data.fetchStudent(studentID);
    } catch (_) {
      remote = null;
    }
    if (_disposed) return;
    lookingUpCard = false;
    if (phase != SalePhase.awaiting || amount != forAmount) return;
    if (remote == null) {
      status =
          'Could not find this student. Check the connection and try again.';
      notifyListeners();
      return;
    }
    status = 'Fingerprint captured. Verifying...';
    _matched(remote, Txn.refFingerprint);
  }

  void _noMatch() {
    student = null;
    resultText = 'Fingerprint not recognised';
    phase = SalePhase.failed;
    unawaited(
      _s.data
          .recordFailedScan(amount: amount, session: _session)
          .catchError((Object _) {}),
    );
    _changed();
  }

  void pressCardKey(String key) {
    if (phase != SalePhase.awaiting || lookingUpCard) return;
    if (kind == SaleKind.cashWithdraw) {
      _toast(fingerOnly);
      return;
    }
    switch (key) {
      case 'back':
        if (cardInput.isNotEmpty) {
          cardInput = cardInput.substring(0, cardInput.length - 1);
        }
      case 'clear':
        cardInput = '';
      case 'submit':
        submitCardNumber();
        return;
      default:
        if (cardInput.length < 6) cardInput += key;
    }
    notifyListeners();
  }

  /// The vendor typed the short number printed on the card.
  void submitCardNumber() {
    if (phase != SalePhase.awaiting || lookingUpCard) return;
    if (kind == SaleKind.cashWithdraw) {
      _toast(fingerOnly);
      return;
    }
    if (cardInput.isEmpty) {
      _toast("Enter the student's Card Number");
      return;
    }
    final found = _store.byCardNumber(cardInput);
    if (found == null) {
      _toast('No student found for card number $cardInput');
      cardInput = '';
      notifyListeners();
      return;
    }
    _matched(found, Txn.refCard);
  }

  /// A card was tapped on the reader.
  Future<void> onCardValue(String raw) async {
    if (phase == SalePhase.entry) {
      _toast('Enter the amount first, then tap the card');
      return;
    }
    if (phase != SalePhase.awaiting || lookingUpCard) return;
    if (kind == SaleKind.cashWithdraw) {
      _toast(fingerOnly);
      return;
    }
    final card = CardRead.parse(raw);
    if (card.key.isEmpty) return;

    final local = _store.byCard(card);
    if (local != null) {
      _matched(local, Txn.refCard);
      return;
    }

    // Not one of this school's cards. Ask the server who it belongs to.
    lookingUpCard = true;
    status = 'Reading card...';
    notifyListeners();
    final forAmount = amount;
    Student? remote;
    try {
      remote = await _s.api.cardLookup(card.key);
    } catch (_) {
      remote = null;
    }
    if (_disposed) return;
    lookingUpCard = false;
    if (phase != SalePhase.awaiting || amount != forAmount) return;
    if (remote == null) {
      status = 'Card not recognised. Try again or use fingerprint.';
      _toast('Card not found');
      notifyListeners();
      return;
    }
    _matched(remote, Txn.refCard);
  }

  void _matched(Student found, String how) {
    student = found;
    ref = how;
    liveBalance = null;
    final theirs = found.activeSchoolID;
    final ours = _session.schoolID;
    warning = (theirs.isNotEmpty && ours.isNotEmpty && theirs != ours)
        ? '${found.fullName} is enrolled at '
              '${found.activeSchoolName.isEmpty ? theirs : found.activeSchoolName}, '
              'not at ${_session.schoolName.isEmpty ? ours : _session.schoolName}.'
        : null;
    phase = SalePhase.confirm;
    _refreshBalance(found.id);
    _changed();
  }

  /// The balance on the device may be minutes old; fetch the real one while
  /// the vendor reads the name. It never delays the sale.
  Future<void> _refreshBalance(String studentID) async {
    final fresh = await _s.data.studentBalance(studentID);
    if (_disposed || fresh == null) return;
    if (student?.id != studentID || phase != SalePhase.confirm) return;
    liveBalance = fresh;
    _changed();
  }

  /// "Moved Here" on the Different School box: the student now studies at
  /// this school. Returns true once they have been moved; the sale then goes
  /// on as for any student of this school.
  Future<bool> transferHere() async {
    final s = student;
    if (phase != SalePhase.confirm || s == null || warning == null) {
      return false;
    }
    if (transferring) return false;
    transferring = true;
    status = 'Moving student to this school...';
    notifyListeners();
    try {
      final moved = await _s.data.transferStudent(
        student: s,
        session: _session,
      );
      if (_disposed) return false;
      student = moved;
      warning = null;
      _toast('${moved.fullName} moved to ${_session.schoolName}');
      return true;
    } on AppError catch (e) {
      _toast('Could not move the student: ${e.message}');
      return false;
    } catch (e) {
      _toast('Could not move the student: $e');
      return false;
    } finally {
      transferring = false;
      if (!_disposed) notifyListeners();
    }
  }

  // ── Charging ──

  Future<void> confirm() async {
    // The phase flips before anything is awaited, so a second tap (or a
    // second finger) finds nothing left to confirm.
    if (phase != SalePhase.confirm || student == null) return;
    phase = SalePhase.processing;
    _requestId = const Uuid().v4();
    _resent = false;
    _changed();
    await _send();
  }

  /// The request for this kind; the same id every time it is sent.
  Future<PurchaseResult> _call() {
    final id = student!.id;
    switch (kind) {
      case SaleKind.sale:
        return _s.api.purchase(
          studentID: id,
          vendorID: _session.vendorID,
          amount: amount,
          ref: ref,
          requestId: _requestId,
          attendantID: _session.attendantID,
        );
      case SaleKind.cashDeposit:
        return _s.api.cashDeposit(
          studentID: id,
          vendorID: _session.vendorID,
          amount: amount,
          ref: ref,
          requestId: _requestId,
          attendantID: _session.attendantID,
        );
      case SaleKind.cashWithdraw:
        return _s.api.cashWithdraw(
          studentID: id,
          vendorID: _session.vendorID,
          amount: amount,
          requestId: _requestId,
          attendantID: _session.attendantID,
        );
    }
  }

  /// Where the server files this kind of request, to ask what became of it.
  String get _scope => switch (kind) {
    SaleKind.sale => 'purchase',
    SaleKind.cashDeposit => 'cashdeposit',
    SaleKind.cashWithdraw => 'cashwithdraw',
  };

  Future<void> _send() async {
    try {
      final r = await _call();
      _succeed(r);
    } on AppError catch (e) {
      if (e.uncertain) {
        await _settle();
      } else {
        _fail(e.message);
      }
    } catch (_) {
      await _settle();
    }
  }

  /// The answer never arrived. Ask the server what became of this sale
  /// instead of charging again.
  Future<void> _settle() async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (_disposed) return;
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 2));
      RequestStatus answer;
      try {
        answer = await _s.api.requestStatus(_scope, _requestId);
      } catch (_) {
        continue; // still offline; try again
      }
      switch (answer.state) {
        case RequestState.done:
          if (answer.result['success'] == true) {
            _succeed(PurchaseResult.fromJson(answer.result, amount));
          } else {
            _fail('${answer.result['message'] ?? 'The sale was refused'}');
          }
          return;
        case RequestState.processing:
          continue;
        case RequestState.unknown:
          // The server never saw it, so nothing was taken. Sending the same
          // sale id again is safe: if the first copy does turn up late, the
          // server answers the second with the first one's result.
          if (_resent) {
            _fail(
              'The sale did not reach the server. '
              'The student was not charged.',
            );
            return;
          }
          _resent = true;
          try {
            _succeed(await _call());
            return;
          } on AppError catch (e) {
            if (!e.uncertain) {
              _fail(e.message);
              return;
            }
          } catch (_) {}
          continue;
        case RequestState.cannotTell:
          _unsure();
          return;
      }
    }
    _unsure();
  }

  /// "Check Again" on the not-confirmed screen.
  Future<void> checkAgain() async {
    if (phase != SalePhase.unsure) return;
    phase = SalePhase.processing;
    _changed();
    await _settle();
  }

  void _succeed(PurchaseResult r) {
    if (_disposed) return;
    result = r;
    switch (kind) {
      case SaleKind.sale:
        resultText = 'Payment of ${ugx(amount)} successful!';
        if (r.totalCharge > 0) resultText += '\nCharge: ${ugx(r.totalCharge)}';
      case SaleKind.cashDeposit:
        resultText =
            'Cash deposit of ${ugx(amount)} successful!\n'
            'Keep the student\'s ${ugx(amount)} cash.';
      case SaleKind.cashWithdraw:
        resultText =
            'Cash withdrawal of ${ugx(amount)} successful!\n'
            'Give the student ${ugx(amount)} cash.';
    }
    phase = SalePhase.success;
    final s = student;
    if (s != null) _store.applyBalance(s.id, r.newBalance);
    _addMissingMarks(r);
    _changed();
  }

  /// A server that does not know about attendants or visitors yet records
  /// the sale without them; the till adds them so History is still right.
  void _addMissingMarks(PurchaseResult r) {
    final fields = <String, Object?>{
      if (_session.isAttendant && r.attendantID.isEmpty) ...{
        'attendantID': _session.attendantID,
        'attendantName': _session.attendantName,
      },
      if (warning != null && !r.visitor) ...{
        'visitor': true,
        'saleSchoolID': _session.schoolID,
        'saleSchoolName': _session.schoolName,
      },
    };
    if (fields.isEmpty || r.transactionId.isEmpty) return;
    unawaited(
      _s.data
          .tagTransaction(
            transactionId: r.transactionId,
            studentID: student?.id ?? '',
            fields: fields,
          )
          .catchError((Object _) {}),
    );
  }

  void _fail(String message) {
    if (_disposed) return;
    resultText = message;
    phase = SalePhase.failed;
    _changed();
  }

  void _unsure() {
    if (_disposed) return;
    resultText =
        'Could not confirm this payment.\n'
        'Do not charge again yet. Check Again, or look in History.';
    phase = SalePhase.unsure;
    _changed();
  }

  // ── Starting over ──

  void newSale() {
    if (phase == SalePhase.processing) return;
    phase = SalePhase.entry;
    kind = SaleKind.sale;
    amountText = '';
    amount = 0;
    cardInput = '';
    status = placeFinger;
    student = null;
    fee = null;
    liveBalance = null;
    warning = null;
    lookingUpCard = false;
    transferring = false;
    resultText = '';
    result = null;
    _changed();
  }

  // ── The student's screen ──

  void _changed() {
    if (_disposed) return;
    _showCustomer();
    notifyListeners();
  }

  void _showCustomer() {
    CustomerView make(
      CustomerPhase p, {
      double? balance,
      String message = '',
      double? charge,
    }) => CustomerView(
      phase: p,
      kind: kind,
      vendorName: _session.vendorName,
      schoolName: _session.schoolName,
      studentName: student?.fullName ?? '',
      amount: amount,
      charge: charge ?? chargeShown,
      balance: balance,
      message: message,
      bursar: _session.isBursar,
    );

    final view = switch (phase) {
      SalePhase.entry => make(CustomerPhase.idle),
      SalePhase.awaiting => make(CustomerPhase.pay),
      SalePhase.confirm => make(CustomerPhase.confirm, balance: balanceShown),
      SalePhase.processing => make(CustomerPhase.processing),
      SalePhase.success => make(
        CustomerPhase.paid,
        balance: result?.newBalance,
        charge: result?.totalCharge,
      ),
      SalePhase.failed => make(
        CustomerPhase.failed,
        message: resultText,
        balance: student == null ? null : balanceShown,
      ),
      SalePhase.unsure => make(
        CustomerPhase.failed,
        message:
            'Please wait. The ${_session.ownerWord} is checking this payment.',
      ),
    };
    _s.customer.show(view);
  }

  @override
  void dispose() {
    _disposed = true;
    _readerSub?.cancel();
    _cardSub?.cancel();
    _toasts.close();
    super.dispose();
  }
}
