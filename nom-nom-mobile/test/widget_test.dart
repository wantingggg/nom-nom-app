import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/splash_screen.dart';

void main() {
  testWidgets('shows the Nom Nom welcome screen', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    expect(find.text('Nom Nom'), findsOneWidget);
    expect(find.text('Create an account'), findsOneWidget);
    expect(find.text('Already have an account? Sign In'), findsOneWidget);
  });
}
