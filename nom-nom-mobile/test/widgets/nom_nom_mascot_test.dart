import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';

void main() {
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
                NomNomForgotPasswordMascot(size: 60),
                NomNomVerifyEmailMascot(size: 60),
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
