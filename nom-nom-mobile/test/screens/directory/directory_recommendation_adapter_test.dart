import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/widgets/recommendation_tip.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';
import 'package:nom_nom_mobile/utils/recommendation_explanation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/directory/directory_launch_context.dart';
import 'package:nom_nom_mobile/screens/directory/directory_recommendation_adapter.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/home/home_preference_policy.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:nom_nom_mobile/screens/directory/directory_shared_controller.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

RecommendationResultItem item({
  required String id,
  required String budgetGroup,
  double? closeness,
  int? rank,
  int displayPosition = 1,
  double? rating = 4.5,
  int? reviewCount = 50,
  String? photoName,
  List<RecommendationPhotoAttribution> photoAttributions = const [],
  String halalStatus = 'halal_unknown',
}) {
  return RecommendationResultItem(
    restaurant: RecommendationRestaurantDisplay(
      placeId: id,
      name: 'Restaurant $id',
      formattedAddress: 'Bandar Sunway',
      latitude: 3.07,
      longitude: 101.6,
      rating: rating,
      userRatingCount: reviewCount,
      photoName: photoName,
      photoAttributions: photoAttributions,
      types: const ['japanese_restaurant', 'restaurant'],
      primaryType: 'japanese_restaurant',
    ),
    cuisineEvidence: const [
      RecommendationCuisineEvidence(
        cuisineId: 'japanese',
        score: 10,
        kind: 'structured_type',
        matchedValue: 'japanese_restaurant',
      ),
    ],
    priceAssessments: const [],
    distanceKm: 1.2,
    halalStatus: halalStatus,
    budgetGroup: budgetGroup,
    topsisRank: rank,
    displayPosition: displayPosition,
    relativeCloseness: closeness,
    explanations: const [
      RecommendationExplanation(
        code: 'cuisine_structured_match',
        text: 'Matches Japanese cuisine from Google Places.',
        evidenceSource: 'google_places_type',
      ),
    ],
    caveats: rating == null
        ? const ['rating_unavailable', 'review_count_unavailable']
        : const [],
  );
}

RecommendationResponse response({
  List<RecommendationResultItem> main = const [],
  List<RecommendationResultItem> alternatives = const [],
  RecommendationResponseStatus status = RecommendationResponseStatus.ranked,
}) {
  return RecommendationResponse(
    status: status,
    origin: const RecommendationOrigin(
      source: RecommendationOriginSource.gps,
      latitude: 3.07,
      longitude: 101.6,
    ),
    mainResults: main,
    alternatives: alternatives,
    counts: RecommendationResultCounts(
      received: main.length + alternatives.length,
      eligible: main.length + alternatives.length,
      main: main.length,
      alternatives: alternatives.length,
      excluded: 0,
    ),
    exclusionReasons: const {},
    retrievalWarnings: const [],
  );
}

const legacyRestaurant = Restaurant(
  id: 'legacy',
  name: 'Legacy Restaurant',
  address: 'Bandar Sunway',
  latitude: 3.07,
  longitude: 101.6,
  rating: 4,
  userRatingCount: 10,
  types: ['restaurant'],
);

class _FakeUser extends Fake
    with MockPlatformInterfaceMixin
    implements UserPlatform {
  @override
  String get uid => 'user';
}

class _FakeAuth extends FirebaseAuthPlatform {
  @override
  FirebaseAuthPlatform delegateFor({
    required FirebaseApp app,
    Persistence? persistence,
  }) => this;
  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;
  @override
  UserPlatform? get currentUser => _FakeUser();
}

class _DirectoryRouteCapture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

void main() {
  testWidgets('ordinary browsing card omits personalised tip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DirectoryRestaurantCard(
              restaurant: legacyRestaurant,
              distanceKm: 1,
              matchScore: 40,
              recommendation: null,
              isFavourite: false,
              isUpdatingFavourite: false,
              onFavourite: () {},
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.byType(RecommendationTip), findsNothing);
  });

  testWidgets('directory routes same recommendation context to Details', (
    tester,
  ) async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    await tester.binding.setSurfaceSize(const Size(500, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final recommendation = item(
      id: 'directory-place',
      photoAttributions: const [
        RecommendationPhotoAttribution(
          displayName: 'Photo Author',
          uri: 'https://example.com/author',
        ),
      ],
      budgetGroup: 'main',
      closeness: .8,
      rank: 1,
    );
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.selectedArea,
        latitude: 3.07,
        longitude: 101.6,
        label: 'Sunway',
      ),
      selectedCuisineId: 'japanese',
      halalFilterId: 'halal',
      budgetMyr: null,
      maximumDistanceKm: 5,
      minimumRating: null,
      halalRequired: false,
      searchQuery: '',
    );
    // As in the app: Home's results reach Directory through the shared
    // controller, for the signed-in account.
    FirebaseAuthPlatform.instance = _FakeAuth();
    final source = response(main: [recommendation]);
    final shared = DirectorySharedController('user');
    addTearDown(shared.dispose);
    shared.complete(
      uid: 'user',
      token: shared.begin('user', const HomeExplicitFilters())!,
      origin: request.origin,
      sourceRequest: request,
      sourceResponse: source,
      results: DirectoryRecommendationAdapter.orderedItems(
        source,
      ).map(DirectoryRecommendationAdapter.restaurant).toList(),
    );
    final observer = _DirectoryRouteCapture();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: DirectoryScreen(embedded: true, sharedController: shared),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(GooglePhotoAttributionLabel), findsOneWidget);
    expect(find.byType(GoogleMapsAttribution), findsOneWidget);
    final tip = tester.widget<RecommendationTip>(
      find.byType(RecommendationTip),
    );
    final card = tester.widget<DirectoryRestaurantCard>(
      find.byType(DirectoryRestaurantCard),
    );
    await tester.tap(
      find.byKey(const ValueKey('directory-details-directory-place')),
    );
    final route = observer.last as ModalBottomSheetRoute<dynamic>;
    final root =
        route.builder(tester.element(find.byType(DirectoryScreen)))
            as FractionallySizedBox;
    final details =
        ((root.child as ClipRRect).child as MediaQuery).child
            as RestaurantDetailsScreen;
    expect(details.restaurant.id, 'directory-place');
    expect(
      identical(details.recommendationContext, card.explanationContext),
      isTrue,
    );
    expect(
      details.restaurant.photoAttributions.single.displayName,
      'Photo Author',
    );
    expect(
      details.recommendationContext!.requestSnapshot,
      contains('japanese'),
    );
    expect(
      formatRecommendationReasons(details.recommendationContext!).short,
      tip.text,
    );
    // The detailed reason repeats the tip's facts, with the fuller rating.
    const shortRating = 'Google rating: 4.5.';
    expect(tip.text, endsWith(shortRating));
    expect(
      formatRecommendationReasons(details.recommendationContext!).detailed,
      startsWith(
        tip.text.replaceFirst(
          shortRating,
          'It has a Google rating of 4.5 from 50 reviews.',
        ),
      ),
    );
  });

  test(
    'All Bites clears the explicit Halal chip, not the profile requirement',
    () {
      final selected = DirectoryRecommendationAdapter.quickFilterHalal(
        allBitesSelected: false,
        existingExplicitHalal: false,
        halalChipSelected: true,
      );
      expect(selected, isTrue);
      final cleared = DirectoryRecommendationAdapter.quickFilterHalal(
        allBitesSelected: true,
        existingExplicitHalal: selected,
        halalChipSelected: false,
      );
      expect(cleared, isFalse);
      expect(
        HomeExplicitFilters(halalRequired: cleared).effectiveLegacyHalal(true),
        isTrue,
      );
    },
  );
  testWidgets('single candidate is recommended; missing legacy score is not', (
    tester,
  ) async {
    final recommendation = item(id: 'single', budgetGroup: 'main', rank: 1);
    final restaurant = DirectoryRecommendationAdapter.restaurant(
      recommendation,
    );
    Widget card(bool confirmed) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DirectoryRestaurantCard(
            restaurant: restaurant,
            distanceKm: 1,
            matchScore: 0,
            recommendation: recommendation,
            singleCandidate: confirmed,
            isFavourite: false,
            isUpdatingFavourite: false,
            onFavourite: () {},
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(card(true));
    expect(find.text('Recommended'), findsOneWidget);
    await tester.pumpWidget(card(false));
    expect(find.text('Not ranked'), findsOneWidget);
  });

  test('maps active Directory filters to hard and flexible request fields', () {
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.selectedArea,
        latitude: 3.07,
        longitude: 101.6,
        label: 'Bandar Sunway',
      ),
      selectedCuisineId: 'japanese',
      halalFilterId: 'halal',
      budgetMyr: 25,
      maximumDistanceKm: 2,
      minimumRating: 4,
      halalRequired: true,
      searchQuery: '  ramen  ',
    );
    final json = request.toJson();
    final directory = json['directory'] as Map<String, dynamic>;

    expect(directory['cuisineIds'], ['japanese']);
    expect(directory['budget'], {
      'kind': 'up_to',
      'amountMyr': 25.0,
      'mode': 'flexible',
    });
    expect(directory['distance'], {'kind': 'within', 'maxKm': 2.0});
    expect(directory['minimumRating'], 4.0);
    expect(directory['halalRequired'], isTrue);
    expect(json['searchQuery'], 'ramen');
    expect(json.containsKey('profile'), isFalse);
  });

  test('Any filters remain inactive and Halal chip becomes mandatory', () {
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.gps,
        latitude: 3,
        longitude: 101,
      ),
      selectedCuisineId: 'halal',
      halalFilterId: 'halal',
      budgetMyr: null,
      maximumDistanceKm: null,
      minimumRating: null,
      halalRequired: false,
      searchQuery: '',
    );
    final json = request.toJson();
    final directory = json['directory'] as Map<String, dynamic>;

    expect(directory.containsKey('cuisineIds'), isFalse);
    expect(directory['budget'], {'kind': 'any'});
    expect(directory['distance'], {'kind': 'any'});
    expect(directory['halalRequired'], isTrue);
    expect(json.containsKey('searchQuery'), isFalse);
  });

  test('Home neutral filters keep only the explicit 1 km constraint', () {
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.mapPosition,
        latitude: 3.08,
        longitude: 101.61,
      ),
      selectedCuisineId: 'all',
      halalFilterId: 'halal',
      budgetMyr: null,
      maximumDistanceKm: 1,
      minimumRating: null,
      halalRequired: false,
      searchQuery: '',
    );
    final directory = request.toJson()['directory'] as Map<String, dynamic>;

    expect(directory.containsKey('cuisineIds'), isFalse);
    expect(directory['budget'], {'kind': 'any'});
    expect(directory['distance'], {'kind': 'within', 'maxKm': 1.0});
    expect(directory.containsKey('minimumRating'), isFalse);
    expect(directory['halalRequired'], isFalse);
  });

  test('Map launch context preserves hard filters and result snapshot', () {
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.mapPosition,
        latitude: 3.08,
        longitude: 101.61,
        label: 'Selected map position',
      ),
      selectedCuisineId: 'local_food',
      halalFilterId: 'halal',
      budgetMyr: 25,
      maximumDistanceKm: 2,
      minimumRating: null,
      halalRequired: false,
      searchQuery: 'nasi',
    );
    final snapshot = response(
      main: [item(id: 'main', budgetGroup: 'main')],
      alternatives: [item(id: 'alternative', budgetGroup: 'alternative')],
    );

    final context = DirectoryLaunchContext.fromRequest(
      request: request,
      response: snapshot,
    );
    final result = directoryLoadResultFromResponse(context.response);

    expect(context.origin.source, RecommendationOriginSource.mapPosition);
    expect(context.selectedCuisineId, 'local_food');
    expect(context.budgetMyr, 25);
    expect(context.maximumDistanceKm, 2);
    expect(context.minimumRating, isNull);
    expect(context.halalRequired, isFalse);
    expect(context.searchQuery, 'nasi');
    expect(result.restaurants.map((value) => value.id), [
      'main',
      'alternative',
    ]);
    expect(result.recommendations['main']?.budgetGroup, 'main');
    expect(result.recommendations['alternative']?.budgetGroup, 'alternative');
  });

  testWidgets('all active cuisine chips are visibly selected', (tester) async {
    tester.view.physicalSize = const Size(1600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryQuickFilters(
            selectedId: 'indian',
            selectedCuisineIds: const ['indian', 'japanese'],
            onSelected: (_) {},
          ),
        ),
      ),
    );
    ChoiceChip chip(String text) => tester.widget<ChoiceChip>(
      find.ancestor(
        of: find.textContaining(text),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(chip('Indian').selected, isTrue);
    expect(chip('Japanese').selected, isTrue);
    expect(chip('All Bites').selected, isFalse);
  });

  test('handoff keeps every cuisine, strict budget and the exact request', () {
    final request = DirectoryRecommendationAdapter.request(
      origin: const RecommendationOrigin(
        source: RecommendationOriginSource.mapPosition,
        latitude: 3.08,
        longitude: 101.61,
      ),
      selectedCuisineId: 'indian',
      selectedCuisineIds: const ['indian', 'japanese'],
      halalFilterId: 'halal',
      budgetMyr: 30,
      budgetMode: RecommendationBudgetMode.strict,
      maximumDistanceKm: 3,
      minimumRating: 4,
      halalRequired: true,
      searchQuery: '',
    );
    final context = DirectoryLaunchContext.fromRequest(
      request: request,
      response: response(main: [], alternatives: []),
    );
    expect(context.request, same(request));
    expect(context.selectedCuisineIds, ['indian', 'japanese']);
    expect(context.budgetMode, RecommendationBudgetMode.strict);
    final fields = request.toJson()['directory'] as Map<String, dynamic>;
    expect(fields['cuisineIds'], ['indian', 'japanese']);
    expect((fields['budget'] as Map)['mode'], 'strict');
    expect(fields['halalRequired'], isTrue);
  });

  test('feature flag OFF executes only the existing loader', () async {
    var legacyCalls = 0;
    var recommendationCalls = 0;

    final result = await loadDirectoryRestaurants(
      recommendationEnabled: false,
      loadLegacy: () async {
        legacyCalls++;
        return const [legacyRestaurant];
      },
      loadRecommendations: () async {
        recommendationCalls++;
        return response();
      },
    );

    expect(legacyCalls, 1);
    expect(recommendationCalls, 0);
    expect(result.restaurants.single.id, 'legacy');
    expect(result.recommendations, isEmpty);
  });

  test(
    'feature flag ON executes only recommendations and groups results',
    () async {
      var legacyCalls = 0;
      var recommendationCalls = 0;
      final main = item(id: 'main', budgetGroup: 'main', closeness: 0.6);
      final alternative = item(
        id: 'alternative',
        budgetGroup: 'alternative',
        closeness: 0.9,
        displayPosition: 2,
      );

      final result = await loadDirectoryRestaurants(
        recommendationEnabled: true,
        loadLegacy: () async {
          legacyCalls++;
          return const [legacyRestaurant];
        },
        loadRecommendations: () async {
          recommendationCalls++;
          return response(main: [main], alternatives: [alternative]);
        },
      );

      expect(legacyCalls, 0);
      expect(recommendationCalls, 1);
      expect(result.restaurants.map((value) => value.id), [
        'main',
        'alternative',
      ]);
      expect(result.recommendations['alternative']?.budgetGroup, 'alternative');
    },
  );

  test('converts closeness directly to rounded display percentage', () {
    expect(DirectoryRecommendationAdapter.matchPercentage(0.974), 97);
    expect(DirectoryRecommendationAdapter.matchPercentage(0.975), 98);
    expect(DirectoryRecommendationAdapter.matchPercentage(null), isNull);
  });

  test(
    'maps the Google photo reference into the existing Restaurant model',
    () {
      final recommendation = item(
        id: 'photo',
        budgetGroup: 'main',
        photoName: 'places/photo/photos/reference-1',
        photoAttributions: const [
          RecommendationPhotoAttribution(
            displayName: 'Directory Photographer',
            uri: 'https://example.com/directory-photographer',
          ),
        ],
      );

      final restaurant = DirectoryRecommendationAdapter.restaurant(
        recommendation,
      );

      expect(restaurant.photoName, 'places/photo/photos/reference-1');
      expect(
        restaurant.photoAttributions.single.displayName,
        'Directory Photographer',
      );
    },
  );

  test('valid ties share percentage while retaining backend order', () {
    final first = item(
      id: 'place-a',
      budgetGroup: 'main',
      closeness: 0.72,
      rank: 1,
    );
    final second = item(
      id: 'place-b',
      budgetGroup: 'main',
      closeness: 0.72,
      rank: 1,
      displayPosition: 2,
    );
    final items = DirectoryRecommendationAdapter.orderedItems(
      response(main: [first, second]),
    );

    expect(items.map((value) => value.restaurant.placeId), [
      'place-a',
      'place-b',
    ]);
    expect(items.map((value) => value.topsisRank), [1, 1]);
    expect(
      items.map(
        (value) => DirectoryRecommendationAdapter.matchPercentage(
          value.relativeCloseness,
        ),
      ),
      [72, 72],
    );
  });

  test('unranked, no-result and missing evidence remain explicit', () async {
    final unranked = item(
      id: 'unknown',
      budgetGroup: 'main',
      closeness: null,
      rating: null,
      reviewCount: null,
    );
    expect(
      DirectoryRecommendationAdapter.matchPercentage(
        unranked.relativeCloseness,
      ),
      isNull,
    );
    expect(unranked.restaurant.rating, isNull);
    expect(unranked.restaurant.userRatingCount, isNull);

    final empty = await loadDirectoryRestaurants(
      recommendationEnabled: true,
      loadLegacy: () async => const [legacyRestaurant],
      loadRecommendations: () async =>
          response(status: RecommendationResponseStatus.noEligibleCandidates),
    );
    expect(empty.restaurants, isEmpty);
    expect(
      empty.response?.status,
      RecommendationResponseStatus.noEligibleCandidates,
    );
  });

  testWidgets('card keeps favourite and details interactions', (tester) async {
    var favouriteTaps = 0;
    var detailsTaps = 0;
    final recommendation = item(
      id: 'card',
      budgetGroup: 'main',
      closeness: 0.91,
      rank: 1,
    );
    final restaurant = DirectoryRecommendationAdapter.restaurant(
      recommendation,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DirectoryRestaurantCard(
              restaurant: restaurant,
              distanceKm: 1.2,
              matchScore: 10,
              recommendation: recommendation,
              isFavourite: false,
              isUpdatingFavourite: false,
              onFavourite: () => favouriteTaps++,
              onTap: () => detailsTaps++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('91% Match'), findsOneWidget);
    // The badge is text only; Nom Nom Tip explains the recommendation.
    expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
    expect(
      find.text(
        'Nom Nom Tip: ${formatRecommendationReasons(RecommendationExplanationContext(recommendation)).short}',
        findRichText: true,
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('directory-favourite-card')));
    await tester.pump();
    expect(favouriteTaps, 1);
    expect(detailsTaps, 0);

    await tester.tap(find.byKey(const ValueKey('directory-details-card')));
    await tester.pump();
    expect(detailsTaps, 1);
  });

  testWidgets('directory card displays the official directory source', (
    tester,
  ) async {
    final recommendation = item(
      id: 'official',
      budgetGroup: 'main',
      halalStatus: 'officially_verified',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DirectoryRestaurantCard(
              restaurant: DirectoryRecommendationAdapter.restaurant(
                recommendation,
              ),
              distanceKm: 1,
              matchScore: 0,
              recommendation: recommendation,
              isFavourite: false,
              isUpdatingFavourite: false,
              onFavourite: () {},
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    expect(
      find.text("Listed in Malaysia's Official Halal Directory"),
      findsOneWidget,
    );
    expect(find.text('Halal Restaurant'), findsNothing);
  });
}
