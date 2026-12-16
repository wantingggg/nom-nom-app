import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/utils/recommendation_explanation.dart';
import 'package:nom_nom_mobile/widgets/recommendation_tip.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Client implements AssistantCallableClient {
  final responses = <Object?>[
    {'status': 'session_list', 'sessions': <Object>[]},
    {
      'status': 'session_created',
      'session': {
        'sessionId': '123e4567-e89b-42d3-a456-426614174000',
        'revision': 0,
        'updatedAt': '2026-11-18T10:00:00.000Z',
        'expiresAt': '2026-12-18T10:00:00.000Z',
      },
    },
    {'status': 'session_list', 'sessions': <Object>[]},
  ];

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async =>
      responses.removeAt(0);
}

class _RouteCapture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

void main() {
  testWidgets(
    'assistant recommendation passes same evidence and null distance to details',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(500, 1300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = _Client();
      final session = {
        'sessionId': '123e4567-e89b-42d3-a456-426614174000',
        'revision': 1,
        'updatedAt': '2026-11-18T10:00:00.000Z',
        'expiresAt': '2026-12-18T10:00:00.000Z',
      };
      client.responses
        ..clear()
        ..addAll([
          {
            'status': 'session_list',
            'sessions': [session],
          },
          {
            'status': 'session_loaded',
            'session': session,
            'messages': [
              {
                'role': 'assistant',
                'text': 'Results',
                'createdAt': '2026-11-18T10:00:00.000Z',
                'responseKind': 'recommendation',
              },
            ],
            'lastRecommendation': {
              'status': 'ranked',
              'origin': {'source': 'gps', 'latitude': 3.0, 'longitude': 101.0},
              'explanationContext': {
                'version': 1,
                'soft': {
                  'cuisineIds': ['japanese'],
                  'preferredDistanceKm': 3,
                },
                'constraints': {'maximumDistanceKm': 5, 'budgets': []},
                'criteriaPriorities': <Object>[],
              },
              'mainResults': [
                {
                  'restaurant': {
                    'placeId': 'exact-place',
                    'name': 'Example Cafe',
                    'latitude': 3.0,
                    'longitude': 101.0,
                  },
                  'cuisineEvidence': [
                    {
                      'cuisineId': 'japanese',
                      'score': 10,
                      'kind': 'structured_type',
                    },
                  ],
                  'priceAssessments': <Object>[],
                  'distanceKm': null,
                  'halalStatus': 'halal_unknown',
                  'budgetGroup': 'main',
                  'topsisRank': 1,
                  'displayPosition': 1,
                  'relativeCloseness': 0.8,
                  'explanations': <Object>[],
                  'caveats': <Object>[],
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
              'retrievalWarnings': <Object>[],
              'error': null,
            },
          },
        ]);
      final observer = _RouteCapture();
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: AssistantScreen(
            service: AssistantService(
              callableClient: client,
              authState: _Auth(),
              enabled: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Example Cafe'), findsOneWidget);
      final tip = tester.widget<RecommendationTip>(
        find.byType(RecommendationTip),
      );
      expect(tip.text, contains('Japanese food'));
      await tester.tap(find.text('Example Cafe'));
      final route = observer.last as MaterialPageRoute<dynamic>;
      final details =
          route.builder(tester.element(find.text('Example Cafe')))
              as RestaurantDetailsScreen;
      expect(details.restaurant.id, 'exact-place');
      expect(details.distanceKm, isNull);
      expect(details.recommendationContext!.maximumDistanceKm, isNull);
      expect(
        details.recommendationContext!.effectiveSnapshot,
        contains('maximumDistanceKm'),
      );
      expect(
        formatRecommendationReasons(details.recommendationContext!).short,
        tip.text,
      );
      expect(
        formatRecommendationReasons(details.recommendationContext!).detailed,
        startsWith(tip.text),
      );
    },
  );

  testWidgets('immediate Assistant uses returned conversation context in tip', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 1,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    client.responses.add({
      'status': 'recommendation',
      'session': session,
      'recommendation': {
        'status': 'ranked',
        'origin': {'source': 'gps', 'latitude': 3.0, 'longitude': 101.0},
        'explanationContext': {
          'version': 1,
          'soft': {
            'cuisineIds': ['japanese'],
          },
          'constraints': {'maximumDistanceKm': 5, 'budgets': []},
          'criteriaPriorities': <Object>[],
        },
        'mainResults': [
          {
            'restaurant': {
              'placeId': 'place-now',
              'name': 'Current Cafe',
              'latitude': 3.0,
              'longitude': 101.0,
            },
            'cuisineEvidence': <Object>[],
            'priceAssessments': <Object>[],
            'distanceKm': 1.2,
            'halalStatus': 'halal_unknown',
            'budgetGroup': 'main',
            'topsisRank': 1,
            'displayPosition': 1,
            'relativeCloseness': 0.8,
            'explanations': <Object>[],
            'caveats': <Object>[],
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
        'retrievalWarnings': <Object>[],
        'error': null,
      },
    });
    final observer = _RouteCapture();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'within five kilometres');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final tip = tester.widget<RecommendationTip>(
      find.byType(RecommendationTip),
    );
    expect(tip.text, contains('within your 5 km limit'));
    await tester.tap(find.text('Current Cafe'));
    final route = observer.last as MaterialPageRoute<dynamic>;
    final details =
        route.builder(tester.element(find.text('Current Cafe')))
            as RestaurantDetailsScreen;
    expect(details.restaurant.id, 'place-now');
    expect(
      formatRecommendationReasons(details.recommendationContext!).short,
      tip.text,
    );
  });

  test('assistant single candidate label does not invent a score', () {
    expect(
      assistantRecommendationMatchLabel(score: null, singleCandidate: true),
      'Recommended',
    );
    expect(
      assistantRecommendationMatchLabel(score: null, singleCandidate: false),
      'Not ranked',
    );
    expect(
      assistantRecommendationMatchLabel(score: 0.83, singleCandidate: true),
      '83% Match',
    );
  });

  testWidgets('restored chat shows aligned mascots and wraps long messages', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 1,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    const userText =
        'Please find a restaurant with a long description that should wrap safely across several lines.';
    const assistantText =
        'Here is a response with details that should also wrap safely on a narrow phone screen.';
    client.responses
      ..clear()
      ..addAll([
        {
          'status': 'session_list',
          'sessions': [session],
        },
        {
          'status': 'session_loaded',
          'session': session,
          'messages': [
            {
              'role': 'user',
              'text': userText,
              'createdAt': '2026-11-18T10:00:00.000Z',
            },
            {
              'role': 'assistant',
              'text': assistantText,
              'createdAt': '2026-11-18T10:00:01.000Z',
              'responseKind': 'explanation',
              'explanation': {
                'kind': 'restaurant_reason',
                'title': 'Current restaurant',
                'placeId': 'place-one',
                'points': ['It serves Japanese food.'],
              },
            },
          ],
        },
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(userText), findsOneWidget);
    expect(find.text(assistantText), findsOneWidget);
    expect(find.textContaining('It serves Japanese food.'), findsOneWidget);
    expect(find.byType(NomNomProfileMascot), findsOneWidget);
    final userRow = find
        .ancestor(of: find.text(userText), matching: find.byType(Row))
        .first;
    final assistantRow = find
        .ancestor(of: find.text(assistantText), matching: find.byType(Row))
        .first;
    final userAvatar = find.descendant(
      of: userRow,
      matching: find.byType(NomNomProfileMascot),
    );
    final assistantAvatar = find.descendant(
      of: assistantRow,
      matching: find.byType(NomNomAiGuideMascot),
    );
    expect(
      tester.getRect(userAvatar).left,
      greaterThan(tester.getRect(find.text(userText)).right),
    );
    expect(
      tester.getRect(assistantAvatar).right,
      lessThan(tester.getRect(find.text(assistantText)).left),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('current Google details in a reopened chat are attributed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 4,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    Map<String, Object> saved(
      String text, [
      String? kind,
      List<String> points = const [],
    ]) => {
      'role': 'assistant',
      'text': text,
      'createdAt': '2026-11-18T10:00:00.000Z',
      if (kind != null)
        'explanation': {'kind': kind, 'title': 'Title $kind', 'points': points},
    };
    client.responses
      ..clear()
      ..addAll([
        {
          'status': 'session_list',
          'sessions': [session],
        },
        {
          'status': 'session_loaded',
          'session': session,
          'messages': [
            saved('We looked at some recommendations together earlier.'),
            saved('Compared', 'comparison', [
              'Cafe One\nGoogle rating: 4.5 stars',
              'Cafe Two\nGoogle rating: Unavailable',
            ]),
            saved('Details', 'restaurant_reason', ['It serves Thai food.']),
            saved('Ranking', 'ranking_method', ['How it works.']),
          ],
        },
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The comparison and the restaurant answer, not the fixed messages.
    final logo = find.byType(GoogleMapsAttribution);
    expect(logo, findsNWidgets(2));
    final comparison = find.textContaining('Cafe Two\n• Google rating');
    final image = find.descendant(of: logo.first, matching: find.byType(Image));
    expect(
      tester.getTopLeft(image).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(comparison).dy),
    );
    expect(
      tester.getTopLeft(image).dx,
      closeTo(tester.getTopLeft(comparison).dx, 1),
    );
    expect(
      tester.getTopLeft(find.text('Title restaurant_reason')).dy,
      greaterThan(tester.getBottomLeft(image).dy),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('shows guidance without a refresh button for saved results', (
    tester,
  ) async {
    final client = _Client();
    final session = {
      'sessionId': '123e4567-e89b-42d3-a456-426614174000',
      'revision': 1,
      'updatedAt': '2026-11-18T10:00:00.000Z',
      'expiresAt': '2026-12-18T10:00:00.000Z',
    };
    client.responses
      ..clear()
      ..addAll([
        {
          'status': 'session_list',
          'sessions': [session],
        },
        {
          'status': 'session_loaded',
          'session': session,
          'messages': <Object>[],
          'recommendationRefreshRequired': true,
        },
      ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text(
        'Earlier recommendation cards are unavailable. '
        'You can ask about your latest recommendations if their references are available.',
      ),
      findsOneWidget,
    );
    expect(find.text('Refresh recommendations'), findsNothing);
    expect(client.responses, isEmpty);
  });
  testWidgets('renders reference header, welcome, prompts and five-tab nav', (
    tester,
  ) async {
    final service = AssistantService(
      callableClient: _Client(),
      authState: _Auth(),
      enabled: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: AssistantScreen(service: service)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('AI Guide'), findsOneWidget);
    expect(find.text('Natural language food recommendation'), findsOneWidget);
    expect(find.textContaining("Hi there! I'm Nom Nom"), findsOneWidget);
    expect(find.textContaining('Halal Japanese under RM40'), findsOneWidget);
    expect(find.text('AI Assistant'), findsOneWidget);
    expect(find.text('Group Dining'), findsOneWidget);
    expect(find.text('Directory'), findsOneWidget);
    expect(find.text('Favourites'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.byTooltip('New chat'), findsOneWidget);
    expect(find.byTooltip('Send message'), findsOneWidget);

    final scaffoldRect = tester.getRect(find.byType(Scaffold).first);
    final newChatCenter = tester.getCenter(find.byIcon(Icons.refresh_rounded));
    expect(newChatCenter.dx, closeTo(scaffoldRect.right - 12 - 22, .1));
  });
}
