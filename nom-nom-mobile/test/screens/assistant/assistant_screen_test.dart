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
            'budgetMyr': 30,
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
              'priceRange': {
                'startPrice': {'currencyCode': 'MYR', 'units': '10'},
                'endPrice': {'currencyCode': 'MYR', 'units': '20'},
              },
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
    expect(tip.text, contains('fits your preferred RM30 budget.'));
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
    expect(
      formatRecommendationReasons(details.recommendationContext!).detailed,
      contains('fits your preferred RM30 budget.'),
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
  group('reopened comparison card', () {
    const intro = "Let's take a closer look";
    const note =
        'These are current Google details, so they may differ from when I '
        'first suggested these places.';
    const longName =
        'Shin Jjajang•Budae Jjigae | Formerly Known As Tsuruhashi: Charcoal '
        'Fire • NU Sentral';

    Future<void> open(
      WidgetTester tester,
      List<(String, String, List<String>)> answers, {
      double width = 390,
      double textScale = 1,
    }) async {
      await tester.binding.setSurfaceSize(Size(width, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = _Client();
      final session = {
        'sessionId': '123e4567-e89b-42d3-a456-426614174000',
        'revision': 4,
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
              for (final (title, kind, points) in answers)
                {
                  'role': 'assistant',
                  'text': title,
                  'createdAt': '2026-11-18T10:00:00.000Z',
                  'explanation': {
                    'kind': kind,
                    'title': title,
                    'points': points,
                  },
                },
            ],
          },
        ]);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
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
    }

    const overview = [
      'Cafe One\nGoogle rating: 4.9 stars\nGoogle reviews: 354\n'
          'Estimated price: RM1–20',
      '$longName\nGoogle rating: Unavailable\nGoogle reviews: 1,887\n'
          'Google price level: inexpensive\n'
          'Distance: 1.2 km from you, in a straight line',
      'Current details were unavailable for 1 of them.',
      note,
    ];

    testWidgets('shows aligned rows, a divider, a note and the logo', (
      tester,
    ) async {
      await open(tester, [(intro, 'comparison', overview)]);
      expect(find.text(intro), findsOneWidget);
      for (final name in ['Cafe One', longName]) {
        expect(
          tester.widget<Text>(find.text(name)).style!.fontWeight,
          FontWeight.w700,
        );
      }
      for (final text in [
        '⭐ 4.9',
        '354',
        'RM1–20',
        'Unavailable',
        '1,887',
        'inexpensive',
        '1.2 km from you, in a straight line',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // Labels share the left edge and values the right edge.
      expect(
        tester.getTopLeft(find.text('Estimated price')).dx,
        tester.getTopLeft(find.text('Cafe One')).dx,
      );
      expect(
        tester.getTopRight(find.text('354')).dx,
        closeTo(tester.getTopRight(find.text('RM1–20')).dx, .1),
      );
      expect(
        tester.getTopRight(find.text('⭐ 4.9')).dx,
        closeTo(tester.getTopRight(find.text('1,887')).dx, .1),
      );
      final divider = tester.getCenter(find.byType(Divider)).dy;
      expect(
        divider,
        greaterThan(tester.getBottomLeft(find.text('RM1–20')).dy),
      );
      expect(divider, lessThan(tester.getTopLeft(find.text(longName)).dy));

      final info = find.textContaining(note);
      expect(tester.widget<Text>(info).data, contains('unavailable for 1'));
      final box = find
          .ancestor(of: info, matching: find.byType(Container))
          .first;
      final boxStyle = tester.widget<Container>(box).decoration;
      expect((boxStyle! as BoxDecoration).color, const Color(0xFFFFFBEB));
      final card = find.ancestor(of: box, matching: find.byType(Container));
      final cardStyle = tester.widget<Container>(card.first).decoration;
      expect((cardStyle! as BoxDecoration).color, Colors.white);

      final logo = find.byType(GoogleMapsAttribution);
      expect(logo, findsOneWidget);
      expect(
        tester.getTopLeft(logo).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(box).dy),
      );
      expect(
        tester.getTopRight(logo).dx,
        closeTo(tester.getTopRight(box).dx, .1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a narrow screen with large text', (tester) async {
      await open(
        tester,
        [(intro, 'comparison', overview)],
        width: 320,
        textScale: 2,
      );
      expect(find.text(longName), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a one-question answer stays a sentence', (tester) async {
      const winner = 'Cafe: One has the highest rating (4.9 stars on Google).';
      await open(tester, [
        ("Here's what I found", 'comparison', [winner, note]),
      ]);
      expect(find.text(winner), findsOneWidget);
      expect(find.text(note), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
      expect(find.byType(Divider), findsNothing);
      expect(find.byType(GoogleMapsAttribution), findsOneWidget);
    });

    testWidgets('other answer cards keep their design', (tester) async {
      await open(tester, [
        ('Current restaurant', 'restaurant_reason', ['It serves Thai food.']),
        ('How it ranks', 'ranking_method', ['Filters come first.']),
      ]);
      expect(find.text('Current restaurant'), findsNWidgets(2));
      expect(find.text('• It serves Thai food.'), findsOneWidget);
      expect(find.text('• Filters come first.'), findsOneWidget);
      expect(find.byType(GoogleMapsAttribution), findsOneWidget);
    });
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
