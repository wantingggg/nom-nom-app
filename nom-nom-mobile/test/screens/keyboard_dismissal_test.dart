// Closing the phone keyboard on pages with text fields.
// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/forgot_password_screen.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/auth/signup_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/screens/profile/personal_information_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/keyboard_dismiss_area.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../group_dining_flow_test.dart' show FakeService, id;

class _SignedOut extends FirebaseAuthPlatform with MockPlatformInterfaceMixin {
  _SignedOut() : super();
  @override
  FirebaseAuthPlatform delegateFor({
    required FirebaseApp app,
    Persistence? persistence,
  }) => this;
  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;
  @override
  UserPlatform? get currentUser => null;
}

typedef _Page = ({Widget Function() page, String empty, int fields});

/// [_Page.empty] is plain text, standing in for any empty part of the page.
final _pages = <String, _Page>{
  'Login': (
    page: () => const LoginScreen(),
    empty:
        'Continue discovering food that matches your taste and preferences with Nom Nom!',
    fields: 2,
  ),
  'Sign Up': (
    page: () => const SignupScreen(),
    empty:
        'Come & discover food that matches your taste and preferences with Nom Nom!',
    fields: 4,
  ),
  'Forgot Password': (
    page: () => const ForgotPasswordScreen(),
    empty: 'Reset your password',
    fields: 1,
  ),
  'Personal Information': (
    page: () => const PersonalInformationScreen(),
    empty: 'Email address',
    fields: 2,
  ),
  'Create / Join': (
    page: () => GroupDiningScreen(service: FakeService()),
    empty: 'Join a Table',
    fields: 2,
  ),
  'My Dining Preferences': (
    page: () => GroupPreferencesScreen(service: FakeService(), groupId: id),
    empty: 'Preferred distance (km)',
    fields: 2,
  ),
};

Future<void> _open(WidgetTester tester, Widget page) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(393, 852);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
  await _settle(tester);
}

// Not pumpAndSettle: loading indicators and cursors never settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Focuses [field] and lifts the page above an iPhone-sized keyboard.
Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  tester.view.viewInsets = const FakeViewPadding(bottom: 336);
  await _settle(tester);
  expect(tester.testTextInput.isVisible, isTrue);
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(field).controller.text;

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _SignedOut();
  });

  for (final MapEntry(key: name, value: page) in _pages.entries) {
    for (var i = 0; i < page.fields; i++) {
      testWidgets(
        '$name field ${i + 1}: a tap or a drag closes the keyboard',
        (tester) async {
          await _open(tester, page.page());
          final field = find.byType(EditableText).at(i);
          await _type(tester, field, '123');

          await tester.ensureVisible(find.text(page.empty));
          await _settle(tester);
          await tester.tap(find.text(page.empty));
          await _settle(tester);
          expect(tester.testTextInput.isVisible, isFalse);
          expect(_text(tester, field), '123');

          // The keyboard opens again on the next tap in the field.
          await tester.ensureVisible(field);
          await tester.tap(field);
          await _settle(tester);
          expect(tester.testTextInput.isVisible, isTrue);

          // From the edge of the page, beside its fields and cards. One of the
          // two directions has room to scroll.
          final edge =
              tester.getTopLeft(find.byType(Scrollable).first) +
              const Offset(4, 200);
          await tester.dragFrom(edge, const Offset(0, -80));
          await tester.dragFrom(edge, const Offset(0, 80));
          await _settle(tester);
          expect(tester.testTextInput.isVisible, isFalse);
          expect(_text(tester, field), '123');
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets(
    'moving to another field keeps the keyboard open',
    (tester) async {
      await _open(tester, const SignupScreen());
      final fields = find.byType(EditableText);
      await _type(tester, fields.at(0), 'Aina');
      await tester.ensureVisible(fields.at(1));
      await _settle(tester);
      await tester.tap(fields.at(1));
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester.widget<EditableText>(fields.at(1)).focusNode.hasFocus,
        isTrue,
      );
      expect(_text(tester, fields.at(0)), 'Aina');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Next and Done keep their behaviour',
    (tester) async {
      await _open(tester, const PersonalInformationScreen());
      final fields = find.byType(EditableText);
      await _type(tester, fields.at(0), 'Aina');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await _settle(tester);
      expect(
        tester.widget<EditableText>(fields.at(1)).focusNode.hasFocus,
        isTrue,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'the show-password icon works without closing the keyboard',
    (tester) async {
      await _open(tester, const LoginScreen());
      final password = find.byType(EditableText).at(1);
      await _type(tester, password, 'secret');
      expect(tester.widget<EditableText>(password).obscureText, isTrue);
      final icon = find.descendant(
        of: find.byType(TextFormField).at(1),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(icon);
      await _settle(tester);
      await tester.tap(icon);
      await _settle(tester);
      expect(tester.widget<EditableText>(password).obscureText, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'buttons respond to the first tap with the keyboard open',
    (tester) async {
      await _open(tester, GroupDiningScreen(service: FakeService()));
      await _type(tester, find.byType(EditableText).at(1), '12');
      final join = find.text('Join Group');
      await tester.ensureVisible(join);
      await _settle(tester);
      await tester.tap(join);
      await _settle(tester);
      // The message is at the top of the page.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
      await _settle(tester);
      expect(find.text('Enter the 6-digit invitation code.'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Login still validates on the first tap',
    (tester) async {
      await _open(tester, const LoginScreen());
      await _type(tester, find.byType(EditableText).first, 'wrong');
      // Closing the keyboard is not a submission.
      final button = find.byType(FilledButton);
      await tester.ensureVisible(button);
      await _settle(tester);
      await tester.tap(button);
      await _settle(tester);
      expect(
        tester
            .stateList<FormFieldState<String>>(find.byType(TextFormField))
            .every((field) => field.hasError),
        isTrue,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Select Location: closes, and an area is chosen in one tap',
    (tester) async {
      LocationPickerSelection? picked;
      await _open(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await Navigator.of(context).push(
              MaterialPageRoute<LocationPickerSelection>(
                builder: (_) => const LocationPickerScreen(
                  selectedArea: '',
                  useCurrentLocation: false,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      final field = find.byType(EditableText);
      await _type(tester, field, 'Ipoh');
      await tester.tap(find.text('Select Location'));
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(_text(tester, field), 'Ipoh');

      await tester.tap(field);
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Ipoh').last);
      await _settle(tester);
      expect(picked?.area?.name, 'Ipoh');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('a long press still selects text, and the area is silent to '
      'VoiceOver', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = TextEditingController(text: 'Sushi tonight');
    addTearDown(controller.dispose);
    await _open(
      tester,
      Scaffold(
        body: KeyboardDismissSafeArea(
          child: Column(
            children: [
              TextField(controller: controller),
              const SizedBox(height: 100),
              const Text('Empty'),
            ],
          ),
        ),
      ),
    );
    final start = tester.getTopLeft(find.byType(EditableText));
    await tester.longPressAt(start + const Offset(12, 10));
    await _settle(tester);
    expect(controller.selection.isValid, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(
      tester
          .getSemantics(find.text('Empty'))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a tap leaves focus on other controls alone', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    await _open(
      tester,
      Scaffold(
        body: KeyboardDismissArea(
          child: Column(
            children: [
              TextButton(
                focusNode: button,
                onPressed: () {},
                child: const Text('Button'),
              ),
              const Text('Empty'),
            ],
          ),
        ),
      ),
    );
    button.requestFocus();
    await tester.pump();
    await tester.tap(find.text('Empty'));
    await tester.pump();
    expect(button.hasFocus, isTrue);
  });
}
