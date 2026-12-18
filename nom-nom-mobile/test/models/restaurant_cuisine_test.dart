import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/models/restaurant_cuisine.dart';

void main() {
  Restaurant restaurant({
    required String name,
    String? primaryType,
    List<String> types = const [],
  }) {
    return Restaurant(
      id: 'place-id',
      name: name,
      address: '',
      latitude: 3.0,
      longitude: 101.0,
      userRatingCount: 0,
      types: types,
      primaryType: primaryType,
    );
  }

  test('uses the structured Places primary type first', () {
    final cuisine = RestaurantCuisineClassifier.classify(
      restaurant(name: 'ABC', primaryType: 'malaysian_restaurant'),
    );

    expect(cuisine.id, 'local_food');
    expect(cuisine.emoji, '🇲🇾');
  });

  test('recognises a specific type from the Places types list', () {
    final cuisine = RestaurantCuisineClassifier.classify(
      restaurant(
        name: 'ABC',
        primaryType: 'restaurant',
        types: ['restaurant', 'sushi_restaurant'],
      ),
    );

    expect(cuisine.id, 'japanese');
  });

  test('the main type decides when several cuisines are listed', () {
    final both = restaurant(
      name: 'ABC',
      primaryType: 'japanese_restaurant',
      types: ['japanese_restaurant', 'malaysian_restaurant', 'cafe'],
    );
    expect(RestaurantCuisineClassifier.classify(both).id, 'japanese');
    // Favourites keeps its existing grouping.
    expect(
      RestaurantCuisineClassifier.classifyByAnyType(both).id,
      'local_food',
    );
  });

  test('a main type without a cuisine falls back to the listed types', () {
    for (final mainType in ['restaurant', 'shopping_mall', null]) {
      final place = restaurant(
        name: 'ABC',
        primaryType: mainType,
        types: ['korean_restaurant'],
      );
      expect(RestaurantCuisineClassifier.classify(place).id, 'korean');
    }
  });

  test('uses a cautious name fallback for generic restaurants', () {
    final cuisine = RestaurantCuisineClassifier.classify(
      restaurant(name: 'Auntie Mei Nasi Lemak', primaryType: 'restaurant'),
    );

    expect(cuisine.id, 'local_food');
  });

  test('keeps unknown cuisine generic', () {
    final cuisine = RestaurantCuisineClassifier.classify(
      restaurant(name: 'ABC Dining', primaryType: 'restaurant'),
    );

    expect(cuisine.id, 'restaurant');
    expect(cuisine.emoji, '🍽️');
  });

  test('map cuisines align with Food Preferences', () {
    final cuisines = RestaurantCuisineClassifier.preferenceCuisines;

    expect(cuisines.map((cuisine) => cuisine.id), [
      'local_food',
      'chinese',
      'indian',
      'japanese',
      'korean',
      'thai',
      'western',
      'indonesian',
      'vietnamese',
      'italian',
      'mexican',
      'middle_eastern',
      'cafe_dessert',
    ]);
    expect(cuisines.map((cuisine) => cuisine.emoji), [
      '🇲🇾',
      '🥡',
      '🍛',
      '🍣',
      '🍲',
      '🍜',
      '🍔',
      '🍢',
      '🍜',
      '🍝',
      '🌮',
      '🧆',
      '🍰',
    ]);
  });
}
