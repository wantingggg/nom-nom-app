import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/profile_preferences.dart';

void main() {
  test('fresh profile preserves missing preferences as null', () {
    final preferences = ProfileRecommendationPreferences.fromFirestore({});

    expect(preferences.cuisineIds, isNull);
    expect(preferences.budgetPerPerson, isNull);
    expect(preferences.preferredDistanceKm, isNull);
    expect(preferences.halalRequired, isNull);
  });

  test('existing profile reads the exact saved preference fields', () {
    final preferences = ProfileRecommendationPreferences.fromFirestore({
      'cuisinePreferences': ['japanese', 'korean'],
      'budgetPerPerson': 30,
      'preferredDistanceKm': 4.5,
      'halalRequired': true,
    });

    expect(preferences.cuisineIds, ['japanese', 'korean']);
    expect(preferences.budgetPerPerson, 30.0);
    expect(preferences.preferredDistanceKm, 4.5);
    expect(preferences.halalRequired, isTrue);
  });
}
