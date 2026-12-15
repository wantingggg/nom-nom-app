import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';
import 'login_screen.dart';

/// Why the user is being asked to verify their email. It decides the wording
/// and whether the resend cooldown starts straight away.
enum VerifyEmailReason {
  /// The account was just created and Firebase accepted the verification
  /// email request.
  registered,

  /// The account was just created but the verification email request failed.
  registeredSendFailed,

  /// An existing, unverified account tried to log in. No email was sent.
  unverifiedLogin,
}

/// Requests a new verification email for the signed-in user. Throws
/// [AuthException] with a message that is ready to show.
typedef VerificationEmailSender = Future<void> Function();

/// Asks the user to verify their email before using Nom Nom. Opening this
/// screen never sends an email; only the Resend button does. Leaving it in any
/// way (Back to Login, the back arrow or system back) signs the unverified
/// session out and returns to Login, where the existing verification check
/// still runs.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({
    super.key,
    required this.email,
    required this.reason,
    this.sendVerification,
    this.signOut,
  });

  static const resendCooldown = Duration(seconds: 60);

  final String email;
  final VerifyEmailReason reason;

  /// Test seam; defaults to [AuthService.resendEmailVerification].
  final VerificationEmailSender? sendVerification;

  /// Test seam; defaults to [AuthService.signOut].
  final Future<void> Function()? signOut;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  Timer? _timer;
  int _secondsLeft = 0;
  bool _resending = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    // The sign-up email was requested moments ago, so wait before offering
    // another. For an unverified login nothing was sent just now.
    if (widget.reason == VerifyEmailReason.registered) _startCooldown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    _secondsLeft = VerifyEmailScreen.resendCooldown.inSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _secondsLeft = _secondsLeft > 0 ? _secondsLeft - 1 : 0);
      if (_secondsLeft == 0) timer.cancel();
    });
  }

  Future<void> _resend() async {
    if (_resending || _leaving || _secondsLeft > 0) return;
    final sender =
        widget.sendVerification ?? AuthService().resendEmailVerification;
    setState(() => _resending = true);
    String message;
    try {
      await sender();
      message =
          'We have sent a new verification link. '
          'It may take a few minutes to arrive.';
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

  Future<void> _backToLogin() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    _timer?.cancel();
    try {
      await (widget.signOut ?? AuthService().signOut)();
    } catch (_) {
      // Login signs in again and re-checks verification, so a failed sign-out
      // cannot let the unverified session through.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => route.isFirst,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canResend = !_resending && !_leaving && _secondsLeft == 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToLogin();
      },
      child: Scaffold(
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
                        key: const Key('verify-email-back'),
                        tooltip: 'Back to login',
                        onPressed: _leaving ? null : _backToLogin,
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
                          child: const NomNomVerifyEmailMascot(size: 112),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Verify your email',
                          textAlign: TextAlign.center,
                          style: AppTheme.splashTitle,
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: 300,
                          child: _Message(
                            email: widget.email,
                            reason: widget.reason,
                          ),
                        ),
                        if (widget.reason !=
                            VerifyEmailReason.registeredSendFailed) ...[
                          const SizedBox(height: 24),
                          const _SpamReminder(),
                        ],
                      ],
                    ),
                    Column(
                      children: [
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                            key: const Key('verify-email-back-to-login'),
                            onPressed: _leaving ? null : _backToLogin,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.brown,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: AppTheme.brown
                                  .withValues(alpha: 0.6),
                              disabledForegroundColor: Colors.white,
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
                          key: const Key('resend-verification-email'),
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
                                      ? 'Resend verification email in '
                                            '${_secondsLeft}s'
                                      : 'Resend verification email',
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
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.email, required this.reason});

  final String email;
  final VerifyEmailReason reason;

  @override
  Widget build(BuildContext context) {
    final emailSpan = TextSpan(
      text: email,
      style: const TextStyle(
        fontWeight: FontWeight.w600,
        color: AppTheme.darkText,
      ),
    );
    final List<InlineSpan> spans = switch (reason) {
      VerifyEmailReason.registered => [
        const TextSpan(text: 'We have sent a verification link to '),
        emailSpan,
        const TextSpan(
          text:
              '. Please check your inbox and follow the link to verify '
              'your account.',
        ),
      ],
      VerifyEmailReason.registeredSendFailed => [
        const TextSpan(
          text:
              'Your account has been created, but we could not send the '
              'verification email to ',
        ),
        emailSpan,
        const TextSpan(
          text: '. Please tap Resend verification email to try again.',
        ),
      ],
      VerifyEmailReason.unverifiedLogin => [
        const TextSpan(text: 'The email address '),
        emailSpan,
        const TextSpan(
          text:
              ' has not been verified yet. Please follow the verification '
              'link in the email we sent you, or request a new one below.',
        ),
      ],
    };
    return Text.rich(
      TextSpan(children: spans),
      key: const Key('verify-email-message'),
      textAlign: TextAlign.center,
      style: AppTheme.splashDescription,
    );
  }
}

class _SpamReminder extends StatelessWidget {
  const _SpamReminder();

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
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Didn’t receive the email?',
            style: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.brown,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'Please check your spam or junk folder before requesting '
            'another email.',
            style: TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 13,
              height: 1.45,
              color: Color(0xFF475569),
            ),
          ),
        ],
      ),
    );
  }
}
