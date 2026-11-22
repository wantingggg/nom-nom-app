import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/services/restaurant_service.dart';

Restaurant restaurant({String? photoName}) => Restaurant(
  id: 'place-1',
  name: 'Test Restaurant',
  address: 'Bandar Sunway',
  latitude: 3.07,
  longitude: 101.6,
  userRatingCount: 10,
  types: const ['restaurant'],
  photoName: photoName,
);

RestaurantDetails detailsWithFreshPhoto() => RestaurantDetails(
  restaurant: restaurant(),
  photos: const [
    RestaurantPhotoReference(
      name: 'places/place-1/photos/fresh',
      googleMapsUri: 'https://www.google.com/maps/photo/fresh',
      attributionName: 'Fresh Photographer',
      attributionUri: 'https://example.com/fresh-photographer',
    ),
  ],
  reviews: const [],
  weekdayDescriptions: const [],
);

void main() {
  test(
    'missing persisted reference is refreshed through Place Details',
    () async {
      var detailsCalls = 0;
      final result = await resolveRestaurantPhoto(
        restaurant: restaurant(),
        loadUrl: (name) async => 'https://example.com/photo.jpg',
        loadDetails: (id) async {
          detailsCalls++;
          return detailsWithFreshPhoto();
        },
      );

      expect(detailsCalls, 1);
      expect(result?.url, 'https://example.com/photo.jpg');
      expect(result?.googleMapsUri, 'https://www.google.com/maps/photo/fresh');
      expect(result?.attributions.single.displayName, 'Fresh Photographer');
    },
  );

  test('stale saved reference falls back to a refreshed reference', () async {
    final requestedNames = <String>[];
    final result = await resolveRestaurantPhoto(
      restaurant: Restaurant(
        id: 'place-1',
        name: 'Test Restaurant',
        address: 'Bandar Sunway',
        latitude: 3.07,
        longitude: 101.6,
        userRatingCount: 10,
        types: const ['restaurant'],
        photoName: 'places/place-1/photos/stale',
        photoAttributions: const [
          RestaurantPhotoAttribution(displayName: 'Old Photographer'),
        ],
      ),
      loadUrl: (name) async {
        requestedNames.add(name);
        return 'https://example.com/fresh.jpg';
      },
      loadDetails: (id) async => detailsWithFreshPhoto(),
    );

    expect(requestedNames, ['places/place-1/photos/fresh']);
    expect(result?.url, 'https://example.com/fresh.jpg');
  });

  test(
    'legacy reference without source is hidden when refresh is unavailable',
    () async {
      final result = await resolveRestaurantPhoto(
        restaurant: restaurant(
          photoName: 'places/place-1/photos/legacy-reference',
        ),
        loadUrl: (name) async => 'https://example.com/legacy.jpg',
        loadDetails: (id) async => throw Exception('details unavailable'),
      );

      expect(result, isNull);
    },
  );

  test('missing photos preserve the fallback state', () async {
    final result = await resolveRestaurantPhoto(
      restaurant: restaurant(),
      loadUrl: (name) async => null,
      loadDetails: (id) async => RestaurantDetails(
        restaurant: restaurant(),
        photos: const [],
        reviews: const [],
        weekdayDescriptions: const [],
      ),
    );
    expect(result, isNull);
  });
}
