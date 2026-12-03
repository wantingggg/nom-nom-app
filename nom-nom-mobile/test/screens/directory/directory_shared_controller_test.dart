import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/directory/directory_shared_controller.dart';
import 'package:nom_nom_mobile/screens/home/home_preference_policy.dart';

const origin = RecommendationOrigin(
  source: RecommendationOriginSource.mapPosition,
  latitude: 3,
  longitude: 101,
);

const restaurant = Restaurant(
  id: 'fictional-place',
  name: 'Fictional',
  address: '',
  latitude: 3,
  longitude: 101,
  userRatingCount: 0,
  types: [],
);

void main() {
  test(
    'confirmed result location changes only after the new search succeeds',
    () {
      final controller = DirectorySharedController('a');
      const nextOrigin = RecommendationOrigin(
        source: RecommendationOriginSource.mapPosition,
        latitude: 3.2,
        longitude: 101.7,
        label: 'Selected map position',
      );
      final first = controller.begin('a', const HomeExplicitFilters())!;
      controller.complete(
        uid: 'a',
        token: first,
        origin: origin,
        sourceRequest: null,
        sourceResponse: null,
        results: [restaurant],
      );
      final next = controller.begin('a', const HomeExplicitFilters())!;
      expect(controller.confirmedOrigin, same(origin));
      controller.fail('a', next, 'network failure');
      expect(controller.confirmedOrigin, same(origin));
      final retry = controller.begin('a', const HomeExplicitFilters())!;
      controller.complete(
        uid: 'a',
        token: retry,
        origin: nextOrigin,
        sourceRequest: null,
        sourceResponse: null,
        results: [restaurant],
      );
      expect(controller.confirmedOrigin, same(nextOrigin));
      controller.dispose();
    },
  );
  test(
    'attaching a second view reuses state without requesting again',
    () async {
      final controller = DirectorySharedController('a');
      var requests = 0;
      controller.search = (filters, query) async {
        requests++;
      };
      controller.addListener(() {});
      controller.addListener(() {});
      expect(requests, 0);
      await controller.apply(const HomeExplicitFilters(), '', 'a');
      expect(requests, 1);
      await controller.apply(const HomeExplicitFilters(), '', null);
      expect(requests, 1);
      controller.dispose();
    },
  );
  test('publishes exact request and result to multiple listeners', () {
    final controller = DirectorySharedController('a');
    var mapUpdates = 0;
    var listUpdates = 0;
    controller.addListener(() => mapUpdates++);
    controller.addListener(() => listUpdates++);
    const filters = HomeExplicitFilters(
      cuisineIds: ['indian', 'japanese'],
      budgetMyr: 30,
      halalRequired: true,
    );
    final request = filters.request(origin: origin, searchQuery: '');
    final token = controller.begin('a', filters)!;
    expect(controller.loading, isTrue);
    expect(
      controller.complete(
        uid: 'a',
        token: token,
        origin: origin,
        sourceRequest: request,
        sourceResponse: null,
        results: [restaurant],
      ),
      isTrue,
    );
    expect(controller.request, same(request));
    expect(controller.restaurants.single.id, 'fictional-place');
    expect(controller.filters.cuisineIds, ['indian', 'japanese']);
    expect(controller.filters.halalRequired, isTrue);
    expect(mapUpdates, listUpdates);
    controller.dispose();
  });

  test('old requests cannot update a new session, including same account', () {
    final controller = DirectorySharedController('a');
    final old = controller.begin('a', const HomeExplicitFilters())!;
    controller.updateSession(null);
    controller.updateSession('a');
    expect(
      controller.complete(
        uid: 'a',
        token: old,
        origin: origin,
        sourceRequest: null,
        sourceResponse: null,
        results: [restaurant],
      ),
      isFalse,
    );
    final current = controller.begin('a', const HomeExplicitFilters())!;
    controller.updateSession('b');
    controller.fail('a', current, 'old error');
    expect(controller.error, isNull);
    expect(controller.restaurants, isEmpty);
    expect(controller.begin('a', const HomeExplicitFilters()), isNull);
    controller.dispose();
  });

  test('newer searches win and failures preserve last committed area', () {
    final controller = DirectorySharedController('a');
    final first = controller.begin('a', const HomeExplicitFilters())!;
    controller.complete(
      uid: 'a',
      token: first,
      origin: origin,
      sourceRequest: null,
      sourceResponse: null,
      results: [restaurant],
    );
    final second = controller.begin('a', const HomeExplicitFilters())!;
    final third = controller.begin('a', const HomeExplicitFilters())!;
    expect(
      controller.complete(
        uid: 'a',
        token: second,
        origin: origin,
        sourceRequest: null,
        sourceResponse: null,
        results: [],
      ),
      isFalse,
    );
    controller.fail('a', third, 'failed');
    expect(controller.confirmedOrigin, same(origin));
    expect(controller.restaurants, [restaurant]);
    expect(controller.error, 'failed');
    controller.dispose();
  });
}
