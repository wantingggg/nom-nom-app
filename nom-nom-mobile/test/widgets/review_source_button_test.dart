import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';

void main() {
  testWidgets('review icon opens its own source', (tester) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ReviewSourceButton(
                source: 'https://www.google.com/maps/review/first',
                openSource: (value) => opened = value,
              ),
              ReviewSourceButton(
                source: 'https://www.google.com/maps/review/second',
                openSource: (value) => opened = value,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('View review on Google Maps').last);
    expect(opened, 'https://www.google.com/maps/review/second');
    expect(find.text('View review on Google Maps'), findsNothing);
  });

  testWidgets('missing and untrusted review links show no source icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ReviewSourceButton(source: null),
              ReviewSourceButton(
                source: 'https://google.com.evil.example/review',
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byTooltip('View review on Google Maps'), findsNothing);
  });
}
