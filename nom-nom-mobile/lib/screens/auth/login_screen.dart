import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../widgets/keyboard_dismiss_area.dart';
import '../../widgets/nom_nom_mascot.dart';
import '../../widgets/nom_nom_message_dialog.dart';
import '../../services/auth_service.dart';
import '../../services/location_service.dart';
import '../../services/user_profile_service.dart';
import '../enable_location_screen.dart';
import '../home/home_screen.dart';
import 'forgot_password_screen.dart';
import 'signup_screen.dart';
import 'verify_email_screen.dart';

/// Signs in and returns the user. Throws [AuthException] with a message that
/// is ready to show.
typedef SignInAction =
    Future<User> Function({required String email, required String password});

/// AuthService's message for wrong credentials. The Login dialog adds advice
/// to it; other messages (network, too many attempts…) are shown as they are.
const _credentialErrorMessage = 'Incorrect email or password.';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.signIn});

  /// Test seam; defaults to [AuthService.signIn].
  final SignInAction? signIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isPasswordObscured = true;
  bool _submitting = false;
  bool _showingError = false;
  // bool _rememberMe = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_submitting || _showingError) return;
    if (!_formKey.currentState!.validate()) return;

    FocusScope.of(context).unfocus();
    _submitting = true;

    try {
      final user = await (widget.signIn ?? AuthService().signIn)(
        email: _emailController.text,
        password: _passwordController.text,
      );

      await user.reload();

      if (!mounted) return;

      if (!user.emailVerified) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => VerifyEmailScreen(
              email: user.email ?? _emailController.text.trim(),
              reason: VerifyEmailReason.unverifiedLogin,
            ),
          ),
          (route) => route.isFirst,
        );
        return;
      }

      final profile = await UserProfileService().getCurrentUserProfile();
      final hasCompletedOnboarding = profile['onboardingCompleted'] == true;
      final usesCurrentLocation = profile['useCurrentLocation'] == true;
      // Intentional: while current location is off, or its permission is
      // missing, every login offers it. Skip keeps the saved preferences.
      final shouldShowLocationScreen =
          !hasCompletedOnboarding ||
          !usesCurrentLocation ||
          !await _hasLocationAccess();

      if (!mounted) return;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => shouldShowLocationScreen
              ? EnableLocationScreen(isOnboarding: !hasCompletedOnboarding)
              : const HomeScreen(),
        ),
      );
    } on AuthException catch (error) {
      _submitting = false;
      await _showLoginError(error.message);
    } finally {
      _submitting = false;
    }
  }

  /// An unreadable permission counts as not granted, so it cannot stop login.
  Future<bool> _hasLocationAccess() async {
    try {
      return await LocationService().hasCurrentLocationAccess();
    } catch (_) {
      return false;
    }
  }

  /// One dialog at a time. Try Again only closes it; the email stays filled
  /// in and nothing is sent again.
  Future<void> _showLoginError(String message) async {
    if (!mounted || _showingError) return;
    _showingError = true;
    try {
      await showNomNomMessageDialog(
        context,
        title: 'Login failed',
        message: message == _credentialErrorMessage
            ? '$message Please check your details and try again.'
            : message,
        buttonLabel: 'Try Again',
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
                        width: 260,
                        child: Text(
                          'Continue discovering food that matches your taste and preferences with Nom Nom!',
                          textAlign: TextAlign.center,
                          style: AppTheme.splashDescription,
                        ),
                      ),

                      _LoginForm(
                        formKey: _formKey,
                        emailController: _emailController,
                        passwordController: _passwordController,
                        isPasswordObscured: _isPasswordObscured,
                        // rememberMe: _rememberMe,
                        onTogglePasswordVisibility: () {
                          setState(() {
                            _isPasswordObscured = !_isPasswordObscured;
                          });
                        },
                        // onRememberMeChanged: (value) {
                        //   setState(() {
                        //     _rememberMe = value ?? false;
                        //   });
                        // },
                        onLogin: _login,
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
          'Sign in to Nom Nom',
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
                      'Welcome back to Nom Nom!',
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

class _LoginForm extends StatelessWidget {
  const _LoginForm({
    required this.formKey,
    required this.emailController,
    required this.passwordController,
    required this.isPasswordObscured,
    // required this.rememberMe,
    required this.onTogglePasswordVisibility,
    // required this.onRememberMeChanged,
    required this.onLogin,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool isPasswordObscured;
  // final bool rememberMe;
  final VoidCallback onTogglePasswordVisibility;
  // final ValueChanged<bool?> onRememberMeChanged;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: Column(
        children: [
          const SizedBox(height: 32),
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
            onFieldSubmitted: (_) => onLogin(),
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
          const SizedBox(height: 10),
          Row(
            children: [
              // Checkbox(
              //   value: rememberMe,
              //   onChanged: onRememberMeChanged,
              //   activeColor: AppTheme.brown,
              //   visualDensity: VisualDensity.compact,
              // ),
              // const Text(
              //   'Remember me',
              //   style: TextStyle(
              //     fontFamily: AppTheme.poppinsFont,
              //     fontSize: 13,
              //     color: AppTheme.mutedText,
              //   ),
              // ),
              const Spacer(),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ForgotPasswordScreen(),
                    ),
                  );
                },
                style: ButtonStyle(
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.hovered)) {
                      return const Color(0xFFA85519);
                    }
                    return AppTheme.brown;
                  }),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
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
                child: const Text('Forgot password?'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: onLogin,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.brown,
                foregroundColor: Colors.white,
                elevation: 3,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                textStyle: AppTheme.primaryButtonLabel,
              ),
              child: const Text('Login'),
            ),
          ),
          const SizedBox(height: 12),
          // Moves the link below the question when large text needs the room.
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'New to Nom Nom? ',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 13,
                  color: AppTheme.mutedText,
                ),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SignupScreen()),
                  );
                },
                style: ButtonStyle(
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.hovered)) {
                      return const Color(0xFFA85519);
                    }
                    return AppTheme.brown;
                  }),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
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
                child: const Text('Create an account'),
              ),
            ],
          ),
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
      errorStyle: const TextStyle(fontFamily: AppTheme.poppinsFont, fontSize: 12),
    );
  }
}