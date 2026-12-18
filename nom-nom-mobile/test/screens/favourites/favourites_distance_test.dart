import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/favourites/favourites_screen.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';

final _ipoh = findMalaysianArea('Ipoh')!;

// At Ipoh's coordinates, and one degree of latitude (111.2 km) north of it.
final _here = Restaurant(
  id: 'place-here',
  name: 'Zest Kitchen',
  address: '1 Jalan A, Ipoh, Perak',
  latitude: _ipoh.latitude,
  longitude: _ipoh.longitude,
  rating: 4.5,
  userRatingCount: 10,
  types: const ['japanese_restaurant'],
);
final _north = Restaurant(
  id: 'place-north',
  name: 'Apple Cafe',
  address: '2 Jalan B, Ipoh, Perak',
  latitude: _ipoh.latitude + 1,
  longitude: _ipoh.longitude,
  userRatingCount: 1,
  types: const ['cafe'],
);

Future<void> _pump(
  WidgetTester tester,
  Map<String, dynamic> profile, {
  Future<LatLng> Function()? gps,
  List<Restaurant>? saved,
  Size size = const Size(500, 1200),
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: FavouritesScreen(
        embedded: true,
        loadProfile: () async => profile,
        loadFavourites: () async => [
          for (final r in saved ?? [_here, _north])
            FavouriteLookup(id: r.id, restaurant: r),
        ],
        currentPosition: gps ?? () async => throw StateError('denied'),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void _expectNoDistance() {
  expect(find.textContaining(' km'), findsNothing);
  expect(find.byIcon(Icons.location_on_outlined), findsNothing);
  expect(find.textContaining('Distances from'), findsNothing);
  expect(find.textContaining('unavailable'), findsNothing);
  // Every saved restaurant is still listed.
  expect(find.text('Zest Kitchen'), findsOneWidget);
  expect(find.text('Apple Cafe'), findsOneWidget);
}

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  testWidgets('a saved area measures from that area', (tester) async {
    await _pump(tester, {'useCurrentLocation': false, 'baseArea': 'Ipoh'});
    expect(find.text('Distances from Ipoh'), findsOneWidget);
    expect(find.text('0.0 km'), findsOneWidget);
    expect(find.text('111.3 km'), findsOneWidget);
  });

  testWidgets('cuisine filter still groups by any listed type', (tester) async {
    await _pump(
      tester,
      {'baseArea': 'Ipoh'},
      saved: [
        Restaurant(
          id: 'both',
          name: 'Both Tags',
          address: '',
          latitude: _ipoh.latitude,
          longitude: _ipoh.longitude,
          userRatingCount: 1,
          primaryType: 'japanese_restaurant',
          types: const ['japanese_restaurant', 'malaysian_restaurant'],
        ),
        _north,
      ],
    );
    expect(find.textContaining('Japanese'), findsNothing);
    await tester.tap(find.textContaining('Local Food').first);
    await tester.pump();
    expect(find.text('Both Tags'), findsOneWidget);
    expect(find.text('Apple Cafe'), findsNothing);
  });

  testWidgets('legacy Sunway is named Bandar Sunway', (tester) async {
    await _pump(tester, {'baseArea': 'Sunway'});
    expect(find.text('Distances from Bandar Sunway'), findsOneWidget);
  });

  testWidgets('current location measures from GPS', (tester) async {
    await _pump(tester, {
      'useCurrentLocation': true,
      'selectedArea': 'Kuching',
    }, gps: () async => LatLng(_north.latitude, _north.longitude));
    expect(find.text('Distances from your current location'), findsOneWidget);
    expect(find.text('0.0 km'), findsOneWidget);
    expect(find.text('111.3 km'), findsOneWidget);
  });

  testWidgets('GPS failure hides distance, ignoring an old selected area', (
    tester,
  ) async {
    await _pump(tester, {'useCurrentLocation': true, 'selectedArea': 'Ipoh'});
    _expectNoDistance();
  });

  testWidgets('no area or an unrecognised one hides distance', (tester) async {
    await _pump(tester, {'useCurrentLocation': false});
    _expectNoDistance();
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, {'baseArea': 'Atlantis'});
    _expectNoDistance();
  });

  testWidgets('saved restaurants show while GPS is still pending', (
    tester,
  ) async {
    final gps = Completer<LatLng>();
    await _pump(tester, {'useCurrentLocation': true}, gps: () => gps.future);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    _expectNoDistance();
    gps.complete(_ipoh.location);
    await tester.pump();
    await tester.pump();
    expect(find.text('0.0 km'), findsOneWidget);
  });

  testWidgets('no saved restaurants: GPS is not requested', (tester) async {
    var asked = 0;
    await _pump(
      tester,
      {'useCurrentLocation': true},
      saved: [],
      gps: () async {
        asked++;
        return _ipoh.location;
      },
    );
    expect(find.text('No favourites yet'), findsOneWidget);
    expect(asked, 0);
    expect(find.textContaining('Distances from'), findsNothing);
  });

  testWidgets('no match score; saved order, details and filters remain', (
    tester,
  ) async {
    await _pump(tester, {
      'baseArea': 'Ipoh',
      'cuisinePreferences': ['cafe_dessert'],
    });
    expect(find.textContaining('Match'), findsNothing);
    expect(find.text('4.5'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Ipoh'), findsNWidgets(2)); // address areas
    expect(find.byIcon(Icons.favorite_rounded), findsWidgets);
    expect(find.byType(GoogleMapsAttribution), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Zest Kitchen')).dy,
      lessThan(tester.getTopLeft(find.text('Apple Cafe')).dy),
    );
    await tester.tap(find.textContaining('Japanese').first);
    await tester.pump();
    expect(find.text('Zest Kitchen'), findsOneWidget);
    expect(find.text('Apple Cafe'), findsNothing);
  });

  for (final (area, distance) in [('Ipoh', 0.0), (null, null)]) {
    testWidgets('details receive ${distance ?? 'no distance'}', (tester) async {
      await _pump(tester, {'baseArea': area});
      await tester.tap(find.text('Zest Kitchen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final details = tester.widget<RestaurantDetailsScreen>(
        find.byType(RestaurantDetailsScreen),
      );
      expect(details.restaurant.id, 'place-here');
      expect(details.distanceKm, distance);
    });
  }

  for (final scale in [1.0, 1.6]) {
    testWidgets('320 px at $scale text fits without a distance', (
      tester,
    ) async {
      await _pump(
        tester,
        {'useCurrentLocation': true},
        size: const Size(320, 1400),
        textScale: scale,
      );
      _expectNoDistance();
      expect(tester.takeException(), isNull);
    });
  }
}
