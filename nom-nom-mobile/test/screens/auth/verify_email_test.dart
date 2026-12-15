import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/auth/signup_screen.dart';
import 'package:nom_nom_mobile/screens/auth/verify_email_screen.dart';
import 'package:nom_nom_mobile/services/auth_service.dart';

class _FakeUser extends Fake implements User {
  _FakeUser({this.sendError});

  final Object? sendError;
  int verificationRequests = 0;
  String? savedName;

  @override
  String? get email => 'new@nomnom.test';

  @override
  Future<void> updateDisplayName(String? name) async => savedName = name;

  @override
  Future<void> sendEmailVerification([
    ActionCodeSettings? actionCodeSettings,
  ]) async {
    verificationRequests++;
    if (sendError != null) throw sendError!;
  }
}

class _FakeCredential extends Fake implements UserCredential {
  _FakeCredential(this.user);

  @override
  final User? user;
}

class _FakeAuth extends Fake implements FirebaseAuth {
  _FakeAuth({this.user, this.createError});

  final _FakeUser? user;
  final Object? createError;

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    if (createError != null) throw createError!;
    return _FakeCredential(user);
  }
}

/// A placeholder first route (as Splash is in the app) that opens [screen].
Widget _app(Widget screen) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => screen)),
          child: const Text('Start placeholder'),
        ),
      ),
    ),
  ),
);

/// [wide] is for tests that show the Login or Register screen: the test font
/// draws every character as a full square, which makes their existing
/// one-line links ("New to Nom Nom? Create an account") wider than a phone,
/// although they fit with the real font.
Future<void> _open(
  WidgetTester tester,
  Widget screen, {
  bool wide = false,
}) async {
  // A phone-sized surface (390 x 844), as on an iPhone.
  tester.view.physicalSize = Size(wide ? 1980 : 1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(screen));
  await tester.tap(find.text('Start placeholder'));
  await tester.pumpAndSettle();
}

String _message(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const Key('verify-email-message')))
    .textSpan!
    .toPlainText();

TextButton _resendButton(WidgetTester tester) => tester.widget<TextButton>(
  find.byKey(const Key('resend-verification-email')),
);

void main() {
  group('AuthService.signUp', () {
    test('reports an accepted verification email request', () async {
      final user = _FakeUser();
      final result = await AuthService(auth: _FakeAuth(user: user)).signUp(
        username: ' Nom ',
        email: ' new@nomnom.test ',
        password: 'secret123',
      );
      expect(result.verificationEmailRequested, isTrue);
      expect(result.verificationEmailError, isNull);
      expect(user.verificationRequests, 1);
      expect(user.savedName, 'Nom');
    });

    test('a failed email request still returns the created account', () async {
      final user = _FakeUser(
        sendError: FirebaseAuthException(code: 'too-many-requests'),
      );
      final result = await AuthService(auth: _FakeAuth(user: user)).signUp(
        username: 'Nom',
        email: 'new@nomnom.test',
        password: 'secret123',
      );
      expect(result.verificationEmailRequested, isFalse);
      expect(
        result.verificationEmailError,
        'Too many attempts. Please try again later.',
      );
      expect(user.verificationRequests, 1);
    });

    test('a failed account creation throws and sends nothing', () async {
      final auth = _FakeAuth(
        createError: FirebaseAuthException(code: 'email-already-in-use'),
      );
      await expectLater(
        AuthService(auth: auth).signUp(
          username: 'Nom',
          email: 'new@nomnom.test',
          password: 'secret123',
        ),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            'An account already exists for this email.',
          ),
        ),
      );
    });
  });

  group('VerifyEmailScreen', () {
    testWidgets('after sign-up: no email on open, 60-second cooldown', (
      tester,
    ) async {
      var sends = 0;
      await _open(
        tester,
        VerifyEmailScreen(
          email: 'new@nomnom.test',
          reason: VerifyEmailReason.registered,
          sendVerification: () async => sends++,
          signOut: () async {},
        ),
      );

      expect(find.text('Verify your email'), findsOneWidget);
      expect(_message(tester), contains('sent a verification link to'));
      expect(_message(tester), contains('new@nomnom.test'));
      expect(find.text('Didn’t receive the email?'), findsOneWidget);
      expect(find.textContaining('spam or junk folder'), findsOneWidget);
      expect(find.text('Back to Login'), findsOneWidget);
      expect(find.text('Resend verification email in 60s'), findsOneWidget);
      expect(_resendButton(tester).onPressed, isNull);

      await tester.tap(find.byKey(const Key('resend-verification-email')));
      await tester.pump();
      expect(sends, 0);

      await tester.pump(const Duration(seconds: 59));
      expect(find.text('Resend verification email in 1s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Resend verification email'), findsOneWidget);
      expect(_resendButton(tester).onPressed, isNotNull);
      expect(sends, 0);
    });

    testWidgets('unverified login: wording does not claim a new email', (
      tester,
    ) async {
      var sends = 0;
      await _open(
        tester,
        VerifyEmailScreen(
          email: 'old@nomnom.test',
          reason: VerifyEmailReason.unverifiedLogin,
          sendVerification: () async => sends++,
          signOut: () async {},
        ),
      );

      final message = _message(tester);
      expect(message, contains('old@nomnom.test'));
      expect(message, contains('has not been verified yet'));
      expect(message, isNot(contains('We have sent')));
      expect(find.text('Resend verification email'), findsOneWidget);
      expect(_resendButton(tester).onPressed, isNotNull);
      expect(sends, 0);
    });

    testWidgets('failed sign-up email: says so and offers resend now', (
      tester,
    ) async {
      await _open(
        tester,
        VerifyEmailScreen(
          email: 'new@nomnom.test',
          reason: VerifyEmailReason.registeredSendFailed,
          sendVerification: () async {},
          signOut: () async {},
        ),
      );

      expect(_message(tester), contains('could not send the verification'));
      expect(find.text('Didn’t receive the email?'), findsNothing);
      expect(_resendButton(tester).onPressed, isNotNull);
    });

    testWidgets(
      'resend shows a spinner, ignores repeat taps, then cools down',
      (tester) async {
        final pending = Completer<void>();
        var sends = 0;
        await _open(
          tester,
          VerifyEmailScreen(
            email: 'old@nomnom.test',
            reason: VerifyEmailReason.unverifiedLogin,
            sendVerification: () {
              sends++;
              return pending.future;
            },
            signOut: () async {},
          ),
        );

        await tester.tap(find.byKey(const Key('resend-verification-email')));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        await tester.tap(find.byKey(const Key('resend-verification-email')));
        await tester.pump();
        expect(sends, 1);

        pending.complete();
        await tester.pump();
        expect(
          find.textContaining('We have sent a new verification link'),
          findsOneWidget,
        );
        expect(find.text('Resend verification email in 60s'), findsOneWidget);
        expect(_resendButton(tester).onPressed, isNull);

        await tester.pump(const Duration(seconds: 60));
        await tester.pumpAndSettle();
        expect(_resendButton(tester).onPressed, isNotNull);
        expect(sends, 1);
      },
    );

    testWidgets('a Firebase error is shown and no cooldown starts', (
      tester,
    ) async {
      await _open(
        tester,
        VerifyEmailScreen(
          email: 'old@nomnom.test',
          reason: VerifyEmailReason.unverifiedLogin,
          sendVerification: () => Future.error(
            const AuthException('Too many attempts. Please try again later.'),
          ),
          signOut: () async {},
        ),
      );

      await tester.tap(find.byKey(const Key('resend-verification-email')));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Too many attempts. Please try again later.'),
        findsOneWidget,
      );
      expect(find.text('Resend verification email'), findsOneWidget);
      expect(_resendButton(tester).onPressed, isNotNull);
    });

    testWidgets('an expired session asks the user to sign in again', (
      tester,
    ) async {
      await _open(
        tester,
        VerifyEmailScreen(
          email: 'old@nomnom.test',
          reason: VerifyEmailReason.unverifiedLogin,
          sendVerification: () => Future.error(
            const AuthException(
              'Please sign in before requesting verification.',
            ),
          ),
          signOut: () async {},
        ),
      );

      await tester.tap(find.byKey(const Key('resend-verification-email')));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Please sign in before requesting verification.'),
        findsOneWidget,
      );
    });

    for (final exit in ['button', 'arrow', 'system back']) {
      testWidgets('$exit signs out once and returns to Login', (tester) async {
        var signOuts = 0;
        await _open(
          tester,
          VerifyEmailScreen(
            email: 'new@nomnom.test',
            reason: VerifyEmailReason.registered,
            sendVerification: () async {},
            signOut: () async => signOuts++,
          ),
          wide: true,
        );

        switch (exit) {
          case 'button':
            await tester.tap(
              find.byKey(const Key('verify-email-back-to-login')),
            );
          case 'arrow':
            await tester.tap(find.byKey(const Key('verify-email-back')));
          default:
            await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();

        expect(signOuts, 1);
        expect(find.byType(VerifyEmailScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        // Only the first route (Splash in the app) remains below Login.
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.text('Start placeholder'), findsOneWidget);
      });
    }
  });

  group('SignupScreen', () {
    Future<void> fillForm(WidgetTester tester) async {
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Nom');
      await tester.enterText(fields.at(1), 'new@nomnom.test');
      await tester.enterText(fields.at(2), 'secret123');
      await tester.enterText(fields.at(3), 'secret123');
    }

    testWidgets('one account request per submission, then Verify screen', (
      tester,
    ) async {
      final pending = Completer<SignUpResult>();
      var requests = 0;
      var preferenceSaves = 0;
      await _open(
        tester,
        SignupScreen(
          registerAccount:
              ({
                required String username,
                required String email,
                required String password,
              }) {
                requests++;
                return pending.future;
              },
          saveInitialPreferences: () async => preferenceSaves++,
        ),

        wide: true,
      );
      await fillForm(tester);

      final button = find.byKey(const Key('sign-up-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.tap(button);
      await tester.pump();
      expect(requests, 1);

      pending.complete(
        SignUpResult(user: _FakeUser(), verificationEmailRequested: true),
      );
      await tester.pumpAndSettle();

      expect(preferenceSaves, 1);
      expect(find.byType(SignupScreen), findsNothing);
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(_message(tester), contains('sent a verification link to'));
      expect(find.text('Resend verification email in 60s'), findsOneWidget);
    });

    testWidgets('a failed email request opens Verify with resend ready', (
      tester,
    ) async {
      await _open(
        tester,
        SignupScreen(
          registerAccount:
              ({
                required String username,
                required String email,
                required String password,
              }) async => SignUpResult(
                user: _FakeUser(),
                verificationEmailRequested: false,
                verificationEmailError: 'Network error.',
              ),
          saveInitialPreferences: () async {},
        ),

        wide: true,
      );
      await fillForm(tester);
      final button = find.byKey(const Key('sign-up-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(_message(tester), contains('could not send the verification'));
      expect(_resendButton(tester).onPressed, isNotNull);
    });

    testWidgets('a failed account creation re-enables Sign Up', (tester) async {
      await _open(
        tester,
        SignupScreen(
          registerAccount:
              ({
                required String username,
                required String email,
                required String password,
              }) => Future.error(
                const AuthException(
                  'An account already exists for this email.',
                ),
              ),
          saveInitialPreferences: () async {},
        ),

        wide: true,
      );
      await fillForm(tester);
      final button = find.byKey(const Key('sign-up-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(
        find.text('An account already exists for this email.'),
        findsOneWidget,
      );
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      expect(find.text('Sign Up'), findsOneWidget);
    });
  });
}
