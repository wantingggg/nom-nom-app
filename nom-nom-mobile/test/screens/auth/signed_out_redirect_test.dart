import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/auth/verify_email_screen.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';
import 'package:nom_nom_mobile/services/auth_service.dart';
import 'package:nom_nom_mobile/utils/signed_out_redirect.dart';

/// Stands in for Splash and counts how many were ever created.
class _FakeSplash extends StatefulWidget {
  const _FakeSplash();

  static int created = 0;

  @override
  State<_FakeSplash> createState() => _FakeSplashState();
}

class _FakeSplashState extends State<_FakeSplash> {
  @override
  void initState() {
    super.initState();
    _FakeSplash.created++;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        // As Login does for an unverified account.
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VerifyEmailScreen(
              email: 'old@nomnom.test',
              reason: VerifyEmailReason.unverifiedLogin,
              sendVerification: () async {},
              signOut: () async => _auth.add(null),
            ),
          ),
        ),
        child: const Text('Splash placeholder'),
      ),
    ),
  );
}

/// Signed-in user changes, as FirebaseAuth.authStateChanges reports them.
late StreamController<String?> _auth;

/// Mirrors HomeScreen's sign-out handling: on a null user it asks for the
/// redirect after the frame, passing its own route. [child] is the Profile
/// tab, embedded as in the app's navigation shell.
class _FakeHome extends StatefulWidget {
  const _FakeHome({required this.child});

  final Widget child;

  @override
  State<_FakeHome> createState() => _FakeHomeState();
}

class _FakeHomeState extends State<_FakeHome> {
  StreamSubscription<String?>? _subscription;
  Route<dynamic>? _ownRoute;
  String? user = 'signed-in';

  @override
  void initState() {
    super.initState();
    _subscription = _auth.stream.listen((next) {
      if (!mounted) return;
      setState(() => user = next); // account-specific state is cleared
      if (next == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          SignedOutRedirect.go(
            () => Navigator.of(context, rootNavigator: true),
            from: _ownRoute,
          );
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownRoute = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> _pumpApp(WidgetTester tester, Widget home) async {
  // Wide enough that Login's one-line links fit with the test font.
  tester.view.physicalSize = const Size(1980, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

/// Counts the routes on the root navigator by popping down to the first one,
/// so call it last.
Future<int> _popAllCounting(WidgetTester tester) async {
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  var count = 1;
  while (navigator.canPop()) {
    navigator.pop();
    await tester.pumpAndSettle();
    count++;
  }
  return count;
}

void _expectOnlySplash(WidgetTester tester) {
  expect(find.byType(_FakeSplash), findsOneWidget);
  expect(_FakeSplash.created, 1);
  expect(
    tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
    isFalse,
    reason: 'nothing may remain below Splash',
  );
  expect(find.byType(_FakeHome), findsNothing);
  expect(find.byType(ProfilePreferencesScreen), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _logOut(WidgetTester tester) async {
  await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Log Out'));
  await tester.tap(find.widgetWithText(OutlinedButton, 'Log Out'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Log Out').last);
}

Future<void> _deleteAccount(WidgetTester tester) async {
  final button = find.text('Delete Account');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete Account').last);
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextFormField), 'secret123');
  await tester.tap(find.text('Continue'));
}

/// Signs out the way AuthService does: the auth stream reports no user, and
/// the call returns either straight away or only after Home's redirect frame.
Future<void> Function() _signOutAction({required bool slow}) => () async {
  _auth.add(null);
  if (slow) await Future<void>.delayed(const Duration(milliseconds: 200));
};

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    _auth = StreamController<String?>.broadcast();
    _FakeSplash.created = 0;
    SignedOutRedirect.reset();
    SignedOutRedirect.splashBuilder = (_) => const _FakeSplash();
  });

  tearDown(() => _auth.close());

  group('SignedOutRedirect', () {
    testWidgets('simultaneous requests navigate once', (tester) async {
      await _pumpApp(tester, const Scaffold(body: Text('Signed in')));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));

      expect(SignedOutRedirect.go(() => navigator, from: null), isTrue);
      expect(SignedOutRedirect.go(() => navigator, from: null), isFalse);
      await tester.pumpAndSettle();

      expect(find.text('Signed in'), findsNothing);
      _expectOnlySplash(tester);
    });

    testWidgets('a request from a removed screen is ignored', (tester) async {
      await _pumpApp(tester, const Scaffold(body: Text('Signed in')));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final removed = ModalRoute.of(tester.element(find.text('Signed in')))!;

      expect(SignedOutRedirect.go(() => navigator, from: removed), isTrue);
      await tester.pumpAndSettle();
      expect(removed.isActive, isFalse);
      var looked = false;
      expect(
        SignedOutRedirect.go(() {
          looked = true;
          return navigator;
        }, from: removed),
        isFalse,
      );
      expect(looked, isFalse, reason: 'a stale caller never looks up');
      await tester.pumpAndSettle();
      _expectOnlySplash(tester);
    });

    testWidgets('a later sign-out after logging in again still redirects', (
      tester,
    ) async {
      await _pumpApp(tester, const Scaffold(body: Text('Signed in')));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      SignedOutRedirect.go(() => navigator, from: null);
      await tester.pumpAndSettle();

      // Account switching: Splash → Login → Home of another account.
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Second account')),
        ),
      );
      await tester.pumpAndSettle();
      final home = ModalRoute.of(tester.element(find.text('Second account')));

      expect(SignedOutRedirect.go(() => navigator, from: home), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Second account'), findsNothing);
      expect(_FakeSplash.created, 2);
      expect(navigator.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('Profile with Home listening to sign-out', () {
    for (final slow in [false, true]) {
      final order = slow ? 'Home redirects first' : 'Profile redirects first';

      testWidgets('Log Out ends on one Splash ($order)', (tester) async {
        var signOuts = 0;
        await _pumpApp(
          tester,
          _FakeHome(
            child: ProfilePreferencesScreen(
              embedded: true,
              signOut: () {
                signOuts++;
                return _signOutAction(slow: slow)();
              },
            ),
          ),
        );
        await _logOut(tester);
        await tester.pumpAndSettle();

        expect(signOuts, 1);
        _expectOnlySplash(tester);
      });

      testWidgets('Delete Account ends on one Splash ($order)', (tester) async {
        final passwords = <String>[];
        await _pumpApp(
          tester,
          _FakeHome(
            child: ProfilePreferencesScreen(
              embedded: true,
              deleteAccount: ({required String password}) async {
                passwords.add(password);
                // The callable, then AuthService's own sign-out.
                await Future<void>.delayed(const Duration(milliseconds: 300));
                await _signOutAction(slow: slow)();
              },
            ),
          ),
        );
        await _deleteAccount(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(passwords, ['secret123']);
        _expectOnlySplash(tester);
      });
    }

    testWidgets('Profile opened over Home (from Favourites) also ends once', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        _FakeHome(
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilePreferencesScreen(
                      signOut: _signOutAction(slow: false),
                    ),
                  ),
                ),
                child: const Text('Open Profile'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Profile'));
      await tester.pumpAndSettle();
      await _logOut(tester);
      await tester.pumpAndSettle();

      _expectOnlySplash(tester);
    });

    testWidgets('cancelling the password dialog closes it cleanly', (
      tester,
    ) async {
      var deletes = 0;
      await _pumpApp(
        tester,
        _FakeHome(
          child: ProfilePreferencesScreen(
            embedded: true,
            deleteAccount: ({required String password}) async => deletes++,
          ),
        ),
      );
      final button = find.text('Delete Account');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Account').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'typed');
      await tester.tap(find.text('Cancel'));
      // Step through the closing animation, where the field still rebuilds.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();

      expect(find.text('Confirm password'), findsNothing);
      expect(deletes, 0);
      expect(_FakeSplash.created, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed deletion stays on Profile and does not redirect', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        _FakeHome(
          child: ProfilePreferencesScreen(
            embedded: true,
            deleteAccount: ({required String password}) => Future.error(
              const AuthException('Incorrect email or password.'),
            ),
          ),
        ),
      );
      await _deleteAccount(tester);
      await tester.pumpAndSettle();

      expect(find.byType(ProfilePreferencesScreen), findsOneWidget);
      expect(find.text('Incorrect email or password.'), findsOneWidget);
      expect(_FakeSplash.created, 0);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Verify your email after a sign-out redirect: one Login, no '
      'extra Splash', (tester) async {
    await _pumpApp(
      tester,
      _FakeHome(
        child: ProfilePreferencesScreen(
          embedded: true,
          signOut: _signOutAction(slow: true),
        ),
      ),
    );
    await _logOut(tester);
    await tester.pumpAndSettle();
    _expectOnlySplash(tester);

    // Splash → (Login, unverified) → Verify your email → Back to Login.
    await tester.tap(find.text('Splash placeholder'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('verify-email-back-to-login')));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(VerifyEmailScreen), findsNothing);
    // The disposed Home no longer reacts to the sign-out from Verify.
    expect(_FakeSplash.created, 1);
    expect(tester.takeException(), isNull);
    // Exactly Splash below Login.
    expect(await _popAllCounting(tester), 2);
    expect(find.byType(_FakeSplash), findsOneWidget);
    expect(_FakeSplash.created, 1);
  });
}
