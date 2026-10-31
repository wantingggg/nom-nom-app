import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/models/restaurant_place_suggestion.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_search_matcher.dart';

const restaurants = [
  Restaurant(
    id: 'sakura',
    name: 'Sakura Dining',
    address: 'Bandar Sunway',
    latitude: 3.07,
    longitude: 101.6,
    userRatingCount: 0,
    types: ['japanese_restaurant'],
  ),
  Restaurant(
    id: 'mochi',
    name: 'Mochi Dessert House',
    address: 'Subang Jaya',
    latitude: 3.08,
    longitude: 101.59,
    userRatingCount: 0,
    types: ['dessert_shop'],
  ),
];

void main() {
  test('matches an exact restaurant name without case sensitivity', () {
    expect(
      findExactRestaurantNameMatch(restaurants, 'sakura dining')?.id,
      'sakura',
    );
  });

  test('normalizes surrounding and repeated spaces', () {
    expect(
      findExactRestaurantNameMatch(
        restaurants,
        '  Mochi   Dessert House  ',
      )?.id,
      'mochi',
    );
  });

  test('does not auto-select partial or blank searches', () {
    expect(findExactRestaurantNameMatch(restaurants, 'Sakura'), isNull);
    expect(findExactRestaurantNameMatch(restaurants, '   '), isNull);
  });

  test('accepts cuisine-specific restaurant subtypes', () {
    const restaurant = Restaurant(
      id: 'village-park',
      name: 'Village Park Restaurant',
      address: 'Petaling Jaya',
      latitude: 3.13,
      longitude: 101.62,
      userRatingCount: 100,
      primaryType: 'malaysian_restaurant',
      types: ['malaysian_restaurant', 'restaurant', 'food'],
    );

    expect(isSupportedFoodRestaurant(restaurant), isTrue);
    expect(hasValidRestaurantLocation(restaurant), isTrue);
  });

  test('rejects non-food places and invalid coordinates', () {
    const place = Restaurant(
      id: 'shopping-centre',
      name: 'Shopping Centre',
      address: 'Selangor',
      latitude: 0,
      longitude: 0,
      userRatingCount: 100,
      primaryType: 'shopping_mall',
      types: ['shopping_mall', 'point_of_interest'],
    );

    expect(isSupportedFoodRestaurant(place), isFalse);
    expect(hasValidRestaurantLocation(place), isFalse);
  });

  test('selection preserves the exact tapped branch Place ID', () {
    const suggestion = RestaurantPlaceSuggestion(
      placeId: 'village-park-damansara',
      displayText: 'Village Park Restaurant, Damansara Utama',
      mainText: 'Village Park Restaurant',
      secondaryText: 'Damansara Utama, Petaling Jaya',
    );
    const selectedBranch = Restaurant(
      id: 'village-park-damansara',
      name: 'Village Park Restaurant',
      address: 'Damansara Utama, Petaling Jaya',
      latitude: 3.134,
      longitude: 101.622,
      userRatingCount: 100,
      primaryType: 'malaysian_restaurant',
      types: ['malaysian_restaurant'],
    );
    const wrongBranch = Restaurant(
      id: 'village-park-other',
      name: 'Village Park Restaurant',
      address: 'Another branch',
      latitude: 3.1,
      longitude: 101.6,
      userRatingCount: 50,
      primaryType: 'malaysian_restaurant',
      types: ['malaysian_restaurant'],
    );

    expect(
      validateSelectedRestaurant(suggestion, selectedBranch)?.id,
      suggestion.placeId,
    );
    expect(validateSelectedRestaurant(suggestion, wrongBranch), isNull);
  });
}
