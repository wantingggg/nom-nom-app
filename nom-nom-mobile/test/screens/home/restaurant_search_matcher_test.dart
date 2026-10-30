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

  test('cycles through partial-name branch suggestions on each submit', () {
    const suggestions = [
      RestaurantPlaceSuggestion(
        placeId: 'village-park-damansara',
        displayText: 'Village Park Restaurant, Damansara Utama',
        mainText: 'Village Park Restaurant',
        secondaryText: 'Damansara Utama, Petaling Jaya',
      ),
      RestaurantPlaceSuggestion(
        placeId: 'village-park-subang',
        displayText: 'Village Park Restaurant, Subang Jaya',
        mainText: 'Village Park Restaurant',
        secondaryText: 'Subang Jaya, Selangor',
      ),
    ];
    final cycle = RestaurantSuggestionCycle()
      ..update('village park', suggestions);

    expect(cycle.next('village park')?.placeId, 'village-park-damansara');
    expect(cycle.next('village park')?.placeId, 'village-park-subang');
    expect(cycle.next('village park')?.placeId, 'village-park-damansara');
  });

  test('branch cycle resets when the partial search changes', () {
    const suggestions = [
      RestaurantPlaceSuggestion(
        placeId: 'first',
        displayText: 'First branch',
        mainText: 'Restaurant',
      ),
    ];
    final cycle = RestaurantSuggestionCycle()..update('village', suggestions);

    expect(cycle.next('different search'), isNull);
    cycle.clear();
    expect(cycle.next('village'), isNull);
  });
}
