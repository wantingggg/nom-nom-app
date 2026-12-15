import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/auth/signup_screen.dart';
import 'package:nom_nom_mobile/screens/auth/verify_email_screen.dart';
import 'package:nom_nom_mobile/services/auth_service.dart';

class _UnverifiedUser extends Fake implements User {
  @override
  String? get email => 'old@nomnom.test';

  @override
  bool get emailVerified => false;

  @override
  Future<void> reload() async {}
}

class _FakeAuth extends Fake implements FirebaseAuth {
  _FakeAuth(this.error);

  final FirebaseAuthException error;

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) => Future.error(error);
}

/// Wide enough that the existing one-line links fit with the test font.
Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1980, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
}

Future<void> _fillLogin(WidgetTester tester) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'me@nomnom.test');
  await tester.enterText(fields.at(1), 'wrong-password');
}

Future<void> _tapLogin(WidgetTester tester) async {
  final button = find.widgetWithText(FilledButton, 'Login');
  await tester.ensureVisible(button);
  await tester.tap(button);
}

void main() {
  test('the credential message matches AuthService exactly', () async {
    for (final code in ['invalid-credential', 'wrong-password']) {
      await expectLater(
        AuthService(
          auth: _FakeAuth(FirebaseAuthException(code: code)),
        ).signIn(email: 'a@b.co', password: 'x'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            'Incorrect email or password.',
          ),
        ),
      );
    }
  });

  group('Login', () {
    testWidgets('wrong credentials: one dialog; Try Again only closes it', (
      tester,
    ) async {
      var attempts = 0;
      await _pump(
        tester,
        LoginScreen(
          signIn: ({required String email, required String password}) {
            attempts++;
            return Future.error(
              const AuthException('Incorrect email or password.'),
            );
          },
        ),
      );
      await _fillLogin(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(find.text('Login failed'), findsOneWidget);
      expect(
        find.text(
          'Incorrect email or password. Please check your details and try '
          'again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(attempts, 1, reason: 'Try Again does not sign in again');
      expect(find.text('me@nomnom.test'), findsOneWidget);
      final password = tester.widget<EditableText>(
        find.descendant(
          of: find.byType(TextFormField).at(1),
          matching: find.byType(EditableText),
        ),
      );
      expect(password.obscureText, isTrue);
    });

    testWidgets('other errors keep their existing message', (tester) async {
      await _pump(
        tester,
        LoginScreen(
          signIn: ({required String email, required String password}) =>
              Future.error(
                const AuthException(
                  'Network error. Check your connection and try again.',
                ),
              ),
        ),
      );
      await _fillLogin(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();
      expect(
        find.text('Network error. Check your connection and try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('Please check your details'), findsNothing);
    });

    testWidgets('a second submit while signing in is ignored', (tester) async {
      final pending = Completer<User>();
      var attempts = 0;
      await _pump(
        tester,
        LoginScreen(
          signIn: ({required String email, required String password}) {
            attempts++;
            return pending.future;
          },
        ),
      );
      await _fillLogin(tester);
      await _tapLogin(tester);
      await tester.pump();
      await _tapLogin(tester);
      await tester.pump();
      expect(attempts, 1);

      pending.completeError(
        const AuthException('Too many attempts. Please try again later.'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.text('Too many attempts. Please try again later.'),
        findsOneWidget,
      );
    });

    testWidgets('empty fields still use inline validation, no dialog', (
      tester,
    ) async {
      var attempts = 0;
      await _pump(
        tester,
        LoginScreen(
          signIn: ({required String email, required String password}) {
            attempts++;
            return Future.error(const AuthException('x'));
          },
        ),
      );
      await _tapLogin(tester);
      await tester.pumpAndSettle();
      expect(find.text('Enter your email address'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(attempts, 0);
    });

    testWidgets('an unverified account still opens Verify your email', (
      tester,
    ) async {
      await _pump(
        tester,
        LoginScreen(
          signIn: ({required String email, required String password}) async =>
              _UnverifiedUser(),
        ),
      );
      await _fillLogin(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });
  });

  group('Registration', () {
    Future<void> fill(WidgetTester tester) async {
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Nom');
      await tester.enterText(fields.at(1), 'new@nomnom.test');
      await tester.enterText(fields.at(2), 'secret123');
      await tester.enterText(fields.at(3), 'secret123');
    }

    testWidgets('a failure shows one Registration failed dialog', (
      tester,
    ) async {
      var requests = 0;
      await _pump(
        tester,
        SignupScreen(
          registerAccount:
              ({
                required String username,
                required String email,
                required String password,
              }) {
                requests++;
                return Future.error(
                  const AuthException(
                    'An account already exists for this email.',
                  ),
                );
              },
          saveInitialPreferences: () async {},
        ),
      );
      await fill(tester);
      final button = find.byKey(const Key('sign-up-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('Registration failed'), findsOneWidget);
      expect(
        find.text('An account already exists for this email.'),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(requests, 1);
      expect(find.text('new@nomnom.test'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });

    testWidgets('an unexpected error uses the generic message', (tester) async {
      await _pump(
        tester,
        SignupScreen(
          registerAccount:
              ({
                required String username,
                required String email,
                required String password,
              }) => Future.error(StateError('raw firebase detail')),
          saveInitialPreferences: () async {},
        ),
      );
      await fill(tester);
      final button = find.byKey(const Key('sign-up-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        find.text('Something went wrong. Please try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('raw firebase detail'), findsNothing);
    });
  });
}
