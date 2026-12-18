import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/check_email_screen.dart';
import 'package:nom_nom_mobile/screens/auth/forgot_password_screen.dart';
import 'package:nom_nom_mobile/screens/auth/verify_email_screen.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';

/// Checks the artwork, the size shared with the web pages and the circle.
void expectAuthMascot(WidgetTester tester, Type mascot, String asset) {
  expect(find.byType(NomNomResetMascot), findsNothing);
  final picture = find.descendant(
    of: find.byType(mascot),
    matching: find.byType(SvgPicture),
  );
  expect(picture, findsOneWidget);
  final size = tester.getSize(picture);
  expect(size.width, closeTo(86, 0.1));
  expect(size.height, closeTo(65.3, 0.1));
  final loader = tester.widget<SvgPicture>(picture).bytesLoader;
  expect((loader as SvgAssetLoader).assetName, 'assets/images/$asset');
  final circle = find
      .ancestor(of: find.byType(mascot), matching: find.byType(Container))
      .first;
  expect(tester.getSize(circle), const Size.square(136));
}

void main() {
  for (final (name, screen, mascot, asset) in <(String, Widget, Type, String)>[
    (
      'Reset your password',
      const ForgotPasswordScreen(),
      NomNomForgotPasswordMascot,
      'nom_nom_mascot_forgot_password.svg',
    ),
    (
      'Check your email',
      CheckEmailScreen(email: 'a@nomnom.test', sendReset: (_) async {}),
      NomNomForgotPasswordMascot,
      'nom_nom_mascot_forgot_password.svg',
    ),
    (
      'Verify your email',
      VerifyEmailScreen(
        email: 'a@nomnom.test',
        reason: VerifyEmailReason.values.first,
        sendVerification: () async {},
        signOut: () async {},
      ),
      NomNomVerifyEmailMascot,
      'nom_nom_mascot_verify_email.svg',
    ),
  ]) {
    testWidgets('$name shows its mascot at the shared size', (tester) async {
      await tester.pumpWidget(MaterialApp(home: screen));
      expectAuthMascot(tester, mascot, asset);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('all edited mascot assets render', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                NomNomMascot(size: 60),
                NomNomProfileMascot(size: 60),
                NomNomAiGuideMascot(size: 60),
                NomNomFavouriteMascot(size: 60),
                NomNomResetMascot(size: 60),
                NomNomNotificationMascot(size: 60),
                NomNomSleepingMascot(size: 60),
                NomNomChatHistoryMascot(size: 60),
                NomNomForgotPasswordMascot(width: 60),
                NomNomVerifyEmailMascot(width: 60),
                NomNomEmptyMascot(size: 60),
                NomNomLocationMascot(width: 100),
                NomNomBudgetMascot(width: 100),
                NomNomDistanceMascot(width: 100),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(NomNomMascot), findsOneWidget);
    expect(find.byType(NomNomProfileMascot), findsOneWidget);
    expect(find.byType(NomNomAiGuideMascot), findsOneWidget);
    expect(find.byType(NomNomFavouriteMascot), findsOneWidget);
    expect(find.byType(NomNomResetMascot), findsOneWidget);
    expect(find.byType(NomNomNotificationMascot), findsOneWidget);
    expect(find.byType(NomNomSleepingMascot), findsOneWidget);
    expect(find.byType(NomNomChatHistoryMascot), findsOneWidget);
    expect(find.byType(NomNomForgotPasswordMascot), findsOneWidget);
    expect(find.byType(NomNomVerifyEmailMascot), findsOneWidget);
    expect(find.byType(NomNomEmptyMascot), findsOneWidget);
    expect(find.byType(NomNomLocationMascot), findsOneWidget);
    expect(find.byType(NomNomBudgetMascot), findsOneWidget);
    expect(find.byType(NomNomDistanceMascot), findsOneWidget);
  });
}
