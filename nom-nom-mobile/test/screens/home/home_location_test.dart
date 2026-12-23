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
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/models/restaurant_place_suggestion.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/home/home_screen.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';
import 'package:nom_nom_mobile/services/location_search_service.dart';
import 'package:nom_nom_mobile/services/location_service.dart';
import 'package:nom_nom_mobile/services/notification_banner_controller.dart';
import 'package:nom_nom_mobile/services/notification_service.dart';
import 'package:nom_nom_mobile/services/restaurant_service.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/bottom_navigation_bar.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';
import 'package:nom_nom_mobile/widgets/keyboard_dismiss_area.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakeUser extends Fake
    with MockPlatformInterfaceMixin
    implements UserPlatform {
  _FakeUser(this.uid);
  @override
  final String uid;
  @override
  String? get displayName => 'Test';
  @override
  String? get email => null;
  @override
  String? get photoURL => null;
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

/// A map with a working controller, recording where the camera is sent.
class _RecordingMaps extends Fake
    with MockPlatformInterfaceMixin
    implements GoogleMapsFlutterPlatform {
  final moves = <Object>[];

  @override
  Widget buildViewWithConfiguration(
    int creationId,
    void Function(int id) onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
    Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers = const {},
  }) => _CreatedMap(() => onPlatformViewCreated(creationId));

  @override
  Future<void> moveCamera(CameraUpdate update, {required int mapId}) async =>
      moves.add(update.toJson());

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName.toString().contains('"on')
      ? const Stream<Never>.empty()
      : Future<void>.value();
}

class _CreatedMap extends StatefulWidget {
  const _CreatedMap(this.onCreated);
  final VoidCallback onCreated;
  @override
  State<_CreatedMap> createState() => _CreatedMapState();
}

class _CreatedMapState extends State<_CreatedMap> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onCreated());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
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
  Future<Map<String, dynamic>> Function()? load;
  Object? saveError;

  @override
  Future<Map<String, dynamic>> getCurrentUserProfile() async =>
      load == null ? profile : await load!();
  @override
  Future<List<String>> getFavouriteIds() async => const [];
  @override
  Future<void> saveSelectedArea(String area) async {
    if (saveError != null) throw saveError!;
    saved.add(area);
  }

  @override
  Future<void> saveLocationPreferences({
    required bool useCurrentLocation,
    String? baseArea,
    GeoPoint? currentLocation,
  }) async => saved.add('gps');
}

class _FakeRestaurants extends Fake implements RestaurantService {
  final searches = <({double lat, double lng, String query})>[];
  final strictHalal = <bool>[];
  final filters = <({List<String> cuisines, double? rating, double? budget})>[];
  Object? error;

  /// Answers a search by its latitude; no restaurants when unset.
  Future<List<Restaurant>> Function(double latitude)? results;

  List<RestaurantPlaceSuggestion> suggestions = const [];
  final opened = <String>[];
  final autocompleted = <String>[];

  /// When set, autocomplete replies wait for it, like a slow network.
  Completer<void>? suggestionsGate;

  @override
  Future<List<RestaurantPlaceSuggestion>> autocompleteRestaurants(
    String query,
  ) async {
    autocompleted.add(query);
    await suggestionsGate?.future;
    return suggestions;
  }

  @override
  Future<RestaurantDetails> getDetails(String placeId) async {
    opened.add(placeId);
    throw const RestaurantServiceException('Not needed here.');
  }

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
    this.strictHalal.add(strictHalal);
    filters.add((
      cuisines: cuisineIds,
      rating: minimumRating,
      budget: maxBudget,
    ));
    if (error != null) throw error!;
    return results == null ? const [] : await results!(latitude);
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

/// A searched place, which is not in the app's area list.
const _ss15 = MalaysianArea(
  name: 'Ss 15',
  latitude: 3.0736,
  longitude: 101.5874,
);

/// Opens the picker, types a place and takes the automatic search's result.
Future<void> _chooseSearchedPlace(
  WidgetTester tester,
  String current, {
  bool fromList = false,
}) async {
  if (fromList) {
    await tester.tap(find.byKey(const Key('directory-location')));
  } else {
    await tester.tap(find.byTooltip('Show map view'));
    await _settle(tester);
    await tester.tap(find.text(current).last);
  }
  await _settle(tester);
  expect(find.byType(LocationPickerScreen), findsOneWidget);
  await tester.enterText(find.byType(TextField).last, 'SS15');
  await tester.pump(const Duration(milliseconds: 800));
  await _settle(tester);
  await tester.tap(find.text('Subang Jaya, Selangor'));
  await _settle(tester);
}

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
        searchLocations: (query) async => [
          LocationSearchResult(area: _ss15, town: 'Subang Jaya, Selangor'),
        ],
        // The real one listens to Firestore.
        banners: NotificationBannerController(
          service: NotificationService(
            latestLoader: (uid) {
              _bannerListens.add(uid);
              return const Stream.empty();
            },
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

final _bannerListens = <String>[];

Restaurant _restaurantIn(MalaysianArea area) => Restaurant(
  id: 'place-${area.name}',
  name: '${area.name} Cafe',
  address: area.name,
  latitude: area.latitude,
  longitude: area.longitude,
  userRatingCount: 1,
  types: const [],
);

/// Marker images are drawn outside the test clock.
Future<void> _settleImages(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tapTab(WidgetTester tester, int index) async {
  tester
      .widget<AppBottomNavigation>(find.byType(AppBottomNavigation))
      .onSelected(index);
  await _settle(tester);
}

/// Visits Profile, reports what was saved there, and returns Home.
Future<void> _leaveProfile(
  WidgetTester tester, {
  bool location = false,
  bool preferences = false,
}) async {
  await _tapTab(tester, 4);
  final profile = tester.widget<ProfilePreferencesScreen>(
    find.byType(ProfilePreferencesScreen),
  );
  if (location) profile.onLocationSaved!();
  if (preferences) profile.onPreferencesChanged!();
  await _tapTab(tester, 0);
  await _settleImages(tester);
}

GoogleMap _map(WidgetTester tester) =>
    tester.widget<GoogleMap>(find.byType(GoogleMap, skipOffstage: false));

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

  testWidgets('Bite Directory list: a tap closes the keyboard, and '
      'controls respond at once', (tester) async {
    _restaurants.results = (_) async => [_restaurantIn(sunway)];
    await _pump(tester, size: const Size(800, 700));
    await _settleImages(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Sushi');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('1 restaurant found'));
    await _settle(tester);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.widget<TextField>(field).controller!.text, 'Sushi');
    _expectSearches([sunway]);

    await tester.tap(field);
    await _settle(tester);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(
      find.byKey(const ValueKey('directory-details-place-Bandar Sunway')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RestaurantDetailsScreen), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'map: a tap closes the keyboard and the map is not wrapped',
    (tester) async {
      await _pump(tester);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      final field = find.byType(TextField).hitTestable();
      for (final close in <Future<void> Function()>[
        () async => _map(tester).onTap!(const LatLng(3, 101)),
        () => tester.tap(find.text('Bite Directory').hitTestable()),
      ]) {
        await tester.enterText(field, 'S');
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);
        await close();
        await _settle(tester);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.widget<TextField>(field).controller!.text, 'S');
      }
      // A wrapped map would wait for the tap before panning.
      expect(
        find.ancestor(
          of: find.byType(GoogleMap),
          matching: find.byType(KeyboardDismissArea),
        ),
        findsNothing,
      );
      _expectSearches([sunway]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'map suggestions stay after closing and open in one tap',
    (tester) async {
      _restaurants.suggestions = [
        for (var i = 0; i < 12; i++)
          RestaurantPlaceSuggestion(
            placeId: 'p$i',
            displayText: 'Sushi $i, Road',
            mainText: 'Sushi $i',
            secondaryText: 'Road',
          ),
      ];
      await _pump(tester);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      final field = find.byType(TextField).hitTestable();
      await tester.enterText(field, 'Sushi');
      await _settle(tester);
      expect(find.text('Sushi 1'), findsOneWidget);
      await tester.drag(find.text('Sushi 2'), const Offset(0, -50));
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('Sushi 2'), findsOneWidget);

      await tester.tap(field);
      await _settle(tester);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Sushi 2'));
      await _settle(tester);
      expect(_restaurants.opened, ['p2']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  group('map search suggestions are dismissed', () {
    final sushi = [
      for (var i = 0; i < 3; i++)
        RestaurantPlaceSuggestion(
          placeId: 'p$i',
          displayText: 'Sushi $i, Road',
          mainText: 'Sushi $i',
          secondaryText: 'Road',
        ),
    ];
    final panel = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_RestaurantSearchSuggestions',
    );
    final clear = find.byIcon(Icons.close_rounded).hitTestable();
    String text(WidgetTester tester) => tester
        .widget<TextField>(find.byType(TextField).hitTestable())
        .controller!
        .text;

    setUp(() => _restaurants.suggestions = sushi);

    /// Opens Map View and types until the suggestions show.
    Future<void> showSuggestions(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField).hitTestable(), 'Sushi');
      await _settle(tester);
      expect(find.text('Sushi 1'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
    }

    /// Types, and waits until the autocomplete request is sent but unanswered.
    Future<Completer<void>> typeWithPendingReply(
      WidgetTester tester, [
      String query = 'Sushi',
    ]) async {
      final gate = _restaurants.suggestionsGate = Completer<void>();
      await tester.enterText(find.byType(TextField).hitTestable(), query);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_restaurants.autocompleted, isNotEmpty);
      expect(
        find.descendant(
          of: panel,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      return gate;
    }

    testWidgets(
      '1. a map tap closes them and the keyboard, keeping the text',
      (tester) async {
        await _pump(tester);
        await showSuggestions(tester);
        _map(tester).onTap!(const LatLng(3, 101));
        await _settle(tester);
        expect(panel, findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(text(tester), 'Sushi');
        _expectSearches([sunway]);

        // Typing again brings suggestions back.
        await tester.enterText(find.byType(TextField).hitTestable(), 'Sushi 1');
        await _settle(tester);
        expect(find.text('Sushi 2'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      '2. a late autocomplete reply does not bring them back',
      (tester) async {
        await _pump(tester);
        await tester.tap(find.byTooltip('Show map view'));
        await _settle(tester);
        final gate = await typeWithPendingReply(tester);
        _map(tester).onTap!(const LatLng(3, 101));
        await _settle(tester);
        expect(panel, findsNothing);
        gate.complete();
        await _settle(tester);
        expect(panel, findsNothing);
        expect(text(tester), 'Sushi');

        // A tap before the debounce ends sends no request at all.
        _restaurants.autocompleted.clear();
        _restaurants.suggestionsGate = null;
        await tester.enterText(find.byType(TextField).hitTestable(), 'Sushi 2');
        await tester.pump(const Duration(milliseconds: 100));
        _map(tester).onTap!(const LatLng(3, 101));
        await tester.pump(const Duration(milliseconds: 600));
        await _settle(tester);
        expect(_restaurants.autocompleted, isEmpty);
        expect(panel, findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      '3. a marker tap closes them and the keyboard, and shows the preview',
      (tester) async {
        _restaurants.results = (_) async => [_restaurantIn(sunway)];
        await _pump(tester);
        await _settleImages(tester);
        await showSuggestions(tester);
        _map(tester).markers.single.onTap!();
        await _settle(tester);
        expect(panel, findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(text(tester), 'Sushi');
        expect(
          find.text('View Restaurant Details').hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Bandar Sunway Cafe').hitTestable(), findsOneWidget);
        _expectSearches([sunway]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('4. the clear button removes them, the spinner and itself, '
        'with no new search', (tester) async {
      await _pump(tester);
      await showSuggestions(tester);
      await tester.tap(clear);
      await _settle(tester);
      expect(text(tester), isEmpty);
      expect(panel, findsNothing);
      expect(clear, findsNothing);

      // While a reply is still pending.
      final gate = await typeWithPendingReply(tester);
      final requests = _restaurants.autocompleted.length;
      await tester.tap(clear);
      await _settle(tester);
      expect(panel, findsNothing);
      expect(clear, findsNothing);
      gate.complete();
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(panel, findsNothing);
      expect(_restaurants.autocompleted.length, requests);
      _expectSearches([sunway]);

      // A submitted search is still cleared with one new search.
      await tester.enterText(find.byType(TextField).hitTestable(), 'Sushi');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);
      expect(_restaurants.searches.last.query, 'Sushi');
      await tester.tap(clear);
      await _settle(tester);
      expect(clear, findsNothing);
      expect(_restaurants.searches.length, 3);
      expect(_restaurants.searches.last.query, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('5. List View: the clear button hides itself, no new search', (
      tester,
    ) async {
      await _pump(tester);
      final field = find.byType(TextField).hitTestable();
      await tester.enterText(field, 'Sushi');
      await tester.pump();
      expect(clear, findsOneWidget);
      await tester.tap(clear);
      await _settle(tester);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(clear, findsNothing);
      _expectSearches([sunway]);

      // A submitted search is still cleared with one new search.
      await tester.enterText(field, 'Sushi');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);
      expect(_restaurants.searches.last.query, 'Sushi');
      await tester.tap(clear);
      await _settle(tester);
      expect(clear, findsNothing);
      expect(_restaurants.searches.length, 3);
      expect(_restaurants.searches.last.query, isEmpty);
    });

    testWidgets(
      '6. switching views closes them, and a late reply stays hidden',
      (tester) async {
        await _pump(tester);
        await showSuggestions(tester);
        await tester.tap(find.byTooltip('Show list view'));
        await _settle(tester);
        await tester.tap(find.byTooltip('Show map view'));
        await _settle(tester);
        expect(panel, findsNothing);
        expect(text(tester), 'Sushi');

        final gate = await typeWithPendingReply(tester, 'Sushi 1');
        await tester.tap(find.byTooltip('Show list view'));
        await _settle(tester);
        gate.complete();
        await _settle(tester);
        await tester.tap(find.byTooltip('Show map view'));
        await _settle(tester);
        expect(panel, findsNothing);
        _expectSearches([sunway]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      '7. changing the location closes them, keeping the text',
      (tester) async {
        _profile.profile = {'baseArea': 'Ipoh'};
        await _pump(tester);
        await showSuggestions(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Ipoh'));
        await _settle(tester);
        await tester.enterText(find.byType(TextField).last, 'SS15');
        await tester.pump(const Duration(milliseconds: 800));
        await _settle(tester);
        await tester.tap(find.text('Subang Jaya, Selangor'));
        await _settle(tester);
        expect(find.text('Ss 15'), findsWidgets);
        expect(panel, findsNothing);
        expect(text(tester), 'Sushi');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('8. preview card: photo links left, Google Maps logo right, '
        'one row at 320 px, $scale text', (tester) async {
      final errors = <String>[];
      final original = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.toString());
      addTearDown(() => FlutterError.onError = original);
      _restaurants.results = (_) async => [
        Restaurant(
          id: 'place-photo',
          name: 'Photo Cafe With A Rather Long Restaurant Name',
          address: 'Jalan PJS 11/28, Bandar Sunway, Selangor',
          latitude: sunway.latitude,
          longitude: sunway.longitude,
          rating: 4.5,
          userRatingCount: 1,
          types: const [],
          photoGoogleMapsUri: 'https://maps.google.com/?cid=1',
          photoAttributions: const [
            RestaurantPhotoAttribution(
              displayName: 'A Very Long Photographer Display Name',
              uri: 'https://maps.google.com/contrib/1',
            ),
          ],
        ),
      ];
      await _pump(tester, size: const Size(320, 800), textScale: scale);
      await _settleImages(tester);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      _map(tester).markers.single.onTap!();
      await _settle(tester);
      FlutterError.onError = original;

      final card = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_RestaurantPreviewCard',
      );
      Finder inCard(Finder f) => find.descendant(of: card, matching: f);
      final logo = inCard(find.byType(GoogleMapsAttribution));
      final credit = inCard(
        find.text('Photo by A Very Long Photographer Display Name'),
      );
      final source = inCard(find.text('View photo on Google Maps'));
      expect(logo, findsOneWidget);
      expect(credit, findsOneWidget);
      expect(source, findsOneWidget);

      final cardRect = tester.getRect(card);
      final logoRect = tester.getRect(logo);
      final creditRect = tester.getRect(credit);
      final sourceRect = tester.getRect(source);
      // Links on the left from the card's edge, logo on the right edge.
      expect(creditRect.left, moreOrLessEquals(cardRect.left + 15));
      expect(sourceRect.left, moreOrLessEquals(cardRect.left + 15));
      expect(logoRect.right, moreOrLessEquals(cardRect.right - 15));
      expect(logoRect.left, greaterThan(creditRect.right));
      expect(logoRect.left, greaterThan(sourceRect.right));
      // One row: the logo sits beside the links, below the photo row.
      expect(logoRect.center.dy, greaterThan(creditRect.top));
      expect(logoRect.center.dy, lessThan(sourceRect.bottom + 6));
      expect(
        creditRect.top,
        greaterThan(tester.getRect(inCard(find.text('Popular nearby'))).bottom),
      );
      // Branding is unchanged.
      expect(
        tester
            .getSize(find.descendant(of: logo, matching: find.byType(Image)))
            .height,
        12,
      );
      expect(errors, isEmpty);
    });
  }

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

  testWidgets('a searched place drives List and Map View, and is never saved', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    _restaurants.results = (latitude) async =>
        latitude == _ss15.latitude ? [_restaurantIn(_ss15)] : const [];
    await _pump(tester);
    await _chooseSearchedPlace(tester, 'Ipoh');
    await _settleImages(tester);
    _expectSearches([ipoh, _ss15]);
    expect(find.text('Ss 15'), findsWidgets);
    expect(
      _map(tester).markers.map((marker) => marker.position.latitude),
      contains(_ss15.latitude),
    );

    // List View shows the same place and its restaurants, without a search.
    await tester.tap(find.byTooltip('Show list view'));
    await _settleImages(tester);
    expect(find.text('Ss 15'), findsWidgets);
    expect(find.text('Ss 15 Cafe'), findsWidgets);
    _expectSearches([ipoh, _ss15]);

    // Other tabs, and Profile without a change, keep the place.
    await _tapTab(tester, 1);
    await _tapTab(tester, 0);
    await _leaveProfile(tester);
    await _leaveProfile(tester, preferences: true);
    _expectSearches([ipoh, _ss15, _ss15]);
    expect(find.text('Ss 15'), findsWidgets);
    expect(_profile.saved, isEmpty);

    // A restart starts again from the saved location.
    await tester.pumpWidget(const SizedBox());
    _restaurants.searches.clear();
    await _pump(tester);
    _expectSearches([ipoh]);
    expect(find.text('Ss 15'), findsNothing);
  });

  testWidgets('List View opens the same picker and stays in List View', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    _restaurants.results = (latitude) async =>
        latitude == _ss15.latitude ? [_restaurantIn(_ss15)] : const [];
    await _pump(tester);
    await _chooseSearchedPlace(tester, 'Ipoh', fromList: true);
    await _settleImages(tester);
    _expectSearches([ipoh, _ss15]);
    expect(find.byTooltip('Show map view'), findsOneWidget);
    expect(find.text('1 restaurant found'), findsOneWidget);

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Show map view'));
      await _settleImages(tester);
      expect(find.text('Ss 15'), findsWidgets);
      expect(_map(tester).markers.map((m) => m.position), [_ss15.location]);
      await tester.tap(find.byTooltip('Show list view'));
      await _settleImages(tester);
      expect(find.text('Ss 15'), findsWidgets);
    }
    _expectSearches([ipoh, _ss15]);
    expect(_profile.saved, isEmpty);

    // A listed area still works from List View, and is saved as before.
    await tester.tap(find.byKey(const Key('directory-location')));
    await _settle(tester);
    expect(find.text('Currently exploring Ss 15'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Ipoh');
    await _settle(tester);
    await tester.tap(find.text('Ipoh').last);
    await _settle(tester);
    _expectSearches([ipoh, _ss15, ipoh]);
    expect(_profile.saved, ['Ipoh']);
  });

  testWidgets('filters and dining preferences apply to a searched place', (
    tester,
  ) async {
    _profile.profile = {
      'baseArea': 'Ipoh',
      'cuisinePreferences': ['japanese', 'korean'],
      'budgetPerPerson': 25,
      'preferredDistanceKm': 6,
      'halalRequired': true,
    };
    await _pump(tester);
    await _chooseSearchedPlace(tester, 'Ipoh', fromList: true);
    _expectSearches([ipoh, _ss15]);
    expect(_restaurants.strictHalal, [true, true]);
    expect(
      _restaurants.filters.last.toString(),
      _restaurants.filters.first.toString(),
    );

    // A cuisine chosen afterwards searches the same place, and is kept when
    // the location changes again.
    final chip = find.ancestor(
      of: find.textContaining('Japanese'),
      matching: find.byType(ChoiceChip),
    );
    await tester.dragUntilVisible(
      chip,
      find
          .ancestor(
            of: find.byType(ChoiceChip).first,
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(-80, 0),
    );
    await _settle(tester);
    await tester.tap(chip.first);
    await _settle(tester);
    _expectSearches([ipoh, _ss15, _ss15]);
    expect(_restaurants.filters.last.cuisines, ['japanese']);
    await _chooseSearchedPlace(tester, 'Ss 15', fromList: true);
    _expectSearches([ipoh, _ss15, _ss15, _ss15]);
    expect(_restaurants.filters.last.cuisines, ['japanese']);
    expect(_restaurants.strictHalal.last, isTrue);
    expect(_profile.saved, isEmpty);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('the List View location keeps its layout, $scale text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<(Size, Offset, TextStyle?)> layout(
        String label,
        VoidCallback? onTap,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 700),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: DirectoryHeader(
                    locationLabel: label,
                    onChooseLocation: onTap,
                    onShowMap: () {},
                    notificationBell: const SizedBox(width: 44, height: 44),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        return (
          tester.getSize(find.byType(DirectoryHeader)),
          tester.getTopLeft(find.text(label)),
          tester.widget<Text>(find.text(label)).style,
        );
      }

      expect(await layout('Ipoh', () {}), await layout('Ipoh', null));
      await layout('Taman Contoh Yang Sangat Panjang Namanya', () {});
    });
  }

  testWidgets('saving a location in Profile replaces a searched place', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    await _pump(tester);
    await _chooseSearchedPlace(tester, 'Ipoh');
    await _leaveProfile(tester, location: true);
    _expectSearches([ipoh, _ss15, ipoh]);
    expect(_profile.saved, isEmpty);
  });

  testWidgets('a searched place never reaches the next account', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    await _pump(tester);
    await _chooseSearchedPlace(tester, 'Ipoh');
    _auth.signIn('second');
    await _settle(tester);
    _expectSearches([ipoh, _ss15, ipoh]);
    expect(find.text('Ss 15'), findsNothing);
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

  testWidgets('the banner listens for the signed-in account only', (
    tester,
  ) async {
    _bannerListens.clear();
    await _pump(tester);
    expect(_bannerListens, ['first']);
    _auth.signIn('second');
    await _settle(tester);
    expect(_bannerListens, ['first', 'second']);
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

  group('a location saved in Profile', () {
    final puchong = findMalaysianArea('Puchong')!;
    final byLatitude = {
      for (final area in [sunway, ipoh, puchong]) area.latitude: area,
    };

    setUp(() {
      _profile.profile = {'baseArea': 'Ipoh'};
      _restaurants.results = (latitude) async {
        final area = byLatitude[latitude];
        return area == null ? const [] : [_restaurantIn(area)];
      };
    });

    void expectShown(WidgetTester tester, MalaysianArea area) {
      expect(find.text(area.name), findsWidgets);
      expect(find.text('${area.name} Cafe'), findsOneWidget);
      expect(find.text('1 restaurant found'), findsOneWidget);
      expect(_map(tester).markers.map((m) => m.position), [area.location]);
    }

    /// Picks an area from the map header, then returns to the list.
    Future<void> chooseOnMap(WidgetTester tester, String area) async {
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Ipoh'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField).last, area);
      await _settle(tester);
      await tester.tap(find.text(area).last);
      await _settle(tester);
      await tester.tap(find.byTooltip('Show list view'));
      await _settle(tester);
    }

    testWidgets('moves the label, search, map, markers and list together', (
      tester,
    ) async {
      final maps = _RecordingMaps();
      final original = GoogleMapsFlutterPlatform.instance;
      GoogleMapsFlutterPlatform.instance = maps;
      addTearDown(() => GoogleMapsFlutterPlatform.instance = original);
      await _pump(tester);
      await _settleImages(tester);
      expectShown(tester, ipoh);

      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh, puchong]);
      expectShown(tester, puchong);
      expect(find.text('Ipoh Cafe'), findsNothing);
      expect(_map(tester).initialCameraPosition.target, puchong.location);
      expect(
        maps.moves.last.toString(),
        contains('${puchong.latitude}, ${puchong.longitude}'),
      );

      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      expect(find.text('Puchong'), findsOneWidget);
      _expectSearches([ipoh, puchong]);
    });

    testWidgets('makes no request when it is unchanged', (tester) async {
      await _pump(tester);
      await _settleImages(tester);
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh]);
      expectShown(tester, ipoh);
      // Leaving Profile without saving changes nothing either.
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester);
      _expectSearches([ipoh]);
    });

    testWidgets('food or budget changes still refresh the same area', (
      tester,
    ) async {
      await _pump(tester);
      await _leaveProfile(tester, preferences: true);
      _expectSearches([ipoh, ipoh]);
    });

    testWidgets('food and location changes together search once', (
      tester,
    ) async {
      await _pump(tester);
      _profile.profile = {'baseArea': 'Puchong', 'halalPreference': true};
      await _leaveProfile(tester, location: true, preferences: true);
      _expectSearches([ipoh, puchong]);
    });

    testWidgets('keeps the search text and filters', (tester) async {
      await _pump(tester);
      await tester.enterText(find.byType(TextField).first, 'ramen');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settleImages(tester);
      await tester.tap(find.textContaining('Halal').first);
      await _settleImages(tester);
      expect(_restaurants.strictHalal.last, isTrue);
      final before = _restaurants.searches.length;
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester, location: true);
      expect(_restaurants.searches, hasLength(before + 1));
      expect(_restaurants.searches.last.lat, puchong.latitude);
      expect(_restaurants.searches.last.query, 'ramen');
      expect(_restaurants.strictHalal.last, isTrue);
      expect(find.widgetWithText(TextField, 'ramen'), findsOneWidget);
    });

    testWidgets('a failed search never shows the previous area', (
      tester,
    ) async {
      await _pump(tester);
      await _settleImages(tester);
      _profile.profile = {'baseArea': 'Puchong'};
      _restaurants.error = const RestaurantServiceException('Search failed.');
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh, puchong]);
      expect(find.text('Puchong'), findsOneWidget);
      expect(find.text('Could not load restaurants'), findsOneWidget);
      expect(find.text('0 restaurants found'), findsOneWidget);
      expect(find.text('Ipoh Cafe'), findsNothing);
      expect(_map(tester).markers, isEmpty);

      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      expect(
        find.text('Could not load restaurants in this area.'),
        findsOneWidget,
      );
      expect(find.textContaining('Showing previous results'), findsNothing);

      // Retry searches the new area.
      _restaurants.error = null;
      await tester.tap(find.byTooltip('Try again'));
      await _settleImages(tester);
      _expectSearches([ipoh, puchong, puchong]);
      expect(_map(tester).markers.map((m) => m.position), [puchong.location]);
    });

    testWidgets('a slow search for the previous area is ignored', (
      tester,
    ) async {
      final slow = Completer<List<Restaurant>>();
      _restaurants.results = (latitude) => latitude == ipoh.latitude
          ? slow.future
          : Future.value([_restaurantIn(puchong)]);
      await _pump(tester);
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester, location: true);
      expectShown(tester, puchong);
      slow.complete([_restaurantIn(ipoh)]);
      await _settleImages(tester);
      expectShown(tester, puchong);
    });

    testWidgets('an area chosen on Home meanwhile wins', (tester) async {
      await _pump(tester);
      final slow = Completer<Map<String, dynamic>>();
      _profile.load = () => slow.future;
      await _leaveProfile(tester, location: true);
      await chooseOnMap(tester, 'Bandar Sunway');
      slow.complete({'baseArea': 'Puchong'});
      await _settleImages(tester);
      _expectSearches([ipoh, sunway]);
      expectShown(tester, sunway);
    });

    testWidgets('replaces a Home choice that could not be saved', (
      tester,
    ) async {
      await _pump(tester);
      _profile.saveError = StateError('offline');
      await chooseOnMap(tester, 'Puchong');
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh, puchong, ipoh]);
      expectShown(tester, ipoh);
    });

    testWidgets('a searched map position survives an unchanged save', (
      tester,
    ) async {
      await _pump(tester);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      _map(tester).onCameraMove!(
        CameraPosition(target: sunway.location, zoom: 14),
      );
      _map(tester).onCameraIdle!();
      await _settle(tester);
      await tester.tap(find.textContaining('Search this area'));
      await _settle(tester);
      _expectSearches([ipoh, sunway]);
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh, sunway]);
      // A different saved area does replace it.
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh, sunway, puchong]);
    });

    testWidgets('switching to the current location searches once there', (
      tester,
    ) async {
      await _pump(tester);
      _profile.profile = {'useCurrentLocation': true};
      _location.position = () async => _position(5.4, 100.3);
      await _leaveProfile(tester, location: true);
      expect(_restaurants.searches, hasLength(2));
      expect(_restaurants.searches.last.lat, 5.4);
      expect(find.text('George Town'), findsOneWidget);
      expect(find.text('Ipoh Cafe'), findsNothing);
      // Saved again unchanged: nothing more.
      await _leaveProfile(tester, location: true);
      expect(_restaurants.searches, hasLength(2));
    });

    testWidgets('without GPS says the previous area is still used', (
      tester,
    ) async {
      await _pump(tester);
      await _settleImages(tester);
      _profile.profile = {'useCurrentLocation': true};
      await _leaveProfile(tester, location: true);
      expect(
        find.text(
          'Your current location isn’t available. Still searching around '
          'Ipoh.',
        ),
        findsOneWidget,
      );
      _expectSearches([ipoh]);
      expectShown(tester, ipoh);

      // Saving again once GPS works uses it.
      _location.position = () async => _position(5.4, 100.3);
      await _leaveProfile(tester, location: true);
      expect(_restaurants.searches.last.lat, 5.4);
      expect(_restaurants.searches, hasLength(2));
    });

    testWidgets('replaces a device location still being found', (tester) async {
      final gps = Completer<Position>();
      _profile.profile = {'useCurrentLocation': true};
      _location.position = () => gps.future;
      await _pump(tester);
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester, location: true);
      gps.complete(_position(5.4, 100.3));
      await _settleImages(tester);
      _expectSearches([puchong]);
      expectShown(tester, puchong);
    });

    testWidgets('the same area as the fallback drops the label only', (
      tester,
    ) async {
      _profile.profile = {};
      await _pump(tester);
      expect(find.text(_fallbackText), findsOneWidget);
      _profile.profile = {'baseArea': 'Bandar Sunway'};
      await _leaveProfile(tester, location: true);
      expect(find.text(_fallbackText), findsNothing);
      _expectSearches([sunway]);
    });

    testWidgets('is tried again after the profile could not be read', (
      tester,
    ) async {
      await _pump(tester);
      _profile.load = () async => throw StateError('offline');
      await _leaveProfile(tester, location: true);
      _expectSearches([ipoh]);
      _profile.load = null;
      _profile.profile = {'baseArea': 'Puchong'};
      await _leaveProfile(tester);
      _expectSearches([ipoh, puchong]);
    });

    testWidgets('never reaches the next account', (tester) async {
      await _pump(tester);
      final slow = Completer<Map<String, dynamic>>();
      _profile.load = () => slow.future;
      await _leaveProfile(tester, location: true);
      _profile
        ..load = null
        ..profile = {'baseArea': 'Bandar Sunway'};
      _auth.signIn('second');
      await _settleImages(tester);
      slow.complete({'baseArea': 'Puchong'});
      await _settleImages(tester);
      _expectSearches([ipoh, sunway]);
      expectShown(tester, sunway);
    });
  });

  group('a failed search after the map header picker', () {
    final puchong = findMalaysianArea('Puchong')!;

    Future<void> openPicker(WidgetTester tester) async {
      _profile.profile = {'baseArea': 'Ipoh'};
      _restaurants.results = (latitude) async => [
        _restaurantIn(latitude == ipoh.latitude ? ipoh : puchong),
      ];
      await _pump(tester);
      await _settleImages(tester);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
      expect(_map(tester).markers.map((m) => m.position), [ipoh.location]);
      _restaurants.error = const RestaurantServiceException('Search failed.');
      await tester.tap(find.widgetWithText(TextButton, 'Ipoh'));
      await _settle(tester);
    }

    Future<void> chooseArea(WidgetTester tester, String area) async {
      await tester.enterText(find.byType(TextField).last, area);
      await _settle(tester);
      await tester.tap(find.text(area).last);
      await _settle(tester);
    }

    Future<void> expectCleared(WidgetTester tester) async {
      expect(_map(tester).markers, isEmpty);
      expect(
        find.text('Could not load restaurants in this area.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Show list view'));
      await _settle(tester);
      expect(find.text('Ipoh Cafe'), findsNothing);
      expect(find.text('0 restaurants found'), findsOneWidget);
      expect(find.text('Could not load restaurants'), findsOneWidget);
      await tester.tap(find.byTooltip('Show map view'));
      await _settle(tester);
    }

    testWidgets('clears the old area and retries the new one', (tester) async {
      await openPicker(tester);
      await chooseArea(tester, 'Puchong');
      _expectSearches([ipoh, puchong]);
      expect(find.text('Puchong'), findsOneWidget);
      await expectCleared(tester);

      _restaurants.error = null;
      await tester.tap(find.byTooltip('Try again'));
      await _settleImages(tester);
      _expectSearches([ipoh, puchong, puchong]);
      expect(_map(tester).markers.map((m) => m.position), [puchong.location]);
    });

    testWidgets('clears the old area for the current location too', (
      tester,
    ) async {
      await openPicker(tester);
      _location.position = () async => _position(5.4, 100.3);
      await tester.tap(
        find
            .textContaining(RegExp('current location', caseSensitive: false))
            .first,
      );
      await _settle(tester);
      expect(_restaurants.searches, hasLength(2));
      await expectCleared(tester);
      await tester.tap(find.byTooltip('Try again'));
      await _settle(tester);
      expect(_restaurants.searches, hasLength(3));
      expect(_restaurants.searches.last.lat, 5.4);
    });

    testWidgets('keeps results when the same area is chosen again', (
      tester,
    ) async {
      await openPicker(tester);
      await chooseArea(tester, 'Ipoh');
      _expectSearches([ipoh, ipoh]);
      expect(_map(tester).markers.map((m) => m.position), [ipoh.location]);
    });
  });

  testWidgets('the map label turns brown on hover without a background', (
    tester,
  ) async {
    _profile.profile = {'baseArea': 'Ipoh'};
    await _pump(tester);
    await tester.tap(find.byTooltip('Show map view'));
    await _settle(tester);
    final button = find.widgetWithText(TextButton, 'Ipoh');
    final chevron = find.descendant(
      of: button,
      matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
    );
    Color? textColor() => tester
        .widget<RichText>(
          find.descendant(
            of: find.text('Ipoh'),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style
        ?.color;
    Color? chevronColor() => IconTheme.of(tester.element(chevron)).color;
    expect(textColor(), AppTheme.mutedText);
    expect(chevronColor(), AppTheme.mutedText);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(button));
    await _settle(tester);
    expect(textColor(), AppTheme.brown);
    expect(chevronColor(), AppTheme.brown);

    final style = tester.widget<TextButton>(button).style!;
    const hovered = {WidgetState.hovered};
    expect(style.overlayColor!.resolve(hovered), Colors.transparent);
    expect(style.side!.resolve(hovered), BorderSide.none);
    expect(style.side!.resolve({WidgetState.focused})!.color, AppTheme.brown);
    expect(
      style.overlayColor!.resolve({WidgetState.pressed}),
      isNot(Colors.transparent),
    );

    await tester.tap(button);
    await _settle(tester);
    expect(find.text('Select Location'), findsOneWidget);
    expect(find.text('Currently exploring Ipoh'), findsOneWidget);
  });

  testWidgets('the Profile menu reports location separately, never on Back', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileRecommendationsMenu(
            onPreferencesChanged: () => calls.add('preferences'),
            onLocationSaved: () => calls.add('location'),
          ),
        ),
      ),
    );
    Future<void> open(String title, bool? result) async {
      await tester.tap(find.text(title));
      await _settle(tester);
      tester.state<NavigatorState>(find.byType(Navigator)).pop(result);
      await _settle(tester);
    }

    await open('Location Settings', null);
    expect(calls, isEmpty);
    await open('Location Settings', true);
    await open('Food Preferences', true);
    await open('Budget & Distance', true);
    expect(calls, ['location', 'preferences', 'preferences']);
  });
}
