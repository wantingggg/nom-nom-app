import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import '../../widgets/nom_nom_mascot.dart';

class PersonalInformationScreen extends StatefulWidget {
  const PersonalInformationScreen({super.key});

  @override
  State<PersonalInformationScreen> createState() =>
      _PersonalInformationScreenState();
}

class _PersonalInformationScreenState extends State<PersonalInformationScreen> {
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();

    final user = FirebaseAuth.instance.currentUser;
    _usernameController.text = user?.displayName ?? '';
    _emailController.text = user?.email ?? '';
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _saveChanges() async {
    final user = FirebaseAuth.instance.currentUser;
    final username = _usernameController.text.trim();
    final email = _emailController.text.trim();

    if (user == null || username.isEmpty || email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter both your username and email.')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      var emailVerificationSent = false;

      if (username != user.displayName) {
        await user.updateDisplayName(username);
      }

      if (email != user.email) {
        await user.verifyBeforeUpdateEmail(email);
        emailVerificationSent = true;
      }

      await user.reload();
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            emailVerificationSent
                ? 'Name saved. Check your new email to confirm the change.'
                : 'Personal information saved.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message ?? 'Unable to save changes.')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                style: IconButton.styleFrom(foregroundColor: AppTheme.brown),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(height: 32),
              Text(
                'Personal Information',
                style: AppTheme.brandName.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'The basics that make this account yours.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 24),
              Center(
                child: Container(
                  width: 98,
                  height: 98,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFFACC15),
                      width: 2,
                    ),
                  ),
                  child: const NomNomProfileMascot(size: 54),
                ),
              ),
              const SizedBox(height: 24),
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
                controller: _usernameController,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                ),
                textInputAction: TextInputAction.next,
                decoration: _inputDecoration(
                  hintText: 'Enter your username',
                  prefixIcon: Icons.person_outline,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Email address',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                style: const TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 14,
                ),
                decoration: _inputDecoration(
                  hintText: 'Enter your email address',
                  prefixIcon: Icons.email_outlined,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Changing your email requires verification. You may also need to sign in again.',
                style: AppTheme.splashDescription,
              ),
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _isSaving ? null : _saveChanges,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: Text(_isSaving ? 'Saving...' : 'Save Changes'),
                ),
              ),
            ],
          ),
        ),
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