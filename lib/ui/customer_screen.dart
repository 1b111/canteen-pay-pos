import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../services/services.dart';
import 'theme.dart';

/// What the student sees on the second screen: the amount, what is happening,
/// and their balance. New, so it borrows everything from the till: the same
/// dark background, the same blue "UGX", the same tick and cross, the same
/// words.
class CustomerScreen extends StatelessWidget {
  const CustomerScreen({super.key, required this.view});
  final CustomerView view;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: C.bg,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              height: 56,
              color: C.surface,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.centerLeft,
              child: Text(
                [
                  view.vendorName,
                  view.schoolName,
                ].where((p) => p.isNotEmpty).join(' · ').ifEmpty('CANTEEN PAY'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: C.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: _body(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static TextStyle get _label => TextStyle(color: C.text2, fontSize: 22);
  static TextStyle get _strong =>
      TextStyle(color: C.text, fontSize: 36, fontWeight: FontWeight.w700);

  List<Widget> _amount() => [
    Text('UGX', style: TextStyle(color: C.accent, fontSize: 32)),
    Text(
      plain(view.amount),
      style: TextStyle(
        color: C.text,
        fontSize: 120,
        height: 1.1,
        fontWeight: FontWeight.w700,
      ),
    ),
  ];

  List<Widget> _body() {
    final balance = view.balance;
    switch (view.phase) {
      case CustomerPhase.idle:
        return [
          Icon(Icons.fingerprint, color: C.accent, size: 140),
          SizedBox(height: 16),
          Text(
            'CANTEEN PAY',
            style: TextStyle(
              color: C.text,
              fontSize: 48,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 8),
          Text('Fingerprint-Verified Billing', style: _label),
        ];
      case CustomerPhase.pay:
        return [
          Text(switch (view.kind) {
            SaleKind.sale => 'Amount to Pay',
            SaleKind.cashDeposit => 'Cash Deposit',
            SaleKind.cashWithdraw => 'Cash Withdrawal',
          }, style: _label),
          const SizedBox(height: 8),
          ..._amount(),
          const SizedBox(height: 24),
          Text(
            view.kind == SaleKind.cashWithdraw
                ? 'Place finger on the reader'
                : 'Place finger on the reader, or tap your card',
            style: TextStyle(color: C.text2, fontSize: 26),
          ),
        ];
      case CustomerPhase.confirm:
      case CustomerPhase.processing:
        return [
          Text(view.studentName, style: _strong),
          const SizedBox(height: 8),
          ..._amount(),
          const SizedBox(height: 24),
          if (balance != null && view.phase == CustomerPhase.confirm)
            Text(
              'Balance: ${ugx(balance)}',
              style: TextStyle(color: C.text, fontSize: 30),
            ),
          const SizedBox(height: 8),
          Text(
            view.phase == CustomerPhase.confirm
                ? 'Waiting for the ${view.bursar ? 'bursar' : 'vendor'} to confirm...'
                : 'Processing...',
            style: TextStyle(color: C.text2, fontSize: 26),
          ),
        ];
      case CustomerPhase.paid:
        return [
          Icon(Icons.check_circle, color: C.green, size: 160),
          const SizedBox(height: 16),
          Text(switch (view.kind) {
            SaleKind.sale => 'Payment of ${ugx(view.amount)} successful!',
            SaleKind.cashDeposit =>
              'Deposit of ${ugx(view.amount)} successful!',
            SaleKind.cashWithdraw =>
              'Withdrawal of ${ugx(view.amount)} successful!',
          }, style: _strong),
          const SizedBox(height: 16),
          Text(
            [
              view.studentName,
              if (balance != null) 'Bal: ${ugx(balance)}',
            ].where((p) => p.isNotEmpty).join(' • '),
            style: TextStyle(color: C.text, fontSize: 34),
          ),
        ];
      case CustomerPhase.failed:
        return [
          Icon(Icons.cancel, color: C.red, size: 160),
          const SizedBox(height: 16),
          Text(
            view.message.isEmpty ? 'Transaction failed' : view.message,
            textAlign: TextAlign.center,
            style: _strong,
          ),
          const SizedBox(height: 16),
          Text(
            [
              view.studentName,
              if (balance != null) 'Bal: ${ugx(balance)}',
            ].where((p) => p.isNotEmpty).join(' • '),
            style: TextStyle(color: C.text2, fontSize: 30),
          ),
        ];
    }
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The app that runs on the till's second screen. Android starts it there and
/// feeds it one message each time the sale moves on.
class CustomerDisplayApp extends StatefulWidget {
  const CustomerDisplayApp({super.key});

  @override
  State<CustomerDisplayApp> createState() => _CustomerDisplayAppState();
}

class _CustomerDisplayAppState extends State<CustomerDisplayApp> {
  static const _channel = MethodChannel('vaultpos/customer_view');
  CustomerView _view = const CustomerView();

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'show' && call.arguments is Map) {
        setState(() => _view = CustomerView.fromMap(call.arguments as Map));
      }
    });
    // Tells Android this screen is ready for its first message.
    _channel.invokeMethod('ready').catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(body: CustomerScreen(view: _view)),
    );
  }
}
