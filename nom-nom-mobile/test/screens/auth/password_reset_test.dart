import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/check_email_screen.dart';
import 'package:nom_nom_mobile/screens/auth/forgot_password_screen.dart';
import 'package:nom_nom_mobile/services/auth_service.dart';

class _FakeAuth extends Fake implements FirebaseAuth {
  _FakeAuth(this.onSend);

  final Future<void> Function(String email) onSend;
  final sent = <String>[];

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    ActionCodeSettings? actionCodeSettings,
  }) {
    sent.add(email);
    return onSend(email);
  }
}

/// A Login stand-in that opens Forgot Password, so Back to Login can be
/// checked against a real route stack.
Widget _app(PasswordResetSender sender) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ForgotPasswordScreen(sendReset: sender),
            ),
          ),
          child: const Text('Login placeholder'),
        ),
      ),
    ),
  ),
);

Future<void> _openForgot(
  WidgetTester tester,
  PasswordResetSender sender,
) async {
  // A phone-sized surface (390 x 844), as on an iPhone.
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(sender));
  await tester.tap(find.text('Login placeholder'));
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String email) async {
  await tester.enterText(find.byType(TextFormField), email);
  await tester.tap(find.text('Send reset link'));
  await tester.pump();
}

void main() {
  group('AuthService.sendPasswordReset', () {
    test('trims the email and succeeds', () async {
      final auth = _FakeAuth((_) async {});
      await AuthService(auth: auth).sendPasswordReset('  a@b.co  ');
      expect(auth.sent, ['a@b.co']);
    });

    test('treats an unknown account like a sent email', () async {
      final auth = _FakeAuth(
        (_) => Future.error(FirebaseAuthException(code: 'user-not-found')),
      );
      await AuthService(auth: auth).sendPasswordReset('nobody@b.co');
    });

    test('maps other errors to readable messages', () async {
      for (final entry in {
        'invalid-email': 'Please enter a valid email address.',
        'too-many-requests': 'Too many attempts. Please try again later.',
        'network-request-failed':
            'Network error. Check your connection and try again.',
      }.entries) {
        final auth = _FakeAuth(
          (_) => Future.error(FirebaseAuthException(code: entry.key)),
        );
        await expectLater(
          AuthService(auth: auth).sendPasswordReset('a@b.co'),
          throwsA(
            isA<AuthException>().having(
              (e) => e.message,
              'message',
              entry.value,
            ),
          ),
        );
      }
    });
  });

  group('Forgot Password', () {
    testWidgets('validates the email before sending', (tester) async {
      final sent = <String>[];
      await _openForgot(tester, (email) async => sent.add(email));

      await tester.tap(find.text('Send reset link'));
      await tester.pump();
      expect(find.text('Enter your email address'), findsOneWidget);

      await _submit(tester, 'not-an-email');
      expect(find.text('Enter a valid email address'), findsOneWidget);
      expect(sent, isEmpty);
      expect(find.textContaining('6-digit'), findsNothing);
    });

    testWidgets('shows loading, then neutral Check Your Email wording', (
      tester,
    ) async {
      final pending = Completer<void>();
      final sent = <String>[];
      await _openForgot(tester, (email) {
        sent.add(email);
        return pending.future;
      });

      await _submit(tester, '  person@example.com ');
      expect(sent, ['person@example.com']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // A second tap while sending does nothing.
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(sent, hasLength(1));

      pending.complete();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(CheckEmailScreen), findsOneWidget);
      expect(
        find.text(
          'If an account exists for person@example.com, '
          'we have sent a link to reset your password.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Choose a new password on the password reset page in your browser.',
        ),
        findsOneWidget,
      );
      // Neutral: correct for Firebase's default page and the Nom Nom page.
      expect(find.textContaining('Nom Nom page'), findsNothing);
      expect(
        find.textContaining('Come back to the Nom Nom app'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('shows send errors and stays on the form', (tester) async {
      await _openForgot(
        tester,
        (_) => Future.error(
          const AuthException('Too many attempts. Please try again later.'),
        ),
      );
      await _submit(tester, 'person@example.com');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forgot-password-error')), findsOneWidget);
      expect(
        find.text('Too many attempts. Please try again later.'),
        findsOneWidget,
      );
      expect(find.byType(CheckEmailScreen), findsNothing);
      expect(find.text('Send reset link'), findsOneWidget);
    });
  });

  group('Check Your Email', () {
    Future<List<String>> openCheckEmail(
      WidgetTester tester, {
      Future<void> Function()? resend,
    }) async {
      final sent = <String>[];
      var first = true;
      await _openForgot(tester, (email) async {
        sent.add(email);
        if (!first && resend != null) await resend();
        first = false;
      });
      await _submit(tester, 'person@example.com');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return sent;
    }

    TextButton resendButton(WidgetTester tester) =>
        tester.widget<TextButton>(find.byKey(const Key('resend-reset-link')));

    testWidgets('resend has a 60 second cooldown', (tester) async {
      final sent = await openCheckEmail(tester);
      expect(find.text('Resend link in 60s'), findsOneWidget);
      expect(resendButton(tester).onPressed, isNull);

      await tester.pump(const Duration(seconds: 59));
      expect(find.text('Resend link in 1s'), findsOneWidget);
      expect(resendButton(tester).onPressed, isNull);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Resend link'), findsOneWidget);
      await tester.tap(find.text('Resend link'));
      await tester.pump();
      await tester.pump();
      expect(sent, ['person@example.com', 'person@example.com']);
      expect(
        find.text('If an account exists, a new reset link is on its way.'),
        findsOneWidget,
      );
      expect(find.text('Resend link in 60s'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a failed resend shows the error and keeps resend available', (
      tester,
    ) async {
      await openCheckEmail(
        tester,
        resend: () => Future.error(
          const AuthException(
            'Network error. Check your connection and try again.',
          ),
        ),
      );
      await tester.pump(CheckEmailScreen.resendCooldown);
      await tester.tap(find.text('Resend link'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Network error. Check your connection and try again.'),
        findsOneWidget,
      );
      expect(resendButton(tester).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Back to Login returns to the login route', (tester) async {
      await openCheckEmail(tester);
      await tester.tap(find.byKey(const Key('back-to-login')));
      await tester.pumpAndSettle();
      expect(find.text('Login placeholder'), findsOneWidget);
      expect(find.byType(CheckEmailScreen), findsNothing);
      expect(find.byType(ForgotPasswordScreen), findsNothing);
    });
  });
}
