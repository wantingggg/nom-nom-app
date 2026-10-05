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
      'types': ['restaurant', 'cafe'],
    });

    expect(restaurant.id, 'place-1');
    expect(restaurant.rating, 4.6);
    expect(restaurant.priceLabel, r'$$');
    expect(restaurant.types, contains('cafe'));
  });
}
