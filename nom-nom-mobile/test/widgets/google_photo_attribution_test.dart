import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';

void main() {
  testWidgets('shows available Google photo attribution', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GooglePhotoAttributionLabel(
            attributions: [
              RestaurantPhotoAttribution(
                displayName: 'Example Photographer',
                uri: 'https://example.com/photographer',
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Photo by Example Photographer'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('google-photo-attribution')),
      findsOneWidget,
    );
  });

  testWidgets('renders nothing when attribution is missing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GooglePhotoAttributionLabel(attributions: [])),
      ),
    );

    expect(
      find.byKey(const ValueKey('google-photo-attribution')),
      findsNothing,
    );
  });
}
