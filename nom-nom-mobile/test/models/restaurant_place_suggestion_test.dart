import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant_place_suggestion.dart';

void main() {
  test('reads the compact restaurant autocomplete response', () {
    final value = RestaurantPlaceSuggestion.fromMap({
      'placeId': 'village-park',
      'displayText': 'Village Park Restaurant, Petaling Jaya, Malaysia',
      'mainText': 'Village Park Restaurant',
      'secondaryText': 'Petaling Jaya, Selangor',
    });
    expect(value.placeId, 'village-park');
    expect(value.mainText, 'Village Park Restaurant');
    expect(value.secondaryText, 'Petaling Jaya, Selangor');
  });
}
