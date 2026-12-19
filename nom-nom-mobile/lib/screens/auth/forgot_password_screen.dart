import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../services/auth_service.dart';
import '../../widgets/keyboard_dismiss_area.dart';
import '../../widgets/nom_nom_mascot.dart';
import 'check_email_screen.dart';

/// Sends a password reset email for [email]. Throws [AuthException] with a
/// message that is ready to show.
typedef PasswordResetSender = Future<void> Function(String email);

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.sendReset});

  /// Test seam; defaults to [AuthService.sendPasswordReset].
  final PasswordResetSender? sendReset;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  PasswordResetSender get _sender =>
      widget.sendReset ?? AuthService().sendPasswordReset;

  Future<void> _sendLink() async {
    if (_sending || !_formKey.currentState!.validate()) return;

    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim();
    final sender = _sender;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await sender(email);
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Something went wrong. Please try again.');
      }
      return;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => CheckEmailScreen(email: email, sendReset: sender),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: KeyboardDismissSafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                        'Reset your password',
                        textAlign: TextAlign.center,
                        style: AppTheme.splashTitle,
                      ),
                      const SizedBox(height: 10),
                      const SizedBox(
                        width: 290,
                        child: Text(
                          'Enter your email address and we will send you a link to reset your password.',
                          textAlign: TextAlign.center,
                          style: AppTheme.splashDescription,
                        ),
                      ),
                      const SizedBox(height: 32),
                      Form(
                        key: _formKey,
                        child: TextFormField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.done,
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          enabled: !_sending,
                          onFieldSubmitted: (_) => _sendLink(),
                          style: const TextStyle(
                            fontFamily: AppTheme.poppinsFont,
                            fontSize: 15,
                            color: AppTheme.darkText,
                          ),
                          validator: (value) {
                            final email = value?.trim() ?? '';
                            if (email.isEmpty) {
                              return 'Enter your email address';
                            }
                            if (!RegExp(
                              r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                            ).hasMatch(email)) {
                              return 'Enter a valid email address';
                            }
                            return null;
                          },
                          decoration: _inputDecoration(
                            hintText: 'you@example.com',
                            icon: Icons.email_outlined,
                          ),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          key: const Key('forgot-password-error'),
                          textAlign: TextAlign.center,
                          style: AppTheme.errorMessage,
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                          onPressed: _sending ? null : _sendLink,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.brown,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                            disabledBackgroundColor: AppTheme.brown.withValues(
                              alpha: 0.6,
                            ),
                            disabledForegroundColor: Colors.white,
                            textStyle: AppTheme.primaryButtonLabel,
                          ),
                          child: _sending
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.brown,
                                    backgroundColor: Colors.white,
                                  ),
                                )
                              : const Text('Send reset link'),
                        ),
                      ),
                    ],
                  ),
                  // Leaves twice as much spare height below as above.
                  const SizedBox.shrink(),
                  const SizedBox.shrink(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hintText,
    required IconData icon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        fontFamily: AppTheme.poppinsFont,
        fontSize: 14,
        color: Color(0xFF94A3B8),
      ),
      prefixIcon: Icon(icon, color: AppTheme.brown, size: 21),
      filled: true,
      fillColor: const Color(0xFFFFFCF7),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: Color(0xFFF4D998)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: Color(0xFFF4D998)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: AppTheme.brown, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: AppTheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: AppTheme.error, width: 1.5),
      ),
    );
  }
}
