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
