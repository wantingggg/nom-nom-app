import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/app_theme.dart';
import 'new_password_screen.dart';

class ResetCodeScreen extends StatefulWidget {
  const ResetCodeScreen({super.key, required this.email});

  final String email;

  @override
  State<ResetCodeScreen> createState() => _ResetCodeScreenState();
}

class _ResetCodeScreenState extends State<ResetCodeScreen> {
  final _controllers = List.generate(6, (_) => TextEditingController());
  final _focusNodes = List.generate(6, (_) => FocusNode());
  bool _showError = false;

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    for (final focusNode in _focusNodes) {
      focusNode.dispose();
    }
    super.dispose();
  }

  void _onDigitChanged(int index, String value) {
    setState(() => _showError = false);
    if (value.isNotEmpty && index < _focusNodes.length - 1) {
      _focusNodes[index + 1].requestFocus();
    }
  }

  void _continueToNewPassword() {
    final code = _controllers.map((controller) => controller.text).join();
    if (code.length != 6) {
      setState(() => _showError = true);
      return;
    }

    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => NewPasswordScreen(email: widget.email)),
    );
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
              const Spacer(),
              const Text('Enter the code', style: AppTheme.splashTitle),
              const SizedBox(height: 10),
              Text(
                'We sent a 6-digit code to\n${widget.email}',
                style: AppTheme.splashDescription.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 34),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(
                  6,
                  (index) => SizedBox(
                    width: 44,
                    height: 54,
                    child: TextField(
                      controller: _controllers[index],
                      focusNode: _focusNodes[index],
                      autofocus: index == 0,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: 1,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.darkText,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        filled: true,
                        fillColor: const Color(0xFFFFFCF7),
                        contentPadding: EdgeInsets.zero,
                        border: _codeBorder(_showError),
                        enabledBorder: _codeBorder(_showError),
                        focusedBorder: _codeBorder(false, focused: true),
                      ),
                      onChanged: (value) => _onDigitChanged(index, value),
                      onTap: () => _controllers[index].selection =
                          TextSelection.fromPosition(
                            TextPosition(
                              offset: _controllers[index].text.length,
                            ),
                          ),
                    ),
                  ),
                ),
              ),
              if (_showError) ...[
                const SizedBox(height: 10),
                const Text(
                  'Enter all six digits to continue.',
                  style: TextStyle(
                    fontFamily: AppTheme.poppinsFont,
                    fontSize: 12,
                    color: Color(0xFFB91C1C),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Center(
                child: TextButton(
                  onPressed: () {},
                  style: TextButton.styleFrom(foregroundColor: AppTheme.brown),
                  child: const Text('Resend code'),
                ),
              ),
              const Spacer(flex: 2),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _continueToNewPassword,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    textStyle: AppTheme.primaryButtonLabel,
                  ),
                  child: const Text('Continue'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  OutlineInputBorder _codeBorder(bool showError, {bool focused = false}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: showError
            ? const Color(0xFFB91C1C)
            : focused
            ? AppTheme.brown
            : const Color(0xFFF4D998),
        width: focused ? 1.5 : 1,
      ),
    );
  }
}