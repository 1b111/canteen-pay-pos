import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// Sign in. Same box, same order and same words as the previous app.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.app});
  final AppState app;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  Role _role = Role.vendor;
  bool _busy = false;
  String _error = '';

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy) return;
    if (_phone.text.trim().isEmpty) {
      setState(() => _error = 'Enter your phone number');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final options = await widget.app.login(_role, _phone.text);
      if (options != null && mounted) {
        // This phone works more than one till: pick which one.
        final chosen = await _chooseTill(options);
        if (chosen != null) await widget.app.signInAs(chosen);
      }
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The list of vendors an attendant works for, as the school list of the
  /// field agent's screens.
  Future<Session?> _chooseTill(List<Session> options) {
    return showDialog<Session>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Select Vendor'),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final s in options)
                PosCard(
                  onTap: () => Navigator.pop(ctx, s),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.vendorName,
                              style: TextStyle(
                                color: C.text,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.schoolName,
                              style: TextStyle(color: C.text2, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        s.isAttendant
                            ? 'ATTENDANT'
                            : s.isBursar
                            ? 'BURSAR'
                            : 'VENDOR',
                        style: TextStyle(
                          color: C.accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CANCEL'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vendor = _role == Role.vendor;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                child: Container(
                  width: 360,
                  color: C.surface,
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'CANTEEN PAY',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: C.text,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Sign in to continue',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: C.text2, fontSize: 13),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: PosButton(
                              'Vendor',
                              onTap: () => setState(() => _role = Role.vendor),
                              fill: vendor ? C.accent : C.surface,
                              textColor: vendor ? C.onFill : C.text2,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: PosButton(
                              'Field Agent',
                              onTap: () => setState(() => _role = Role.agent),
                              fill: vendor ? C.surface : C.accent,
                              stroke: C.surfaceVariant,
                              textColor: vendor ? C.text2 : C.onFill,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
                          LengthLimitingTextInputFormatter(16),
                        ],
                        style: TextStyle(color: C.text, fontSize: 16),
                        decoration: const InputDecoration(
                          labelText: 'Phone Number (e.g. 0772123456)',
                        ),
                        onSubmitted: (_) => _login(),
                      ),
                      const SizedBox(height: 20),
                      PosButton.filled(
                        'Sign In',
                        onTap: _busy ? null : _login,
                        height: 52,
                        bold: true,
                      ),
                      if (_busy)
                        Padding(
                          padding: EdgeInsets.only(top: 16),
                          child: SizedBox(
                            height: 4,
                            child: LinearProgressIndicator(
                              color: C.accent,
                              backgroundColor: C.surfaceVariant,
                            ),
                          ),
                        ),
                      if (_error.isNotEmpty && !_busy)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _error,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: C.red, fontSize: 13),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const Positioned(top: 8, right: 8, child: ThemeToggle()),
          ],
        ),
      ),
    );
  }
}
