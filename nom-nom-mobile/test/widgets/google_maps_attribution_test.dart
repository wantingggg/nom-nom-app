import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';

void main() {
  test('photo sources reject missing and untrusted links', () {
    expect(safePhotoSourceUri(null), isNull);
    expect(safePhotoSourceUri('https://google.com.evil.example/photo'), isNull);
    expect(
      safePhotoSourceUri('https://www.google.com/maps/photo/1'),
      isNotNull,
    );
  });
  testWidgets('Google Maps attribution is visible and readable', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: GoogleMapsAttribution())),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.semanticLabel, 'Google Maps');
    expect(image.height, 16);
  });
}
