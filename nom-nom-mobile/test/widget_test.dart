import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/auth/signup_screen.dart';
import 'package:nom_nom_mobile/screens/splash_screen.dart';

void main() {
  testWidgets('shows the Nom Nom welcome screen', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    expect(find.text('Nom Nom'), findsOneWidget);
    expect(find.text('Create an account'), findsOneWidget);
    expect(find.text('Already have an account? Sign In'), findsOneWidget);
  });

  testWidgets('starts with nothing selected and needs no selection', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();

    final signup = tester.widget<SignupScreen>(find.byType(SignupScreen));
    expect(signup.initialCuisinePreferences, isEmpty);
    expect(signup.initialHalalRequired, isFalse);
  });

  testWidgets('passes only the chosen splash moods and Halal requirement', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    // Cafe & Dessert is tapped on and off again.
    for (final label in [
      'Cafe & Dessert',
      'Japanese',
      'Local Food',
      'Halal Restaurants',
      'Cafe & Dessert',
    ]) {
      final chip = find.textContaining(label);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
    }
    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();

    final signup = tester.widget<SignupScreen>(find.byType(SignupScreen));
    expect(
      signup.initialCuisinePreferences,
      unorderedEquals(['japanese', 'local_food']),
    );
    expect(signup.initialHalalRequired, isTrue);
  });
}
