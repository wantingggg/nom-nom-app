import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/screens/home/home_preference_policy.dart';
import 'package:nom_nom_mobile/screens/home/home_search_coordinator.dart';

const origin = RecommendationOrigin(
  source: RecommendationOriginSource.mapPosition,
  latitude: 3.14,
  longitude: 101.68,
);

void main() {
  test('saved profile values support multiple cuisines and decimals', () {
    final saved = HomeSavedPreferenceValues.fromProfile(
      {
        'cuisinePreferences': ['indian', 'japanese'],
        'budgetPerPerson': 40.5,
        'preferredDistanceKm': 2.5,
        'halalRequired': true,
      },
      supportedCuisines: {'indian', 'japanese'},
    );
    expect(saved.cuisines, ['indian', 'japanese']);
    expect(saved.cuisineOption, 'saved_cuisines');
    expect(saved.budget, 'budget:40.5');
    expect(saved.distance, 'distance:2.5');
    expect(saved.halalRequired, isTrue);
    final updated = HomeSavedPreferenceValues.fromProfile(
      {
        'cuisinePreferences': ['indian'],
        'budgetPerPerson': 25,
      },
      supportedCuisines: {'indian', 'japanese'},
    );
    expect(updated.cuisineOption, 'indian');
    expect(updated.budget, 'budget:25.0');
    expect(updated.distance, 'any');
  });

  test(
    'neutral filters do not convert saved profile preferences into constraints',
    () {
      final json = const HomeExplicitFilters()
          .request(origin: origin, searchQuery: '')
          .toJson();
      final directory = json['directory'] as Map<String, dynamic>;
      expect(directory['cuisineIds'], isNull);
      expect(directory['budget'], {'kind': 'any'});
      expect(directory['distance'], {'kind': 'any'});
      expect(json.containsKey('profile'), isFalse);
    },
  );

  test('explicit cuisine, budget and distance remain in the request', () {
    final json = const HomeExplicitFilters(
      cuisineIds: ['indian'],
      budgetMyr: 25,
      maximumDistanceKm: 3,
    ).request(origin: origin, searchQuery: '').toJson();
    final directory = json['directory'] as Map<String, dynamic>;
    expect(directory['cuisineIds'], ['indian']);
    expect(directory['budget'], {
      'kind': 'up_to',
      'amountMyr': 25.0,
      'mode': 'strict',
    });
    expect(directory['distance'], {'kind': 'within', 'maxKm': 3.0});
  });

  test('Apply makes unchanged displayed saved values explicit', () {
    final applied = HomeExplicitFilters.fromDisplayed(
      cuisineOption: 'indian',
      savedCuisines: ['indian'],
      activeCuisines: const [],
      budgetMyr: 30,
      maximumDistanceKm: 3,
      minimumRating: null,
      halalRequired: true,
    );
    final fields =
        applied.request(origin: origin, searchQuery: '').toJson()['directory']
            as Map;
    expect(fields['cuisineIds'], ['indian']);
    expect(fields['budget'], {
      'kind': 'up_to',
      'amountMyr': 30.0,
      'mode': 'strict',
    });
    expect(fields['distance'], {'kind': 'within', 'maxKm': 3.0});
    expect(fields['halalRequired'], true);
  });

  test(
    'Apply captures all displayed saved cuisines and preserves active set',
    () {
      HomeExplicitFilters build(String option) =>
          HomeExplicitFilters.fromDisplayed(
            cuisineOption: option,
            savedCuisines: ['indian', 'japanese'],
            activeCuisines: ['thai', 'korean'],
            budgetMyr: null,
            maximumDistanceKm: null,
            minimumRating: null,
            halalRequired: false,
          );
      expect(build('saved_cuisines').cuisineIds, ['indian', 'japanese']);
      expect(build('active_cuisines').cuisineIds, ['thai', 'korean']);
      expect(build('all').cuisineIds, isEmpty);
      expect(
        (build(
              'saved_cuisines',
            ).request(origin: origin, searchQuery: '').toJson()['directory']
            as Map)['cuisineIds'],
        ['indian', 'japanese'],
      );
    },
  );

  test(
    'resetting filters sends neutral values while leaving profile to backend',
    () {
      final json = const HomeExplicitFilters()
          .request(origin: origin, searchQuery: '')
          .toJson();
      expect((json['directory'] as Map)['cuisineIds'], isNull);
      expect(json.containsKey('profile'), isFalse);
    },
  );

  test(
    'legacy path requires halal if either profile or explicit filter requires it',
    () {
      expect(const HomeExplicitFilters().effectiveLegacyHalal(true), isTrue);
      expect(
        const HomeExplicitFilters(
          halalRequired: true,
        ).effectiveLegacyHalal(false),
        isTrue,
      );
      expect(const HomeExplicitFilters().effectiveLegacyHalal(false), isFalse);
    },
  );

  test(
    'refresh uses visible map position and falls back to committed centre',
    () {
      expect(
        selectHomeSearchCenter(
          committedCenter: 'committed',
          visibleCenter: 'visible',
        ),
        'visible',
      );
      expect(selectHomeSearchCenter(committedCenter: 'committed'), 'committed');
    },
  );
}
