import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';

void main() {
  test('session titles are optional for legacy chats', () {
    final session = <String, dynamic>{
      'sessionId': 'session',
      'revision': 1,
      'updatedAt': '2026-11-17T10:00:00Z',
      'expiresAt': '2026-12-17T10:00:00Z',
    };
    expect(AssistantSessionSummary.fromJson(session).title, isNull);
    expect(
      AssistantSessionSummary.fromJson({...session, 'title': 'Lunch'}).title,
      'Lunch',
    );
  });
  test('turn request serializes revision and explicit origin', () {
    const request = AssistantTurnRequest(
      sessionId: '123e4567-e89b-42d3-a456-426614174000',
      expectedRevision: 4,
      message: 'halal Japanese under RM40',
      origin: RecommendationOrigin(
        source: RecommendationOriginSource.gps,
        latitude: 3.0738,
        longitude: 101.5183,
        label: 'Current location',
      ),
    );

    expect(request.toJson(), {
      'action': 'turn',
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'expectedRevision': 4,
      'message': 'halal Japanese under RM40',
      'origin': {
        'source': 'gps',
        'latitude': 3.0738,
        'longitude': 101.5183,
        'label': 'Current location',
      },
    });
  });

  test('recommendation response preserves null Google and Match values', () {
    final response = AssistantResponse.fromJson({
      'status': 'recommendation',
      'session': _session(2),
      'notices': <String>[],
      'recommendation': _recommendation(relativeCloseness: null),
    });

    final item = response.recommendation!.mainResults.single;
    expect(item.relativeCloseness, isNull);
    expect(item.restaurant.rating, isNull);
    expect(item.restaurant.userRatingCount, isNull);
    expect(item.restaurant.priceRange, isNull);
  });

  test('parses clarification, explanation and session history', () {
    final clarification = AssistantResponse.fromJson({
      'status': 'clarification',
      'session': _session(3),
      'question': 'Which location should I search around?',
      'issues': [
        {
          'code': 'origin',
          'message': 'Required',
          'fields': ['search_query'],
        },
      ],
    });
    expect(clarification.question, contains('location'));

    final explanation = AssistantResponse.fromJson({
      'status': 'explanation',
      'session': _session(4),
      'explanation': {
        'kind': 'match_score',
        'title': 'What the Match value means',
        'points': ['It is relative.'],
        'placeId': null,
      },
    });
    expect(explanation.explanation!.points, ['It is relative.']);

    final loaded = AssistantResponse.fromJson({
      'status': 'session_loaded',
      'session': _session(1),
      'messages': [
        {
          'role': 'user',
          'text': 'Sushi nearby',
          'createdAt': '2026-11-17T10:00:00.000Z',
          'responseKind': null,
        },
      ],
      'lastRecommendation': _recommendation(relativeCloseness: .8),
    });
    expect(loaded.messages.single.text, 'Sushi nearby');
    expect(loaded.lastRecommendation!.mainResults.single.relativeCloseness, .8);
  });
}

Map<String, dynamic> _session(int revision) => {
  'sessionId': '123e4567-e89b-42d3-a456-426614174000',
  'revision': revision,
  'updatedAt': '2026-11-17T10:00:00.000Z',
  'expiresAt': '2026-12-17T10:00:00.000Z',
};

Map<String, dynamic> _recommendation({required double? relativeCloseness}) => {
  'status': 'ranked',
  'origin': {
    'source': 'gps',
    'latitude': 3.0738,
    'longitude': 101.5183,
    'label': 'Current location',
  },
  'mainResults': [
    {
      'restaurant': {
        'placeId': 'place-1',
        'name': 'Tea Garden',
        'formattedAddress': null,
        'latitude': 3.08,
        'longitude': 101.52,
        'rating': null,
        'userRatingCount': null,
        'priceRange': null,
        'priceLevel': null,
        'photoName': null,
        'photoAttributions': <Object>[],
        'openingHours': null,
      },
      'cuisineEvidence': <Object>[],
      'priceAssessments': <Object>[],
      'distanceKm': .8,
      'halalStatus': 'halal_unknown',
      'budgetGroup': 'main',
      'topsisRank': relativeCloseness == null ? null : 1,
      'displayPosition': 1,
      'relativeCloseness': relativeCloseness,
      'explanations': <Object>[],
      'caveats': ['price_unavailable'],
    },
  ],
  'alternatives': <Object>[],
  'counts': {
    'received': 1,
    'eligible': 1,
    'main': 1,
    'alternatives': 0,
    'excluded': 0,
  },
  'exclusionReasons': <String, int>{},
  'retrievalWarnings': <String>[],
  'error': null,
};
