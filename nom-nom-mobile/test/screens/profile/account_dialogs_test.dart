import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';
import 'package:nom_nom_mobile/utils/signed_out_redirect.dart';

Future<void> _pump(
  WidgetTester tester, {
  Future<void> Function({required String password})? deleteAccount,
  double width = 390,
  double textScale = 1,
}) async {
  tester.view.physicalSize = Size(width * 3, 2532);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      home: ProfilePreferencesScreen(
        embedded: true,
        signOut: () async {},
        deleteAccount: deleteAccount ?? ({required String password}) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openConfirmation(WidgetTester tester, String button) async {
  final finder = find.text(button);
  await tester.ensureVisible(finder.first);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _openPasswordDialog(WidgetTester tester) async {
  await _openConfirmation(tester, 'Delete Account');
  await tester.tap(find.text('Delete Account').last);
  await tester.pumpAndSettle();
}

bool _sideBySide(WidgetTester tester, String cancel, String confirm) {
  final a = tester.getRect(find.widgetWithText(TextButton, cancel));
  final b = tester.getRect(find.widgetWithText(FilledButton, confirm));
  return (a.center.dy - b.center.dy).abs() < 1;
}

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    SignedOutRedirect.reset();
    SignedOutRedirect.splashBuilder = (_) =>
        const Scaffold(body: Text('Splash'));
  });

  group('Confirm password dialog', () {
    testWidgets('matches Login: show/hide, brown focus border, no purple', (
      tester,
    ) async {
      await _pump(tester);
      await _openPasswordDialog(tester);

      expect(find.text('Confirm password'), findsOneWidget);
      expect(
        find.text('Enter your password to permanently delete your account.'),
        findsOneWidget,
      );
      EditableText field() => tester.widget<EditableText>(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(EditableText),
        ),
      );
      expect(field().obscureText, isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(field().obscureText, isFalse);
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pump();
      expect(field().obscureText, isTrue);

      final decoration = tester
          .widget<TextField>(
            find.descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextField),
            ),
          )
          .decoration!;
      expect(
        (decoration.enabledBorder! as OutlineInputBorder).borderSide.color,
        const Color(0xFFF4D998),
      );
      expect(
        (decoration.focusedBorder! as OutlineInputBorder).borderSide.color,
        const Color(0xFF92400E),
      );
      final cancel = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Cancel'),
      );
      expect(
        cancel.style!.foregroundColor!.resolve({}),
        const Color(0xFF1E293B),
      );
      final continueButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Continue'),
      );
      expect(
        continueButton.style!.backgroundColor!.resolve({}),
        const Color(0xFFA63D32),
      );
      expect(
        tester.getSize(find.widgetWithText(FilledButton, 'Continue')).height,
        48,
      );
    });

    testWidgets('Enter then Continue submits the password once', (
      tester,
    ) async {
      final passwords = <String>[];
      await _pump(
        tester,
        deleteAccount: ({required String password}) async =>
            passwords.add(password),
      );
      await _openPasswordDialog(tester);
      await tester.enterText(find.byType(TextFormField), 'secret123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.tap(find.text('Continue'), warnIfMissed: false);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
      expect(passwords, ['secret123']);
      expect(find.text('Splash'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty password is rejected inline', (tester) async {
      final passwords = <String>[];
      await _pump(
        tester,
        deleteAccount: ({required String password}) async =>
            passwords.add(password),
      );
      await _openPasswordDialog(tester);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter your password.'), findsOneWidget);
      expect(passwords, isEmpty);
    });
  });

  group('Log out and Delete Account confirmations', () {
    testWidgets('Log out keeps its side-by-side buttons', (tester) async {
      await _pump(tester);
      await _openConfirmation(tester, 'Log Out');
      expect(find.text('Log out?'), findsOneWidget);
      expect(_sideBySide(tester, 'Cancel', 'Log Out'), isTrue);
    });

    testWidgets('Delete Account label is never cut off', (tester) async {
      for (final (width, scale) in [(390.0, 1.0), (320.0, 1.0), (390.0, 2.0)]) {
        await _pump(tester, width: width, textScale: scale);
        await _openConfirmation(tester, 'Delete Account');
        final label = find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Delete Account'),
        );
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: label, matching: find.byType(RichText)),
        );
        expect(text.didExceedMaxLines, isFalse);
        expect(tester.takeException(), isNull, reason: '$width px x$scale');
        // Side by side when it fits, otherwise stacked at full width: the
        // label is never cut off by its button.
        final button = tester.getRect(
          find.widgetWithText(FilledButton, 'Delete Account'),
        );
        expect(tester.getRect(label).width <= button.width, isTrue);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('large text stacks the buttons instead of shrinking them', (
      tester,
    ) async {
      await _pump(tester, textScale: 2);
      await _openConfirmation(tester, 'Delete Account');
      expect(_sideBySide(tester, 'Cancel', 'Delete Account'), isFalse);
      final confirm = tester.getRect(
        find.widgetWithText(FilledButton, 'Delete Account'),
      );
      final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
      expect(confirm.width, cancel.width);
      expect(confirm.top < cancel.top, isTrue);
    });
  });
}
