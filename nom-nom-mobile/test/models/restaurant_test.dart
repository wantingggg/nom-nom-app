import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';

void main() {
  test('creates a restaurant from callable response data', () {
    final restaurant = Restaurant.fromMap({
      'id': 'place-1',
      'name': 'Nom Nom Cafe',
      'address': 'Sungai Buloh',
      'latitude': 3.2,
      'longitude': 101.5,
      'rating': 4.6,
      'userRatingCount': 120,
      'priceLevel': 'PRICE_LEVEL_MODERATE',
      'priceRange': {
        'startPrice': {'currencyCode': 'MYR', 'units': '10'},
        'endPrice': {'currencyCode': 'MYR', 'units': '25'},
      },
      'photoName': 'places/place-1/photos/photo-1',
      'photoAttribution': 'Nom Nom Photographer',
      'types': ['restaurant', 'cafe'],
    });

    expect(restaurant.id, 'place-1');
    expect(restaurant.rating, 4.6);
    expect(restaurant.priceLabel, 'RM 10–25');
    expect(restaurant.photoAttribution, 'Nom Nom Photographer');
    expect(restaurant.types, contains('cafe'));
  });

  test('falls back to a readable Malaysian price level', () {
    final restaurant = Restaurant.fromMap({
      'id': 'place-2',
      'name': 'Budget Bites',
      'address': 'Sungai Buloh',
      'latitude': 3.2,
      'longitude': 101.5,
      'userRatingCount': 10,
      'priceLevel': 'PRICE_LEVEL_INEXPENSIVE',
      'types': ['restaurant'],
    });

    expect(restaurant.priceLabel, 'RM · Budget');
  });
}
