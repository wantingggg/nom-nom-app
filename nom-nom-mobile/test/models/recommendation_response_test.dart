import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';

Map<String, dynamic> responseFixture({
  String status = 'ranked',
  bool includeResults = true,
}) {
  final item = <String, dynamic>{
    'restaurant': {
      'placeId': 'place-a',
      'name': 'Sakura Dining',
      'formattedAddress': 'Bandar Sunway',
      'latitude': 3.0738,
      'longitude': 101.607,
      'primaryType': 'japanese_restaurant',
      'types': ['japanese_restaurant', 'restaurant'],
      'businessStatus': 'OPERATIONAL',
      'rating': null,
      'userRatingCount': null,
      'priceRange': null,
      'priceLevel': null,
      'photoName': 'places/place-a/photos/photo-1',
      'photoAttributions': [
        {
          'displayName': 'Example Photographer',
          'uri': 'https://example.com/photographer',
        },
      ],
      'openingHours': null,
    },
    'cuisineEvidence': [
      {
        'cuisineId': 'japanese',
        'score': 10,
        'kind': 'structured_type',
        'matchedValue': 'japanese_restaurant',
      },
    ],
    'priceAssessments': [
      {
        'classification': 'price_unavailable',
        'source': 'none',
        'budgetMyr': 30,
        'lowerMyr': null,
        'upperMyr': null,
        'currencyCode': null,
        'confidence': 'unknown',
        'note': 'No usable Google price evidence.',
      },
    ],
    'distanceKm': 1.25,
    'halalStatus': 'halal_unknown',
    'budgetGroup': 'main',
    'topsisRank': 1,
    'displayPosition': 1,
    'relativeCloseness': 0.73,
    'explanations': [
      {
        'code': 'cuisine_structured_match',
        'text': 'Matches Japanese cuisine.',
        'evidenceSource': 'google_places_type',
      },
    ],
    'caveats': [
      'rating_unavailable',
      'review_count_unavailable',
      'price_unavailable',
    ],
  };
  return {
    'status': status,
    'origin': {'source': 'gps', 'latitude': 3.0738, 'longitude': 101.607},
    'mainResults': includeResults ? [item] : <Object>[],
    'alternatives': includeResults
        ? [
            {...item, 'budgetGroup': 'alternative', 'displayPosition': 2},
          ]
        : <Object>[],
    'counts': {
      'received': includeResults ? 3 : 0,
      'eligible': includeResults ? 2 : 0,
      'main': includeResults ? 1 : 0,
      'alternatives': includeResults ? 1 : 0,
      'excluded': includeResults ? 1 : 0,
    },
    'exclusionReasons': includeResults ? {'distance_exceeded': 1} : {},
    'retrievalWarnings': ['google_nearby_radius_capped'],
    'error': null,
  };
}

void main() {
  test(
    'accepts optional versioned explanation context and older responses',
    () {
      final old = RecommendationResponse.fromJson(responseFixture());
      expect(old.explanationContext, isNull);
      final map = responseFixture()
        ..['explanationContext'] = {
          'version': 1,
          'soft': {
            'cuisineIds': ['japanese'],
            'budgetMyr': 30,
          },
          'constraints': {'maximumDistanceKm': 5},
          'criteriaPriorities': <Object>[],
        };
      final current = RecommendationResponse.fromJson(map);
      expect(current.explanationContext?['version'], 1);
      expect(current.mainResults.single.restaurant.placeId, 'place-a');
    },
  );

  test('deserializes main results, alternatives, and nullable evidence', () {
    final response = RecommendationResponse.fromJson(responseFixture());

    expect(response.status, RecommendationResponseStatus.ranked);
    expect(response.mainResults, hasLength(1));
    expect(response.alternatives, hasLength(1));
    expect(response.alternatives.single.budgetGroup, 'alternative');
    expect(response.mainResults.single.restaurant.rating, isNull);
    expect(response.mainResults.single.restaurant.userRatingCount, isNull);
    expect(response.mainResults.single.restaurant.priceRange, isNull);
    expect(
      response.mainResults.single.restaurant.photoName,
      'places/place-a/photos/photo-1',
    );
    expect(
      response
          .mainResults
          .single
          .restaurant
          .photoAttributions
          .single
          .displayName,
      'Example Photographer',
    );
    expect(
      response.mainResults.single.restaurant.photoAttributions.single.uri,
      'https://example.com/photographer',
    );
    expect(response.mainResults.single.restaurant.openingHours, isNull);
    expect(
      response.mainResults.single.priceAssessments.single.lowerMyr,
      isNull,
    );
    expect(response.mainResults.single.relativeCloseness, 0.73);
    expect(response.exclusionReasons['distance_exceeded'], 1);
  });

  test('deserializes ranked, unranked, and no-result statuses', () {
    expect(
      RecommendationResponse.fromJson(responseFixture()).status,
      RecommendationResponseStatus.ranked,
    );
    expect(
      RecommendationResponse.fromJson(
        responseFixture(status: 'unranked'),
      ).status,
      RecommendationResponseStatus.unranked,
    );
    final noResults = RecommendationResponse.fromJson(
      responseFixture(status: 'no_eligible_candidates', includeResults: false),
    );
    expect(noResults.status, RecommendationResponseStatus.noEligibleCandidates);
    expect(noResults.mainResults, isEmpty);
    expect(noResults.alternatives, isEmpty);
  });

  test('deserializes safe priority conflict response', () {
    final fixture = responseFixture(
      status: 'priority_conflict',
      includeResults: false,
    );
    fixture['error'] = {
      'code': 'priority_conflict',
      'message': 'The importance statements conflict.',
    };

    final response = RecommendationResponse.fromJson(fixture);

    expect(response.status, RecommendationResponseStatus.priorityConflict);
    expect(response.error?.code, 'priority_conflict');
  });
}
