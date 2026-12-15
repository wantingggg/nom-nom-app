import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/home/home_screen.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/services/location_service.dart';
import 'package:nom_nom_mobile/services/restaurant_service.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakeUser extends Fake
    with MockPlatformInterfaceMixin
    implements UserPlatform {
  _FakeUser(this.uid);
  @override
  final String uid;
}

class _FakeAuth extends FirebaseAuthPlatform {
  _FakeAuth() : super();
  UserPlatform? user = _FakeUser('first');
  final changes = StreamController<UserPlatform?>.broadcast();

  void signIn(String? uid) {
    user = uid == null ? null : _FakeUser(uid);
    changes.add(user);
  }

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
  UserPlatform? get currentUser => user;
  @override
  set currentUser(UserPlatform? value) => user = value;
  @override
  Stream<UserPlatform?> authStateChanges() => changes.stream;
  @override
  Stream<UserPlatform?> idTokenChanges() => changes.stream;
  @override
  Stream<UserPlatform?> userChanges() => changes.stream;
}

class _FakeMaps extends GoogleMapsFlutterPlatform {
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    void Function(int id) onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
    Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers = const {},
  }) => const SizedBox.expand();
}

class _FakeLocation extends Fake implements LocationService {
  Future<Position> Function() position = () async => throw StateError('denied');
  Future<String?> Function() locality = () async => 'George Town';

  @override
  Future<bool> hasCurrentLocationAccess() async => false;
  @override
  Future<Position> requestCurrentPosition() => position();
  @override
  Future<String?> getLocality(double latitude, double longitude) => locality();
}

class _FakeProfile extends Fake implements UserProfileService {
  Map<String, dynamic> profile = {};
  final saved = <String>[];

  @override
  Future<Map<String, dynamic>> getCurrentUserProfile() async => profile;
  @override
  Future<List<String>> getFavouriteIds() async => const [];
  @override
  Future<void> saveSelectedArea(String area) async => saved.add(area);
  @override
  Future<void> saveLocationPreferences({
    required bool useCurrentLocation,
    String? baseArea,
    GeoPoint? currentLocation,
  }) async => saved.add('gps');
}

class _FakeRestaurants extends Fake implements RestaurantService {
  final searches = <({double lat, double lng, String query})>[];
  Object? error;

  @override
  Future<List<Restaurant>> findNearby({
    required double latitude,
    required double longitude,
    required double radiusMeters,
    int maxResults = 20,
    String query = '',
    List<String> cuisineIds = const [],
    double? minimumRating,
    double? maxBudget,
    bool strictHalal = false,
  }) async {
    searches.add((lat: latitude, lng: longitude, query: query));
    if (error != null) throw error!;
    return const [];
  }
}

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  timestamp: DateTime(2026),
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

final _auth = _FakeAuth();
late _FakeLocation _location;
late _FakeProfile _profile;
late _FakeRestaurants _restaurants;

const _fallbackText = 'Bandar Sunway (default search area)';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(800, 1200),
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
      home: HomeScreen(
        locationService: _location,
        profileService: _profile,
        restaurantService: _restaurants,
      ),
    ),
  );
  await _settle(tester);
}

void _expectSearches(List<MalaysianArea> areas) => expect(
  _restaurants.searches.map((s) => (s.lat, s.lng)).toList(),
  [for (final a in areas) (a.latitude, a.longitude)],
);

void main() {
  final sunway = findMalaysianArea('Bandar Sunway')!;
  final ipoh = findMalaysianArea('Ipoh')!;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _auth;
    GoogleMapsFlutterPlatform.instance = _FakeMaps();
  });
  setUp(() {
    _auth.user = _FakeUser('first');
    _location = _FakeLocation();
    _profile = _FakeProfile();
    _restaurants = _FakeRestaurants();
  });

  testWidgets('a saved area makes one search and shows no fallback', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    await _pump(tester);
    _expectSearches([ipoh]);
    expect(find.text('Ipoh'), findsOneWidget);
    expect(find.text(_fallbackText), findsNothing);
  });

  testWidgets('GPS without a place name searches once from GPS', (
    tester,
  ) async {
    _profile.profile = {'useCurrentLocation': true};
    _location
      ..position = (() async => _position(5.4, 100.3))
      ..locality = () async => throw StateError('web');
    await _pump(tester);
    expect(_restaurants.searches, hasLength(1));
    expect(_restaurants.searches.single.lat, 5.4);
    expect(find.text('Current location'), findsOneWidget);
    expect(find.text(_fallbackText), findsNothing);
    expect(_profile.saved, isEmpty);
  });

  testWidgets('the fallback searches once, is labelled and is never saved', (
    tester,
  ) async {
    _profile.profile = {'useCurrentLocation': true};
    await _pump(tester);
    _expectSearches([sunway]);
    expect(find.text(_fallbackText), findsOneWidget);
    expect(
      find.textContaining('Location unavailable · Choose area'),
      findsOneWidget,
    );
    expect(find.text('No restaurants found'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(_profile.saved, isEmpty);

    // The map header shows the same thing.
    await tester.tap(find.byTooltip('Show map view'));
    await _settle(tester);
    expect(find.text(_fallbackText), findsOneWidget);
    _expectSearches([sunway]);
  });

  testWidgets('choosing an area from the fallback saves and uses it', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('location-fallback')));
    await _settle(tester);
    expect(find.byType(LocationPickerScreen), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Ipoh');
    await _settle(tester);
    await tester.tap(find.text('Ipoh').last);
    await _settle(tester);
    _expectSearches([sunway, ipoh]);
    expect(_profile.saved, ['Ipoh']);
    expect(find.text('Ipoh'), findsOneWidget);
    expect(find.text(_fallbackText), findsNothing);
  });

  testWidgets('a failed search after the fallback shows an error, not a '
      'spinner', (tester) async {
    _restaurants.error = const RestaurantServiceException('Search failed.');
    await _pump(tester);
    expect(find.text('Could not load restaurants'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(_fallbackText), findsOneWidget);
    _expectSearches([sunway]);
  });

  testWidgets('an unanswered GPS request ends in the fallback', (tester) async {
    _profile.profile = {'useCurrentLocation': true};
    _location.position = () => Completer<Position>().future;
    await _pump(tester);
    expect(find.text('Finding your location…'), findsOneWidget);
    expect(_restaurants.searches, isEmpty);
    await tester.pump(const Duration(seconds: 20));
    await _settle(tester);
    expect(find.text(_fallbackText), findsOneWidget);
    _expectSearches([sunway]);
  });

  testWidgets('text searched while locating joins the one initial search', (
    tester,
  ) async {
    final gps = Completer<Position>();
    _profile.profile = {'useCurrentLocation': true};
    _location.position = () => gps.future;
    await _pump(tester);
    await tester.enterText(find.byType(TextField).first, 'ramen');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(_restaurants.searches, isEmpty);
    gps.complete(_position(5.4, 100.3));
    await _settle(tester);
    expect(_restaurants.searches.single.query, 'ramen');
    expect(_restaurants.searches.single.lat, 5.4);
  });

  testWidgets('a pending location never reaches the next account', (
    tester,
  ) async {
    final gps = Completer<Position>();
    _profile.profile = {'useCurrentLocation': true};
    _location.position = () => gps.future;
    await _pump(tester);
    _profile.profile = {'baseArea': 'Ipoh'};
    _auth.signIn('second');
    await _settle(tester);
    gps.complete(_position(5.4, 100.3));
    await _settle(tester);
    _expectSearches([ipoh]);
    expect(find.text('Ipoh'), findsOneWidget);
    expect(_profile.saved, isEmpty);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('fallback fits both headers at 320 px, $scale text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(320, 700),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: DirectoryHeader(
                locationLabel: 'ignored',
                usingFallbackLocation: true,
                onChooseLocation: () {},
                onShowMap: () {},
                notificationBell: const SizedBox(width: 44, height: 44),
              ),
            ),
          ),
        ),
      );
      expect(find.text('ignored'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an area saved in Profile replaces the fallback', (tester) async {
    await _pump(tester);
    expect(find.text(_fallbackText), findsOneWidget);
    _profile.profile = {'baseArea': 'Ipoh'};
    final directory = tester.widget<DirectoryScreen>(
      find.byType(DirectoryScreen),
    );
    unawaited(directory.sharedController!.refreshPreferences!());
    await _settle(tester);
    _expectSearches([sunway, ipoh]);
    expect(find.text(_fallbackText), findsNothing);
    expect(find.text('Ipoh'), findsOneWidget);
  });

  testWidgets('the map button: late GPS does not undo a newer area', (
    tester,
  ) async {
    final gps = Completer<Position>();
    await _pump(tester);
    await tester.tap(find.byTooltip('Show map view'));
    await _settle(tester);
    _location.position = () => gps.future;
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('location-fallback')));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Ipoh');
    await _settle(tester);
    await tester.tap(find.text('Ipoh').last);
    await _settle(tester);
    gps.complete(_position(5.4, 100.3));
    await _settle(tester);
    _expectSearches([sunway, ipoh]);
    expect(_profile.saved, ['Ipoh']);
    expect(find.text('Ipoh'), findsOneWidget);
  });

  testWidgets('permission denied on the map button keeps the area', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    await _pump(tester);
    await tester.tap(find.byTooltip('Show map view'));
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await _settle(tester);
    expect(
      find.textContaining('Unable to use your current location.'),
      findsOneWidget,
    );
    expect(find.text('Ipoh'), findsOneWidget);
    expect(_profile.saved, isEmpty);
    _expectSearches([ipoh]);
  });

  for (final scale in [1.0, 1.3, 1.6]) {
    testWidgets('map header with the fallback fits 320 px at $scale', (
      tester,
    ) async {
      final errors = <String>[];
      final original = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.toString());
      await _pump(tester, size: const Size(320, 700), textScale: scale);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      FlutterError.onError = original;
      final header = tester.getRect(find.byKey(const Key('location-fallback')));
      expect(header.bottom, lessThanOrEqualTo(90));
      expect(errors, isEmpty);
    });
  }
}
