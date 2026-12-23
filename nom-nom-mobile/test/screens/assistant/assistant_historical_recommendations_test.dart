import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_historical_recommendations.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/services/restaurant_service.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';
import 'package:nom_nom_mobile/widgets/halal_evidence_label.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';
import 'package:nom_nom_mobile/widgets/recommendation_tip.dart';
import 'assistant_paging_fixtures.dart';

// Synthetic Place IDs and mocked details only.

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

Restaurant _restaurant(String id, {String? name}) => Restaurant(
  id: id,
  name: name ?? 'Current $id',
  address: 'Synthetic address',
  latitude: 3,
  longitude: 101,
  rating: 4.2,
  userRatingCount: 10,
  types: const ['restaurant'],
);

/// Records every details request. Automatic by default; otherwise each
/// request waits until the test completes or fails it.
class _Details {
  _Details({this.automatic = true});
  final bool automatic;
  final requests = <String>[];
  final _pending = <String, List<Completer<Restaurant>>>{};
  final failures = <String, Object>{};

  Future<Restaurant> call(String id) {
    requests.add(id);
    if (failures.containsKey(id)) return Future.error(failures[id]!);
    if (automatic) return Future.value(_restaurant(id));
    final completer = Completer<Restaurant>();
    (_pending[id] ??= []).add(completer);
    return completer.future;
  }

  void complete(String id, [Restaurant? value]) =>
      _pending[id]!.removeAt(0).complete(value ?? _restaurant(id));
}

/// Group Dining service fake: records any selection-context request.
class _Group extends GroupDiningService {
  _Group() : super(currentUserId: () => 'host');
  final accounts = StreamController<String?>.broadcast(sync: true);
  int contextCalls = 0;
  @override
  Stream<String?> get accountChanges => accounts.stream;
  @override
  Future<String?> activeGroup() async => null;
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String id) =>
      const Stream.empty();
  @override
  Future<Map<String, dynamic>> assistantSelectionContext({
    required String groupId,
    required String sessionId,
    required int sessionRevision,
    required String placeId,
  }) async {
    contextCalls++;
    throw StateError('Historical cards must never request selection context.');
  }
}

/// Adds history references to the assistant message of [turn].
Map<String, dynamic> withHistory(
  Map<String, dynamic> response,
  Map<int, Object?> byTurn,
) {
  for (final message in response['messages'] as List) {
    final map = message as Map<String, dynamic>;
    if (map['turnPart'] == 1 && byTurn.containsKey(map['turn'])) {
      map['historicalRecommendation'] = byTurn[map['turn']];
    }
  }
  return response;
}

Map<String, Object> available(
  List<String> main, [
  List<String> alt = const [],
]) => {'status': 'available', 'mainPlaceIds': main, 'alternativePlaceIds': alt};

List<String> ids(String prefix, int count) => [
  for (var i = 1; i <= count; i++) '$prefix-place-$i',
];

Future<PendingClient> _open(
  WidgetTester tester,
  Map<String, dynamic> firstPage, {
  required _Details details,
  _Group? group,
  VoidCallback? onOpenGroup,
  NavigatorObserver? observer,
  Future<String?> Function(String photoName)? photoUrlLoader,
  AssistantHistoricalDetailsLoader? detailsLoader,
  AssistantLocationLoader? locationLoader,
  ValueListenable<bool>? destination,
}) async {
  await tester.binding.setSurfaceSize(const Size(500, 3000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final client = PendingClient();
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [?observer],
      home: _maybeDestination(
        destination,
        AssistantScreen(
          service: AssistantService(
            callableClient: client,
            authState: _Auth(),
            enabled: true,
          ),
          historicalDetailsLoader: detailsLoader ?? details.call,
          photoUrlLoader: photoUrlLoader ?? (_) async => null,
          groupService: group,
          onOpenGroup: onOpenGroup,
          locationLoader: locationLoader ?? _noLocation,
        ),
      ),
    ),
  );
  client.complete({
    'status': 'session_page',
    'sessions': [
      {...sessionJson(sessionA, 6), 'title': 'Chat A'},
      {...sessionJson(sessionB, 2), 'title': 'Chat B'},
    ],
    'nextCursor': null,
  });
  await tester.pump();
  client.complete(firstPage);
  await tester.pump();
  await tester.pump();
  return client;
}

Widget _maybeDestination(ValueListenable<bool>? visible, Widget child) =>
    visible == null
    ? child
    : AssistantDestinationVisibility(visible: visible, child: child);

Future<AssistantCurrentLocation?> _noLocation({
  required bool allowPrompt,
}) async => null;

/// About 1.1 km north of the synthetic restaurants at (3, 101).
AssistantCurrentLocation _fix({
  double accuracy = 20,
  Duration age = Duration.zero,
}) => AssistantCurrentLocation(
  latitude: 3.01,
  longitude: 101,
  accuracyMeters: accuracy,
  capturedAt: DateTime.now().subtract(age),
);

/// Records every location request; each waits until the test answers it.
class _Location {
  final calls = <bool>[];
  final _pending = <Completer<AssistantCurrentLocation?>>[];

  Future<AssistantCurrentLocation?> call({required bool allowPrompt}) {
    calls.add(allowPrompt);
    final completer = Completer<AssistantCurrentLocation?>();
    _pending.add(completer);
    return completer.future;
  }

  void answer(AssistantCurrentLocation? value) =>
      _pending.removeAt(0).complete(value);
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 6; step++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Map<String, dynamic> liveTurn(int revision) => {
  'status': 'recommendation',
  'session': sessionJson(sessionA, revision),
  'recommendation': recommendationJson('live-place'),
  'notices': <Object>[],
};

/// A `restaurantDetails` response with the given `photos` list.
RestaurantDetails _details(String id, List<Map<String, Object?>> photos) =>
    RestaurantDetails.fromMap({
      'id': id,
      'name': 'Current $id',
      'address': 'Synthetic address',
      'latitude': 3.1,
      'longitude': 101.6,
      'rating': 4.7,
      'userRatingCount': 12,
      'types': ['restaurant'],
      'photos': photos,
    });

Map<String, Object?> _photo(
  String name, {
  String? source = 'https://maps.google.com/maps/contrib/1',
  List<Map<String, Object?>> attributions = const [
    {'displayName': 'Synthetic Author', 'uri': 'https://maps.google.com/u/1'},
  ],
  String? attributionName,
  String? attributionUri,
}) => {
  'name': name,
  'googleMapsUri': source,
  'attributions': attributions,
  'attributionName': attributionName,
  'attributionUri': attributionUri,
};

void main() {
  group('current distance', () {
    final restaurant = _restaurant('d-place');
    final now = DateTime.now();

    test('formats a reliable fix like the live cards', () {
      expect(historicalDistanceLabel(_fix(), restaurant, now: now), '1.1 km');
    });

    test('is omitted without a reliable fix', () {
      for (final location in [
        null,
        _fix(accuracy: 0),
        _fix(accuracy: -1),
        _fix(accuracy: 1500),
        _fix(age: const Duration(minutes: 16)),
        _fix(age: const Duration(minutes: -5)),
      ]) {
        expect(
          historicalDistanceLabel(location, restaurant, now: now),
          isNull,
          reason: '$location',
        );
      }
    });
  });

  group('photo mapping', () {
    test('uses the first photo with a safe source and its attributions', () {
      final restaurant = historicalRestaurantFromDetails(
        _details('p-1', [
          _photo('places/p-1/photos/unsafe', source: 'http://evil.test/x'),
          _photo('places/p-1/photos/no-source', source: null),
          _photo('places/p-1/photos/good'),
          _photo('places/p-1/photos/later'),
        ]),
      );
      expect(restaurant.id, 'p-1');
      expect(restaurant.name, 'Current p-1');
      expect(restaurant.rating, 4.7);
      expect(restaurant.latitude, 3.1);
      expect(restaurant.photoName, 'places/p-1/photos/good');
      expect(
        restaurant.photoGoogleMapsUri,
        'https://maps.google.com/maps/contrib/1',
      );
      expect(
        restaurant.photoAttributions.single.displayName,
        'Synthetic Author',
      );
      expect(
        restaurant.photoAttributions.single.uri,
        'https://maps.google.com/u/1',
      );
    });

    test('falls back to the single attribution fields', () {
      final restaurant = historicalRestaurantFromDetails(
        _details('p-2', [
          _photo(
            'places/p-2/photos/a',
            attributions: const [],
            attributionName: 'Legacy Author',
            attributionUri: 'https://maps.google.com/u/2',
          ),
        ]),
      );
      expect(restaurant.photoName, 'places/p-2/photos/a');
      expect(restaurant.photoAttributions.single.displayName, 'Legacy Author');
      expect(
        restaurant.photoAttributions.single.uri,
        'https://maps.google.com/u/2',
      );
    });

    test('keeps the placeholder without a valid photo', () {
      for (final photos in [
        <Map<String, Object?>>[],
        [_photo('places/p-3/photos/a', source: 'https://example.com/a')],
        [_photo('', source: 'https://maps.google.com/a')],
      ]) {
        final restaurant = historicalRestaurantFromDetails(
          _details('p-3', photos),
        );
        expect(restaurant.photoName, isNull);
        expect(restaurant.photoGoogleMapsUri, isNull);
        expect(restaurant.photoAttributions, isEmpty);
        expect(restaurant.name, 'Current p-3');
      }
    });
  });

  group('model', () {
    test(
      'absent references mean the feature is off; malformed are unavailable',
      () {
        expect(AssistantHistoricalRecommendation.fromJson(null), isNull);
        final valid = AssistantHistoricalRecommendation.fromJson(
          available(['main-place-1', 'main-place-2'], ['alt-place-1']),
        )!;
        expect(valid.available, isTrue);
        expect(valid.mainPlaceIds, ['main-place-1', 'main-place-2']);
        expect(valid.alternativePlaceIds, ['alt-place-1']);
        for (final bad in <Object?>[
          'available',
          {'status': 'unavailable'},
          {'status': 'other'},
          {
            ...available(['ok-place-1']),
            'mainPlaceIds': 'ok-place-1',
          },
          available(['ok-place-1', 'ok-place-1']),
          available(['ok-place-1'], ['ok-place-1']),
          available(['bad id!']),
          available(['abc']),
          {
            ...available(['ok-place-1']),
            'mainPlaceIds': [1],
          },
          available(ids('big', 101)),
        ]) {
          final parsed = AssistantHistoricalRecommendation.fromJson(bad);
          expect(parsed?.available, isFalse, reason: '$bad');
          expect(parsed?.count, 0);
        }
      },
    );

    test('references are read only on recommendation messages', () {
      AssistantSessionMessage message(String role, String? kind) =>
          AssistantSessionMessage.fromJson({
            'role': role,
            'text': 'x',
            'createdAt': '2026-11-17T10:00:00Z',
            'responseKind': ?kind,
            'historicalRecommendation': available(['planted-place']),
          });
      expect(
        message(
          'assistant',
          'recommendation',
        ).historicalRecommendation?.available,
        isTrue,
      );
      expect(
        message('assistant', 'no_results').historicalRecommendation?.available,
        isTrue,
      );
      expect(
        message('assistant', 'clarification').historicalRecommendation,
        isNull,
      );
      expect(message('user', null).historicalRecommendation, isNull);
    });
  });

  group('loader', () {
    AssistantHistoricalRecommendation refs(
      List<String> main, [
      List<String> alt = const [],
    ]) => AssistantHistoricalRecommendation.fromJson(available(main, alt))!;

    test('positions follow the stored order within each group', () {
      final loader = AssistantHistoricalRecommendationLoader(
        refs(
          ['m-place-3', 'm-place-1', 'm-place-2'],
          ['a-place-2', 'a-place-1'],
        ),
        _Details().call,
      );
      expect(loader.slots.map((s) => s.placeId), [
        'm-place-3',
        'm-place-1',
        'm-place-2',
        'a-place-2',
        'a-place-1',
      ]);
      expect(loader.slots.map((s) => s.rankLabel), [
        'Rank #1',
        'Rank #2',
        'Rank #3',
        'Alternative rank #1',
        'Alternative rank #2',
      ]);
      loader.dispose();
    });

    test(
      'nothing is requested until shown, then at most five per batch',
      () async {
        final details = _Details();
        final loader = AssistantHistoricalRecommendationLoader(
          refs(ids('m', 9), ids('a', 3)),
          details.call,
          // Larger than the display limit, to exercise Show More batches.
          displayLimit: 100,
        );
        expect(details.requests, isEmpty);
        loader.showMore();
        expect(details.requests, ids('m', 5));
        await pumpEventQueue();
        loader.showMore();
        expect(details.requests.sublist(5), [
          ...ids('m', 9).sublist(5),
          'a-place-1',
        ]);
        await pumpEventQueue();
        loader.showMore();
        expect(details.requests.sublist(10), ['a-place-2', 'a-place-3']);
        expect(loader.hasMore, isFalse);
        loader.showMore();
        expect(
          details.requests,
          hasLength(12),
          reason: 'each position is requested once',
        );
        loader.dispose();
      },
    );

    test(
      'unavailable places keep their positions; temporary failures retry',
      () async {
        final details = _Details()
          ..failures['m-place-2'] = const RestaurantServiceException(
            'gone',
            code: 'not-found',
          )
          ..failures['m-place-3'] = const RestaurantServiceException(
            'busy',
            code: 'internal',
          )
          ..failures['m-place-4'] = const AssistantHistoricalPlaceUnavailable();
        final loader = AssistantHistoricalRecommendationLoader(
          refs(ids('m', 5)),
          details.call,
        );
        loader.showMore();
        await pumpEventQueue();
        expect(loader.slots.map((s) => s.status), [
          HistoricalPlaceStatus.loaded,
          HistoricalPlaceStatus.unavailable,
          HistoricalPlaceStatus.failed,
          HistoricalPlaceStatus.unavailable,
          HistoricalPlaceStatus.loaded,
        ]);
        expect(loader.slots.map((s) => s.position), [1, 2, 3, 4, 5]);
        loader.retry(loader.slots[1]); // permanent: never retried
        loader.retry(loader.slots[0]); // loaded: never re-requested
        expect(details.requests.where((id) => id == 'm-place-2'), hasLength(1));
        expect(details.requests.where((id) => id == 'm-place-1'), hasLength(1));
        details.failures.remove('m-place-3');
        loader.retry(loader.slots[2]);
        loader.retry(loader.slots[2]); // already loading: no duplicate
        await pumpEventQueue();
        expect(details.requests.where((id) => id == 'm-place-3'), hasLength(2));
        expect(loader.slots[2].status, HistoricalPlaceStatus.loaded);
        loader.dispose();
      },
    );

    test(
      'details for a different place are unavailable, never substituted',
      () async {
        final loader = AssistantHistoricalRecommendationLoader(
          refs(['asked-place']),
          (_) async => _restaurant('other-place'),
        );
        loader.showMore();
        await pumpEventQueue();
        expect(loader.slots.single.status, HistoricalPlaceStatus.unavailable);
        expect(loader.slots.single.restaurant, isNull);
        loader.dispose();
      },
    );

    test(
      'Show More never overlaps a loading batch, however often it is tapped',
      () async {
        final details = _Details(automatic: false);
        final loader = AssistantHistoricalRecommendationLoader(
          refs(ids('m', 12)),
          details.call,
          // Larger than the display limit, to exercise Show More batches.
          displayLimit: 100,
        );
        expect(loader.canShowMore, isTrue);
        for (var i = 0; i < 4; i++) {
          loader.showMore();
        }
        expect(details.requests, ids('m', 5));
        expect(loader.inFlight, 5);
        expect(loader.canShowMore, isFalse);
        for (final id in ids('m', 4)) {
          details.complete(id);
        }
        await pumpEventQueue();
        loader.showMore();
        expect(
          details.requests,
          hasLength(5),
          reason: 'one request of the batch is still loading',
        );
        details.complete('m-place-5');
        await pumpEventQueue();
        expect(loader.canShowMore, isTrue);
        loader.showMore();
        loader.showMore();
        expect(details.requests.sublist(5), ids('m', 10).sublist(5));
        expect(loader.slots.map((s) => s.position), [
          for (var i = 1; i <= 12; i++) i,
        ]);
        loader.dispose();
        expect(loader.canShowMore, isFalse);
      },
    );

    test('retries never take a section past five requests in flight', () async {
      final details = _Details(automatic: false);
      final loader = AssistantHistoricalRecommendationLoader(
        refs(ids('m', 10)),
        details.call,
        // Larger than the display limit, to exercise Show More batches.
        displayLimit: 100,
      );
      loader.showMore();
      for (final id in ['m-place-1', 'm-place-2']) {
        details._pending[id]!
            .removeAt(0)
            .completeError(
              const RestaurantServiceException('busy', code: 'internal'),
            );
      }
      for (final id in ['m-place-3', 'm-place-4', 'm-place-5']) {
        details.complete(id);
      }
      await pumpEventQueue();
      expect(loader.slots.take(2).map((s) => s.status), [
        HistoricalPlaceStatus.failed,
        HistoricalPlaceStatus.failed,
      ]);
      loader.showMore();
      expect(loader.inFlight, 5);
      expect(loader.canRetry, isFalse);
      loader.retry(loader.slots[0]);
      loader.retry(loader.slots[1]);
      expect(details.requests, hasLength(10), reason: 'retries refused at 5');
      expect(loader.slots[0].status, HistoricalPlaceStatus.failed);

      details.complete('m-place-6');
      await pumpEventQueue();
      expect(loader.canRetry, isTrue);
      loader.retry(loader.slots[0]);
      loader.retry(loader.slots[1]);
      expect(loader.inFlight, 5);
      expect(details.requests.sublist(10), [
        'm-place-1',
      ], reason: 'only one slot was free');
      expect(loader.slots[1].status, HistoricalPlaceStatus.failed);
      expect(loader.canShowMore, isFalse, reason: 'retries also block batches');

      for (final id in ['m-place-1', ...ids('m', 10).sublist(6)]) {
        details.complete(id);
      }
      await pumpEventQueue();
      loader.retry(loader.slots[1]);
      details.complete('m-place-2');
      await pumpEventQueue();
      expect(
        loader.slots.map((s) => s.status).toSet(),
        {HistoricalPlaceStatus.loaded},
        reason: 'partial results kept; every retry recovered',
      );
      expect(loader.slots.map((s) => s.rankLabel).first, 'Rank #1');
      loader.dispose();
    });

    test('responses after dispose are ignored', () async {
      final details = _Details(automatic: false);
      final loader = AssistantHistoricalRecommendationLoader(
        refs(['late-place']),
        details.call,
      );
      var notified = 0;
      loader.addListener(() => notified++);
      loader.showMore();
      expect(notified, 1);
      loader.dispose();
      details.complete('late-place');
      await pumpEventQueue();
      expect(notified, 1);
      expect(loader.slots.single.restaurant, isNull);
    });
  });

  group('screen', () {
    testWidgets('restored cards load fresh photos like live cards', (
      tester,
    ) async {
      final photoRequests = <String>[];
      final details = _Details();
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 6, from: 1, to: 6, recommendationTurns: {2}),
          {
            2: available(['ph-place-1', 'ph-place-2']),
          },
        ),
        details: details,
        detailsLoader: (id) async {
          details.requests.add(id);
          return historicalRestaurantFromDetails(
            _details(id, [
              if (id == 'ph-place-1') _photo('places/$id/photos/a'),
            ]),
          );
        },
        photoUrlLoader: (name) async {
          photoRequests.add(name);
          return null;
        },
      );
      await tester.tap(find.text('View 2 earlier recommendations'));
      await _settle(tester);

      expect(details.requests, ['ph-place-1', 'ph-place-2']);
      expect(find.text('Current ph-place-1'), findsOneWidget);
      expect(find.text('Current ph-place-2'), findsOneWidget);
      // Only the place with a valid photo asks the shared thumbnail loader.
      expect(photoRequests, ['places/ph-place-1/photos/a']);
      final labels = tester
          .widgetList<GooglePhotoAttributionLabel>(
            find.byType(GooglePhotoAttributionLabel),
          )
          .toList();
      expect(labels, hasLength(1));
      expect(labels.single.attributions.single.displayName, 'Synthetic Author');
    });

    testWidgets(
      'restored recommendations show original ranks with current details, lazily',
      (tester) async {
        final details = _Details();
        final observer = _RouteCapture();
        await _open(
          tester,
          withHistory(
            page(
              sessionA,
              revision: 6,
              from: 1,
              to: 6,
              recommendationTurns: {2, 5},
            ),
            {
              2: available(ids('jp', 7), ['jp-alt-1']),
              5: available(['kr-place-1', 'kr-place-2']),
            },
          ),
          details: details,
          observer: observer,
        );
        // Eight stored places, but the live response showed only five.
        expect(find.text('View 5 earlier recommendations'), findsOneWidget);
        expect(find.text('View 2 earlier recommendations'), findsOneWidget);
        expect(
          details.requests,
          isEmpty,
          reason: 'nothing is fetched until requested',
        );

        await tester.tap(find.text('View 5 earlier recommendations'));
        await tester.pump();
        await tester.pump();
        expect(details.requests, ids('jp', 5));
        expect(
          find.text(
            'Earlier recommendations · ranks show Nom Nom\'s original '
            'recommendation order; restaurant details and distances are '
            'current.',
          ),
          findsOneWidget,
        );
        for (var i = 1; i <= 5; i++) {
          expect(find.text('Rank #$i'), findsOneWidget);
          expect(find.text('Current jp-place-$i'), findsOneWidget);
        }
        // Cards appear in the stored order.
        final tops = [
          for (var i = 1; i <= 5; i++)
            tester.getTopLeft(find.text('Current jp-place-$i')).dy,
        ];
        expect(tops, [...tops]..sort());
        // No historical Match percentage, explanation or Halal evidence is shown.
        expect(find.textContaining('% Match'), findsNothing);
        expect(find.byType(RecommendationTip), findsNothing);
        expect(find.byType(HalalEvidenceLabel), findsNothing);
        // Google attribution stays on every card.
        expect(find.byType(GoogleMapsAttribution), findsNWidgets(5));

        // Places the live response never showed are not offered.
        await _settle(tester);
        expect(details.requests, ids('jp', 5));
        expect(find.text('Rank #6'), findsNothing);
        expect(find.text('Alternatives'), findsNothing);
        expect(find.textContaining('Show more'), findsNothing);
        // The other message was never requested.
        expect(details.requests.where((id) => id.startsWith('kr-')), isEmpty);

        // Details open with fresh data only.
        await tester.tap(find.text('Current jp-place-2'));
        final route = observer.last as MaterialPageRoute<dynamic>;
        final screen =
            route.builder(tester.element(find.text('Current jp-place-1')))
                as RestaurantDetailsScreen;
        expect(screen.restaurant.id, 'jp-place-2');
        expect(screen.distanceKm, isNull);
        expect(screen.recommendationContext, isNull);
        expect(screen.halalStatus, isNull);
      },
    );

    testWidgets('rebuilds and older pages never repeat requests', (
      tester,
    ) async {
      final details = _Details();
      final client = await _open(
        tester,
        withHistory(
          page(
            sessionA,
            revision: 6,
            from: 3,
            to: 6,
            older: 3,
            recommendationTurns: {4},
          ),
          {4: available(ids('re', 3))},
        ),
        details: details,
      );
      await tester.tap(find.text('View 3 earlier recommendations'));
      await tester.pump();
      await tester.pump();
      expect(details.requests, ids('re', 3));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('Load earlier messages'));
      await tester.pump();
      client.complete(
        withHistory(
          page(sessionA, revision: 6, from: 1, to: 2, recommendationTurns: {1}),
          {
            1: available(['old-place-1']),
          },
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Current re-place-1'),
        findsOneWidget,
        reason: 'expanded state survives the prepend',
      );
      expect(find.text('View 1 earlier recommendation'), findsOneWidget);
      expect(details.requests, ids('re', 3));
    });

    testWidgets(
      'unavailable and failed places keep positions; retry recovers',
      (tester) async {
        final details = _Details()
          ..failures['fx-place-2'] = const RestaurantServiceException(
            'gone',
            code: 'not-found',
          )
          ..failures['fx-place-3'] = const RestaurantServiceException(
            'busy',
            code: 'unavailable',
          );
        await _open(
          tester,
          withHistory(
            page(
              sessionA,
              revision: 2,
              from: 1,
              to: 2,
              recommendationTurns: {2},
            ),
            {2: available(ids('fx', 3))},
          ),
          details: details,
        );
        await tester.tap(find.text('View 3 earlier recommendations'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Current fx-place-1'), findsOneWidget);
        expect(
          find.text('This restaurant is no longer available.'),
          findsOneWidget,
        );
        expect(
          find.text('Current details could not be loaded.'),
          findsOneWidget,
        );
        expect(find.text('Rank #2'), findsOneWidget);
        expect(find.text('Rank #3'), findsOneWidget);
        expect(
          find.text('Try again'),
          findsOneWidget,
          reason: 'only temporary failures offer retry',
        );
        details.failures.remove('fx-place-3');
        await tester.tap(find.text('Try again'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Current fx-place-3'), findsOneWidget);
        expect(details.requests, [
          'fx-place-1',
          'fx-place-2',
          'fx-place-3',
          'fx-place-3',
        ]);
      },
    );

    testWidgets('restored responses match the live cards and order', (
      tester,
    ) async {
      final details = _Details();
      await _open(
        tester,
        withHistory(
          page(
            sessionA,
            revision: 6,
            from: 1,
            to: 6,
            recommendationTurns: {2, 5},
          ),
          {
            // 3 main + 4 alternatives: live showed main 1-3, then alternatives 1-2.
            2: available(ids('mx', 3), ids('ax', 4)),
            // Fewer than five: all of them, as live.
            5: available(['few-place-1'], ['few-alt-1']),
          },
        ),
        details: details,
      );
      expect(find.text('View 5 earlier recommendations'), findsOneWidget);
      expect(find.text('View 2 earlier recommendations'), findsOneWidget);

      await tester.tap(find.text('View 5 earlier recommendations'));
      await _settle(tester);
      expect(details.requests, [...ids('mx', 3), ...ids('ax', 2)]);
      final order = [
        for (final id in [...ids('mx', 3), ...ids('ax', 2)])
          tester.getTopLeft(find.text('Current $id')).dy,
      ];
      expect(order, [...order]..sort());
      for (var i = 1; i <= 3; i++) {
        expect(find.text('Rank #$i'), findsOneWidget);
      }
      expect(find.text('Alternative rank #1'), findsOneWidget);
      expect(find.text('Alternative rank #2'), findsOneWidget);
      expect(find.text('Alternative rank #3'), findsNothing);
      expect(find.textContaining('Show more'), findsNothing);

      await tester.tap(find.text('View 2 earlier recommendations'));
      await _settle(tester);
      expect(details.requests.sublist(5), ['few-place-1', 'few-alt-1']);
      expect(find.textContaining('Show more'), findsNothing);
    });

    testWidgets('restored cards show the current distance like live cards', (
      tester,
    ) async {
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: available(['dist-place-1'], ['dist-alt-1']),
          },
        ),
        details: _Details(),
        locationLoader: ({required allowPrompt}) async => _fix(),
      );
      await tester.tap(find.text('View 2 earlier recommendations'));
      await _settle(tester);
      expect(find.text('⭐ 4.2  ·  1.1 km'), findsOneWidget);
      expect(find.text('⭐ 4.2  ·  1.1 km  ·  Alternative'), findsOneWidget);
    });

    testWidgets('distance is omitted when location is missing or inaccurate', (
      tester,
    ) async {
      for (final loader in <AssistantLocationLoader>[
        ({required allowPrompt}) async => null,
        ({required allowPrompt}) async => throw Exception('denied'),
        ({required allowPrompt}) async => _fix(accuracy: 5000),
        ({required allowPrompt}) async => _fix(age: const Duration(hours: 1)),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _open(
          tester,
          withHistory(
            page(
              sessionA,
              revision: 2,
              from: 1,
              to: 2,
              recommendationTurns: {2},
            ),
            {
              2: available(['dist-place-1']),
            },
          ),
          details: _Details(),
          locationLoader: loader,
        );
        await tester.tap(find.text('View 1 earlier recommendation'));
        await _settle(tester);
        expect(find.text('⭐ 4.2'), findsOneWidget);
        expect(find.textContaining('km'), findsNothing);
      }
    });

    testWidgets(
      'a late fix appears, and activation refreshes without prompting',
      (tester) async {
        final location = _Location();
        final visible = ValueNotifier(true);
        addTearDown(visible.dispose);
        await _open(
          tester,
          withHistory(
            page(
              sessionA,
              revision: 2,
              from: 1,
              to: 2,
              recommendationTurns: {2},
            ),
            {
              2: available(['dist-place-1']),
            },
          ),
          details: _Details(),
          locationLoader: location.call,
          destination: visible,
        );
        await tester.tap(find.text('View 1 earlier recommendation'));
        await _settle(tester);
        expect(location.calls, [true], reason: 'one startup request');
        expect(find.textContaining('km'), findsNothing);

        location.answer(_fix());
        await tester.pump();
        await tester.pump();
        expect(find.text('⭐ 4.2  ·  1.1 km'), findsOneWidget);

        // Leaving and returning refreshes once, without a permission prompt.
        visible.value = false;
        await tester.pump();
        expect(location.calls, [true]);
        visible.value = true;
        await tester.pump();
        expect(location.calls, [true, false]);
        location.answer(_fix(accuracy: 3000));
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('km'), findsNothing);
      },
    );

    testWidgets('a stale fix is dropped on activation before refreshing', (
      tester,
    ) async {
      final location = _Location();
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: available(['dist-place-1']),
          },
        ),
        details: _Details(),
        locationLoader: location.call,
        destination: visible,
      );
      // Reliable when it arrives; stale by the next activation.
      location.answer(_fix(age: const Duration(minutes: 14, seconds: 59)));
      await tester.tap(find.text('View 1 earlier recommendation'));
      await _settle(tester);
      visible.value = false;
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      visible.value = true;
      await tester.pump();
      expect(location.calls, [true, false]);
      expect(
        find.textContaining('km'),
        findsNothing,
        reason: 'the old fix is gone while the refresh is pending',
      );
      location.answer(_fix());
      await tester.pump();
      await tester.pump();
      expect(find.text('⭐ 4.2  ·  1.1 km'), findsOneWidget);
    });

    testWidgets('a fix that arrives after an account change is ignored', (
      tester,
    ) async {
      final location = _Location();
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      final group = _Group();
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: available(['dist-place-1']),
          },
        ),
        details: _Details(),
        group: group,
        locationLoader: location.call,
        destination: visible,
      );
      await tester.tap(find.text('View 1 earlier recommendation'));
      await _settle(tester);
      group.accounts.add('another-account');
      await tester.pump();
      // The previous account's conversation, and its cards, are discarded.
      expect(find.text('Current dist-place-1'), findsNothing);
      location.answer(_fix());
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('km'), findsNothing);
      visible.value = false;
      await tester.pump();
      visible.value = true;
      await tester.pump();
      expect(location.calls, [true], reason: 'no refresh after the change');
    });

    testWidgets('live and restored responses share the display limit', (
      tester,
    ) async {
      expect(assistantRecommendationDisplayLimit, 5);
      final details = _Details(automatic: false);
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {2: available(ids('sm', 11))},
        ),
        details: details,
      );
      await tester.tap(find.text('View 5 earlier recommendations'));
      await tester.pump();
      expect(details.requests, ids('sm', 5));
      details._pending['sm-place-1']!
          .removeAt(0)
          .completeError(
            const RestaurantServiceException('busy', code: 'internal'),
          );
      for (final id in ids('sm', 5).skip(1)) {
        details.complete(id);
      }
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Show more'), findsNothing);
      // Retry still works within the five shown positions.
      await tester.tap(find.widgetWithText(TextButton, 'Try again'));
      await tester.pump();
      expect(details.requests, [...ids('sm', 5), 'sm-place-1']);
      details.complete('sm-place-1');
      await tester.pump();
      await tester.pump();
      expect(find.text('Current sm-place-1'), findsOneWidget);
      expect(find.text('Rank #5'), findsOneWidget);
      expect(find.text('Rank #6'), findsNothing);
    });

    testWidgets(
      'live recommendations keep Match and Select for Group; history without server provenance does not',
      (tester) async {
        final details = _Details();
        final groupService = _Group();
        final client = await _open(
          tester,
          withHistory(
            page(
              sessionA,
              revision: 4,
              from: 1,
              to: 4,
              recommendationTurns: {2, 4},
              currentTurn: 4,
            ),
            {
              2: available(['old-place-1']),
              4: available(['cur-place-1', 'cur-place-2']),
            },
          )..['recommendationRefreshRequired'] = true,
          details: details,
          group: groupService,
          onOpenGroup: () {},
        );
        // The current message's references replace the refresh notice.
        expect(
          find.textContaining('Earlier recommendation cards are unavailable'),
          findsNothing,
        );
        await tester.tap(find.text('View 2 earlier recommendations'));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('View 1 earlier recommendation'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Rank #1'), findsNWidgets(2));
        expect(
          find.byType(AssistantGroupAction),
          findsNothing,
          reason:
              'restored cards without a generation (older server), even the current one, offer no Select for Group',
        );

        await tester.enterText(find.byType(TextField), 'More please');
        await tester.tap(find.byTooltip('Send message'));
        await tester.pump();
        client.complete(liveTurn(5));
        await _settle(tester);
        expect(
          find.text('80% Match'),
          findsOneWidget,
          reason: 'new recommendations after resuming show Match',
        );
        expect(
          find.byType(AssistantGroupAction),
          findsOneWidget,
          reason: 'only the live card offers Select for Group',
        );
        expect(
          find.text('Rank #1'),
          findsNWidgets(2),
          reason: 'restored ranks are unchanged',
        );
        expect(groupService.contextCalls, 0);
        await tester.pumpWidget(const SizedBox());
        await groupService.accounts.close();
      },
    );

    testWidgets('feature off and legacy messages keep existing behaviour', (
      tester,
    ) async {
      final details = _Details();
      await _open(
        tester,
        withHistory(
          page(
            sessionA,
            revision: 3,
            from: 1,
            to: 3,
            recommendationTurns: {1, 2, 3},
            currentTurn: 3,
          ),
          {
            2: {'status': 'unavailable'},
            3: available(['bad id!']),
          },
        )..['recommendationRefreshRequired'] = true,
        details: details,
      );
      // Turn 1 has no field (feature off / older server): nothing new is shown.
      expect(find.textContaining('earlier recommendation'), findsNothing);
      expect(
        find.text('Restaurants from this earlier response are unavailable.'),
        findsNWidgets(2),
      );
      // A current message without history references keeps the existing
      // refresh guidance.
      expect(
        find.textContaining('Earlier recommendation cards are unavailable'),
        findsOneWidget,
      );
      expect(details.requests, isEmpty);
    });

    testWidgets('late details never appear in another conversation', (
      tester,
    ) async {
      final details = _Details(automatic: false);
      final client = await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: available(['a-only-place']),
          },
        ),
        details: details,
      );
      await tester.tap(find.text('View 1 earlier recommendation'));
      await tester.pump();
      expect(find.text('Loading current details…'), findsOneWidget);
      await tester.tap(find.byTooltip('Chat history'));
      await _settle(tester);
      client.complete({
        'status': 'session_page',
        'sessions': [
          {...sessionJson(sessionA, 2), 'title': 'Chat A'},
          {...sessionJson(sessionB, 2), 'title': 'Chat B'},
        ],
        'nextCursor': null,
      });
      await _settle(tester);
      await tester.tap(find.text('Chat B'));
      await tester.pump();
      client.complete(
        page(
          sessionB,
          revision: 2,
          from: 1,
          to: 2,
          prefix: 'b-',
          recommendationTurns: {2},
        ),
      );
      await _settle(tester);
      expect(find.text('b-user 1'), findsOneWidget);
      details.complete('a-only-place');
      await _settle(tester);
      expect(find.text('Current a-only-place'), findsNothing);
      expect(find.text('Rank #1'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an account change discards pending details', (tester) async {
      final details = _Details(automatic: false);
      final groupService = _Group();
      await _open(
        tester,
        withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: available(['private-place']),
          },
        ),
        details: details,
        group: groupService,
      );
      await tester.tap(find.text('View 1 earlier recommendation'));
      await tester.pump();
      groupService.accounts.add('another-user');
      await tester.pump();
      details.complete('private-place');
      await _settle(tester);
      expect(find.text('Current private-place'), findsNothing);
      expect(find.text('Rank #1'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await groupService.accounts.close();
    });
  });
}

class _RouteCapture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}
