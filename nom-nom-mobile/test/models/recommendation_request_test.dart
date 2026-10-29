import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';

void main() {
  test('serializes a complete recommendation request contract', () {
    const request = RecommendationRequest(
      mode: RecommendationMode.ai,
      origin: RecommendationOrigin(
        source: RecommendationOriginSource.selectedArea,
        latitude: 3.0738,
        longitude: 101.607,
        label: 'Bandar Sunway',
      ),
      directory: RecommendationDirectoryFilters(
        cuisineIds: ['japanese'],
        budget: RecommendationBudgetFilter.upTo(amountMyr: 30),
        distance: RecommendationDistanceFilter.within(5),
        minimumRating: 4,
        halalRequired: true,
      ),
      chatbot: RecommendationChatbotPreferences(
        soft: RecommendationChatbotSoftPreferences(cuisineIds: ['korean']),
        ahpPriorities: [
          RecommendationPriorityStatement.mostImportant([
            RecommendationCriterion.distance,
          ]),
        ],
      ),
      searchQuery: 'late dinner',
    );

    final json = request.toJson();

    expect(json['mode'], 'ai');
    expect(json['origin'], {
      'source': 'selected_area',
      'latitude': 3.0738,
      'longitude': 101.607,
      'label': 'Bandar Sunway',
    });
    expect((json['directory'] as Map)['budget'], {
      'kind': 'up_to',
      'amountMyr': 30.0,
      'mode': 'flexible',
    });
    expect((json['directory'] as Map)['distance'], {
      'kind': 'within',
      'maxKm': 5.0,
    });
    expect(((json['chatbot'] as Map)['ahpPriorities'] as List).single, {
      'kind': 'most_important',
      'criteria': ['distance'],
    });
    expect(json.containsKey('uid'), isFalse);
    expect(json.containsKey('profile'), isFalse);
    expect(json.containsKey('candidates'), isFalse);
  });

  test('serializes Any Price and Any Distance without constraints', () {
    const request = RecommendationRequest(
      mode: RecommendationMode.directory,
      origin: RecommendationOrigin(
        source: RecommendationOriginSource.gps,
        latitude: 3,
        longitude: 101,
      ),
      directory: RecommendationDirectoryFilters(
        budget: RecommendationBudgetFilter.any(),
        distance: RecommendationDistanceFilter.any(),
      ),
    );

    final directory = request.toJson()['directory'] as Map;
    expect(directory['budget'], {'kind': 'any'});
    expect(directory['distance'], {'kind': 'any'});
  });
}
