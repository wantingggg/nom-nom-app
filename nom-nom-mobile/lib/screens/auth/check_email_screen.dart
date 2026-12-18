import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import 'forgot_password_screen.dart';

/// Shown after a password reset email is requested. The reset itself happens
/// in the browser, on whichever page the project's email action URL points to
/// (Firebase's default page today, the Nom Nom page later), so the wording
/// stays neutral. The user then returns to the app manually and logs in.
class CheckEmailScreen extends StatefulWidget {
  const CheckEmailScreen({
    super.key,
    required this.email,
    required this.sendReset,
  });

  static const resendCooldown = Duration(seconds: 60);

  final String email;
  final PasswordResetSender sendReset;

  @override
  State<CheckEmailScreen> createState() => _CheckEmailScreenState();
}

class _CheckEmailScreenState extends State<CheckEmailScreen> {
  Timer? _timer;
  int _secondsLeft = 0;
  bool _resending = false;

  @override
  void initState() {
    super.initState();
    _startCooldown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    _secondsLeft = CheckEmailScreen.resendCooldown.inSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _secondsLeft = _secondsLeft > 0 ? _secondsLeft - 1 : 0);
      if (_secondsLeft == 0) timer.cancel();
    });
  }

  Future<void> _resend() async {
    if (_resending || _secondsLeft > 0) return;
    setState(() => _resending = true);
    String message;
    try {
      await widget.sendReset(widget.email);
      message = 'If an account exists, a new reset link is on its way.';
      if (mounted) setState(_startCooldown);
    } on AuthException catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Something went wrong. Please try again.';
    } finally {
      if (mounted) setState(() => _resending = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final canResend = !_resending && _secondsLeft == 0;
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 32,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      tooltip: 'Back to login',
                      onPressed: () => Navigator.of(context).pop(),
                      style: IconButton.styleFrom(
                        foregroundColor: AppTheme.brown,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                  Column(
                    children: [
                      Container(
                        width: 136,
                        height: 136,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF9EB),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFFF4D998)),
                        ),
                        child: const NomNomForgotPasswordMascot(),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'Check your email',
                        textAlign: TextAlign.center,
                        style: AppTheme.splashTitle,
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: 300,
                        child: Text(
                          'If an account exists for ${widget.email}, '
                          'we have sent a link to reset your password.',
                          key: const Key('check-email-message'),
                          textAlign: TextAlign.center,
                          style: AppTheme.splashDescription,
                        ),
                      ),
                      const SizedBox(height: 24),
                      const _Steps(),
                      const SizedBox(height: 14),
                      const Text(
                        'Can’t find it? Check your spam or junk folder.',
                        textAlign: TextAlign.center,
                        style: AppTheme.splashDescription,
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                          key: const Key('back-to-login'),
                          onPressed: () => Navigator.of(context).pop(),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.brown,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                            textStyle: AppTheme.primaryButtonLabel,
                          ),
                          child: const Text('Back to Login'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('resend-reset-link'),
                        onPressed: canResend ? _resend : null,
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.brown,
                          textStyle: AppTheme.secondaryButtonLabel,
                        ),
                        child: _resending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppTheme.brown,
                                ),
                              )
                            : Text(
                                _secondsLeft > 0
                                    ? 'Resend link in ${_secondsLeft}s'
                                    : 'Resend link',
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps();

  static const _steps = [
    'Open the email and tap the reset link.',
    'Choose a new password on the password reset page in your browser.',
    'Come back to the Nom Nom app and log in with your new password.',
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFCF7),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF4D998)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _steps.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFF9EB),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.brown,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _steps[i],
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 13,
                        height: 1.45,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
