import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../widgets/keyboard_dismiss_area.dart';
import '../../widgets/nom_nom_mascot.dart';
import 'login_screen.dart';
import '../../services/auth_service.dart';
import '../../services/user_profile_service.dart';
import '../../widgets/nom_nom_message_dialog.dart';
import 'verify_email_screen.dart';

/// Creates the account and requests the verification email. Throws
/// [AuthException] when the account could not be created.
typedef RegisterAccount =
    Future<SignUpResult> Function({
      required String username,
      required String email,
      required String password,
    });

class SignupScreen extends StatefulWidget {
  const SignupScreen({
    this.initialCuisinePreferences = const [],
    this.initialHalalRequired = false,
    this.registerAccount,
    this.saveInitialPreferences,
    super.key,
  });

  final List<String> initialCuisinePreferences;
  final bool initialHalalRequired;

  /// Test seam; defaults to [AuthService.signUp].
  final RegisterAccount? registerAccount;

  /// Test seam; defaults to saving the preferences chosen before sign-up with
  /// [UserProfileService.saveFoodPreferences].
  final Future<void> Function()? saveInitialPreferences;

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isPasswordObscured = true;
  bool _isConfirmPasswordObscured = true;
  bool _rememberMe = false;
  bool _submitting = false;
  bool _showingError = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _signUp() async {
    if (_submitting || _showingError) return;
    if (!_formKey.currentState!.validate()) return;

    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim();
    setState(() => _submitting = true);

    final SignUpResult result;
    try {
      result = await (widget.registerAccount ?? AuthService().signUp)(
        username: _usernameController.text,
        email: email,
        password: _passwordController.text,
      );
    } on AuthException catch (error) {
      _showError(error.message);
      return;
    } catch (_) {
      _showError('Something went wrong. Please try again.');
      return;
    }

    // The account now exists, so the user always continues to verification,
    // even if saving the starting preferences fails (they can be set again
    // from Profile).
    try {
      await (widget.saveInitialPreferences ?? _saveInitialPreferences)();
    } catch (_) {}

    if (!mounted) return;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => VerifyEmailScreen(
          email: result.user.email ?? email,
          reason: result.verificationEmailRequested
              ? VerifyEmailReason.registered
              : VerifyEmailReason.registeredSendFailed,
        ),
      ),
      (route) => route.isFirst,
    );
  }

  Future<void> _saveInitialPreferences() {
    return UserProfileService().saveFoodPreferences(
      halalRequired: widget.initialHalalRequired,
      cuisinePreferences: widget.initialCuisinePreferences,
      dietaryPreferences: const [],
    );
  }

  /// One dialog at a time; OK only closes it and the form keeps its input.
  Future<void> _showError(String message) async {
    if (!mounted) return;
    setState(() => _submitting = false);
    if (_showingError) return;
    _showingError = true;
    try {
      await showNomNomMessageDialog(
        context,
        title: 'Registration failed',
        message: message,
        buttonLabel: 'OK',
      );
    } finally {
      _showingError = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: KeyboardDismissSafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            children: [
              // const _WelcomeHeader(),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Column(
                    children: [
                      const _MascotHero(),
                      const SizedBox(height: 12),
                      const _WelcomeTitle(),
                      const SizedBox(height: 12),
                      const SizedBox(
                        width: 300,
                        child: Text(
                          'Come & discover food that matches your taste and preferences with Nom Nom!',
                          textAlign: TextAlign.center,
                          style: AppTheme.splashDescription,
                        ),
                      ),

                      _SignUpForm(
                        formKey: _formKey,
                        usernameController: _usernameController,
                        emailController: _emailController,
                        passwordController: _passwordController,
                        confirmPasswordController: _confirmPasswordController,
                        isPasswordObscured: _isPasswordObscured,
                        isConfirmPasswordObscured: _isConfirmPasswordObscured,
                        rememberMe: _rememberMe,
                        isSubmitting: _submitting,
                        onTogglePasswordVisibility: () {
                          setState(() {
                            _isPasswordObscured = !_isPasswordObscured;
                          });
                        },
                        onToggleConfirmPasswordVisibility: () {
                          setState(() {
                            _isConfirmPasswordObscured =
                                !_isConfirmPasswordObscured;
                          });
                        },
                        onRememberMeChanged: (value) {
                          setState(() {
                            _rememberMe = value ?? false;
                          });
                        },
                        onSignUp: _signUp,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// class _WelcomeHeader extends StatelessWidget {
//   const _WelcomeHeader();

//   @override
//   Widget build(BuildContext context) {
//     return Row(
//       children: [
//         Container(
//           padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
//           decoration: BoxDecoration(shape: BoxShape.circle),
//           child: Row(
//             mainAxisSize: MainAxisSize.min,
//             children: [
//               IconButton(
//                 onPressed: () {
//                   Navigator.of(context).pop();
//                 },
//                 style: ButtonStyle(
//                   foregroundColor: WidgetStateProperty.resolveWith((states) {
//                     if (states.contains(WidgetState.hovered)) {
//                       return const Color(0xFFD97706);
//                     }
//                     return const Color(0xFF92400E);
//                   }),
//                   overlayColor: const WidgetStatePropertyAll(
//                     Colors.transparent,
//                   ),
//                 ),
//                 icon: const Icon(Icons.arrow_back, size: 20),
//               ),
//               const SizedBox(width: 5),
//             ],
//           ),
//         ),
//       ],
//     );
//   }
// }

class _WelcomeTitle extends StatelessWidget {
  const _WelcomeTitle();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          'Sign up to Nom Nom',
          style: AppTheme.brandName.copyWith(
            fontSize: 24,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

class _MascotHero extends StatelessWidget {
  const _MascotHero();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 128,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Container(
            width: 112,
            height: 112,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFFFFFFF),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFF4D998)),
            ),
            child: const NomNomMascot(size: 92),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3D6),
                  border: Border.all(color: const Color(0xFFF4CF7D)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      color: Color(0xFFF0A523),
                      size: 15,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Hi welcome to Nom Nom!',
                      style: AppTheme.mascotGreeting.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SignUpForm extends StatelessWidget {
  const _SignUpForm({
    required this.formKey,
    required this.usernameController,
    required this.emailController,
    required this.passwordController,
    required this.confirmPasswordController,
    required this.isPasswordObscured,
    required this.isConfirmPasswordObscured,
    required this.rememberMe,
    required this.isSubmitting,
    required this.onTogglePasswordVisibility,
    required this.onToggleConfirmPasswordVisibility,
    required this.onRememberMeChanged,
    required this.onSignUp,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController usernameController;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final TextEditingController confirmPasswordController;
  final bool isPasswordObscured;
  final bool isConfirmPasswordObscured;
  final bool rememberMe;
  final bool isSubmitting;
  final VoidCallback onTogglePasswordVisibility;
  final VoidCallback onToggleConfirmPasswordVisibility;
  final ValueChanged<bool?> onRememberMeChanged;
  final VoidCallback onSignUp;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: Column(
        children: [
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Username',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: Color(0xFF475569),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: usernameController,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 14,
            ),
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) {
              final username = value?.trim() ?? '';
              if (username.isEmpty) {
                return 'Enter your username';
              }
              return null;
            },
            decoration: _inputDecoration(
              hintText: 'Enter your username',
              prefixIcon: Icons.person_outline,
            ),
          ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Email Address',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: Color(0xFF475569),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: emailController,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 14,
            ),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) {
              final email = value?.trim() ?? '';
              if (email.isEmpty) {
                return 'Enter your email address';
              }
              if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
                return 'Enter a valid email address';
              }
              return null;
            },
            decoration: _inputDecoration(
              hintText: 'you@example.com',
              prefixIcon: Icons.email_outlined,
            ),
          ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Password',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: Color(0xFF475569),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: passwordController,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 14,
            ),
            obscureText: isPasswordObscured,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => onSignUp(),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Enter your password';
              }
              return null;
            },
            decoration: _inputDecoration(
              hintText: 'Enter your password',
              prefixIcon: Icons.lock_outline,
              suffixIcon: IconButton(
                onPressed: onTogglePasswordVisibility,
                style: ButtonStyle(
                  foregroundColor: WidgetStateColor.resolveWith((states) {
                    if (states.contains(WidgetState.hovered)) {
                      return const Color(0xFF616161);
                    }
                    return const Color(0xFF9E9E9E);
                  }),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                ),
                icon: Icon(
                  size: 18,
                  isPasswordObscured
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Confirm Password',
              style: TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: Color(0xFF475569),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: confirmPasswordController,
            style: const TextStyle(
              fontFamily: AppTheme.poppinsFont,
              fontSize: 14,
            ),
            obscureText: isConfirmPasswordObscured,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => onSignUp(),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Confirm your password';
              }
              if (value != passwordController.text) {
                return 'Passwords do not match';
              }
              return null;
            },
            decoration: _inputDecoration(
              hintText: 'Confirm your password',
              prefixIcon: Icons.lock_outline,
              suffixIcon: IconButton(
                onPressed: onToggleConfirmPasswordVisibility,
                style: ButtonStyle(
                  foregroundColor: WidgetStateColor.resolveWith((states) {
                    if (states.contains(WidgetState.hovered)) {
                      return const Color(0xFF616161);
                    }
                    return const Color(0xFF9E9E9E);
                  }),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                ),
                icon: Icon(
                  size: 18,
                  isConfirmPasswordObscured
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              key: const Key('sign-up-button'),
              onPressed: isSubmitting ? null : onSignUp,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppTheme.brown.withValues(alpha: 0.6),
                disabledForegroundColor: Colors.white,
                elevation: 3,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                textStyle: AppTheme.primaryButtonLabel,
              ),
              child: isSubmitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.brown,
                        backgroundColor: Colors.white,
                      ),
                    )
                  : const Text('Sign Up'),
            ),
          ),
          const SizedBox(height: 12),
          const _ExistingAccountLink(),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hintText,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(20),
      borderSide: const BorderSide(color: Color(0xFFF4D998)),
    );

    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(
        fontFamily: AppTheme.poppinsFont,
        fontSize: 14,
        color: AppTheme.mutedText,
      ),
      prefixIcon: Icon(prefixIcon, color: AppTheme.brown, size: 20),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: AppTheme.background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: AppTheme.brown, width: 1.5),
      ),
      errorBorder: border.copyWith(
        borderSide: const BorderSide(color: Color(0xFFB91C1C)),
      ),
      focusedErrorBorder: border.copyWith(
        borderSide: const BorderSide(color: Color(0xFFB91C1C), width: 1.5),
      ),
      errorStyle: const TextStyle(fontSize: 12),
    );
  }
}

class _ExistingAccountLink extends StatelessWidget {
  const _ExistingAccountLink();

  @override
  Widget build(BuildContext context) {
    // Moves the link below the question when large text needs the room.
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Already have an account?',
          style: TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 13,
            color: AppTheme.mutedText,
          ),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
          },
          style: ButtonStyle(
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.hovered)) {
                return const Color(0xFFA85519);
              }
              return AppTheme.brown;
            }),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            minimumSize: const WidgetStatePropertyAll(Size.zero),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: const WidgetStatePropertyAll(
              TextStyle(
                fontFamily: AppTheme.poppinsFont,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ),
          child: const Text(' Log in'),
        ),
      ],
    );
  }
}
