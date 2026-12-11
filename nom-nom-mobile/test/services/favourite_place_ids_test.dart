import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';

void main() {
  test(
    'new favourites store only an id and legacy records remain readable',
    () {
      expect(favouriteIdEntry('p1'), {'id': 'p1'});
      expect(
        favouritePlaceIds([
          {'id': 'p1', 'name': 'old'},
          {'id': 'p2'},
          {},
        ]),
        ['p1', 'p2'],
      );
    },
  );

  group('favourites storage normalisation', () {
    final legacy = [
      {
        'id': 'p1',
        'name': 'Old Cafe',
        'address': '1 Old Road',
        'rating': 4.5,
        'photoUrl': 'https://example.com/photo',
      },
      {'id': 'p2', 'name': 'Old Bistro', 'latitude': 1.3, 'longitude': 103.8},
    ];

    void expectIdOnly(List<Map<String, dynamic>> entries) {
      for (final entry in entries) {
        expect(entry.keys, ['id']);
        expect(entry['id'], isA<String>());
      }
    }

    test('legacy maps with extra restaurant fields become ID-only', () {
      final result = normalizedFavourites(legacy);
      expect(result, [
        {'id': 'p1'},
        {'id': 'p2'},
      ]);
      expectIdOnly(result);
    });

    test('existing ID-only maps are kept unchanged', () {
      final stored = [
        {'id': 'a'},
        {'id': 'b'},
      ];
      expect(normalizedFavourites(stored), stored);
    });

    test('mixed legacy and ID-only entries keep their order', () {
      final result = normalizedFavourites([
        {'id': 'p1', 'name': 'Old'},
        {'id': 'p2'},
        {'id': 'p3', 'address': 'Old address'},
        {'id': 'p4'},
      ]);
      expect(result.map((item) => item['id']), ['p1', 'p2', 'p3', 'p4']);
      expectIdOnly(result);
    });

    test('duplicate IDs keep only the first occurrence', () {
      final raw = [
        {'id': 'p1', 'name': 'Old'},
        {'id': 'p2'},
        {'id': 'p1'},
        {'id': 'p2', 'name': 'Old again'},
        {'id': 'p3'},
      ];
      expect(favouritePlaceIds(raw), ['p1', 'p2', 'p3']);
      expect(normalizedFavourites(raw).map((item) => item['id']), [
        'p1',
        'p2',
        'p3',
      ]);
    });

    test('malformed entries are ignored on read and dropped on write', () {
      final raw = [
        'p0',
        null,
        42,
        {},
        {'id': ''},
        {'id': '   '},
        {'id': 7},
        {'id': null, 'name': 'No id'},
        {'name': 'Missing id'},
        ['p9'],
        {'id': 'p1', 'name': 'Valid legacy'},
        {'id': 'p2'},
      ];
      expect(favouritePlaceIds(raw), ['p1', 'p2']);
      expect(normalizedFavourites(raw), [
        {'id': 'p1'},
        {'id': 'p2'},
      ]);
    });

    test('a missing or non-list field reads as no favourites', () {
      for (final raw in [
        null,
        'p1',
        3,
        {'id': 'p1'},
      ]) {
        expect(favouritePlaceIds(raw), isEmpty);
        expect(favouritesWithAdded(raw, 'new'), [
          {'id': 'new'},
        ]);
        expect(favouritesWithRemoved(raw, 'p1'), isEmpty);
      }
    });

    test(
      'saving adds an ID-only entry at the front and normalises the rest',
      () {
        final result = favouritesWithAdded(legacy, 'p3');
        expect(result, [
          {'id': 'p3'},
          {'id': 'p1'},
          {'id': 'p2'},
        ]);
        expectIdOnly(result);
      },
    );

    test('saving an existing favourite moves it to the front without '
        'duplicating it', () {
      final result = favouritesWithAdded([
        {'id': 'p1'},
        {'id': 'p2', 'name': 'Old'},
        {'id': 'p3'},
        {'id': 'p2'},
      ], 'p2');
      expect(result.map((item) => item['id']), ['p2', 'p1', 'p3']);
      expectIdOnly(result);
    });

    test('saving uses only the Place ID, never restaurant details', () {
      final restaurant = Restaurant(
        id: 'p9',
        name: 'Fresh Name',
        address: 'Fresh address',
        latitude: 1,
        longitude: 1,
        userRatingCount: 10,
        types: const ['restaurant'],
      );
      expect(favouritesWithAdded(const [], restaurant.id), [
        {'id': 'p9'},
      ]);
    });

    test('removing deletes every copy and keeps the others in order', () {
      final result = favouritesWithRemoved([
        {'id': 'p1', 'name': 'Old'},
        {'id': 'p2'},
        {'id': 'p3', 'address': 'Old'},
        {'id': 'p2', 'name': 'Duplicate'},
        'bad',
      ], 'p2');
      expect(result, [
        {'id': 'p1'},
        {'id': 'p3'},
      ]);
    });

    test('removing an ID that is not saved still normalises the list', () {
      final result = favouritesWithRemoved(legacy, 'missing');
      expect(result, [
        {'id': 'p1'},
        {'id': 'p2'},
      ]);
    });

    test('IDs are preserved exactly as stored', () {
      const id = 'ChIJ-Case_Sensitive123';
      expect(
        normalizedFavourites([
          {'id': id, 'name': 'Old'},
        ]),
        [
          {'id': id},
        ],
      );
    });

    test('empty and whitespace-only IDs are not valid', () {
      for (final id in ['', ' ', '   ', '\t', '\n', ' \t\n ']) {
        expect(isValidFavouritePlaceId(id), isFalse, reason: '"$id"');
      }
      for (final id in ['p1', ' p1', 'p1 ', 'ChIJ-x_Y']) {
        expect(isValidFavouritePlaceId(id), isTrue, reason: '"$id"');
      }
    });

    test('saving an empty or whitespace-only ID is rejected', () {
      for (final id in ['', ' ', '   ', '\t', '\n']) {
        expect(
          () => favouritesWithAdded(legacy, id),
          throwsArgumentError,
          reason: '"$id"',
        );
        expect(() => favouritesWithAdded(const [], id), throwsArgumentError);
      }
    });

    test('normalisation never keeps blank IDs', () {
      final raw = [
        {'id': ''},
        {'id': 'p1', 'name': 'Old'},
        {'id': '  '},
        {'id': '\t\n'},
        {'id': 'p2'},
      ];
      expect(normalizedFavourites(raw), [
        {'id': 'p1'},
        {'id': 'p2'},
      ]);
      expect(favouritesWithAdded(raw, 'p3').map((item) => item['id']), [
        'p3',
        'p1',
        'p2',
      ]);
      expect(favouritesWithRemoved(raw, 'p1'), [
        {'id': 'p2'},
      ]);
      expect(favouritesWithRemoved(raw, ''), [
        {'id': 'p1'},
        {'id': 'p2'},
      ]);
    });

    test('valid IDs with surrounding spaces are kept exactly as supplied', () {
      expect(favouritesWithAdded(const [], ' p1 '), [
        {'id': ' p1 '},
      ]);
    });

    test('helpers do not mutate the stored list', () {
      final raw = [
        {'id': 'p1', 'name': 'Old'},
        {'id': 'p2'},
      ];
      final before = raw.map((item) => Map.of(item)).toList();
      favouritesWithAdded(raw, 'p3');
      favouritesWithRemoved(raw, 'p1');
      normalizedFavourites(raw);
      expect(raw, before);
    });
  });

  test('display dedupes and skips malformed legacy entries', () async {
    final loaded = <String>[];
    final result = await resolveFavouriteRestaurants(
      [
        {'id': 'p1', 'name': 'stale name'},
        {'id': 'p1'},
        {'name': 'no id'},
        {'id': 'p2'},
      ],
      (id) async {
        loaded.add(id);
        return Restaurant(
          id: id,
          name: 'fresh $id',
          address: '',
          latitude: 1,
          longitude: 1,
          userRatingCount: 0,
          types: const [],
        );
      },
    );
    expect(loaded, ['p1', 'p2']);
    expect(result.map((item) => item.restaurant?.name), [
      'fresh p1',
      'fresh p2',
    ]);
  });

  test('a mismatched details response is treated as unavailable', () async {
    final result = await resolveFavouriteRestaurants(
      [
        {'id': 'p1', 'name': 'Old'},
      ],
      (id) async => Restaurant(
        id: 'other',
        name: 'Wrong place',
        address: '',
        latitude: 1,
        longitude: 1,
        userRatingCount: 0,
        types: const [],
      ),
    );
    expect(result.single.id, 'p1');
    expect(result.single.restaurant, isNull);
  });

  test('display resolves fresh details in saved order', () async {
    final result = await resolveFavouriteRestaurants(
      [
        {'id': 'p1', 'name': 'old'},
        {'id': 'p2'},
      ],
      (id) async => Restaurant(
        id: id,
        name: 'fresh $id',
        address: '',
        latitude: 1,
        longitude: 1,
        userRatingCount: 0,
        types: const [],
      ),
    );
    expect(result.map((item) => item.restaurant?.name), [
      'fresh p1',
      'fresh p2',
    ]);
  });

  test('a failed details lookup does not invent a restaurant', () async {
    final result = await resolveFavouriteRestaurants(
      [
        {'id': 'p1'},
        {'id': 'p2'},
      ],
      (id) async {
        if (id == 'p1') throw Exception();
        return Restaurant(
          id: id,
          name: 'Available',
          address: '',
          latitude: 1,
          longitude: 1,
          userRatingCount: 0,
          types: const [],
        );
      },
    );
    expect(result.map((item) => item.id), ['p1', 'p2']);
    expect(result.first.restaurant, isNull);
    expect(result.last.restaurant?.name, 'Available');
  });
}
