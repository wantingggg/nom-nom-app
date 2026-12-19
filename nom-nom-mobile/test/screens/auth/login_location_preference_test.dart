// The real screens and the real UserProfileService, over a fake database.
import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
import 'package:firebase_auth/firebase_auth.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/screens/auth/login_screen.dart';
import 'package:nom_nom_mobile/screens/budget_screen.dart';
import 'package:nom_nom_mobile/screens/directory/directory_screen.dart';
import 'package:nom_nom_mobile/screens/enable_location_screen.dart';
import 'package:nom_nom_mobile/screens/home/home_origin.dart';
import 'package:nom_nom_mobile/screens/home/home_screen.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/screens/profile/location_settings_screen.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakeUser extends Fake
    with MockPlatformInterfaceMixin
    implements UserPlatform {
  _FakeUser(this.uid);
  @override
  final String uid;
  @override
  String? get email => '$uid@nomnom.test';
  @override
  bool get isEmailVerified => true;
  @override
  Future<void> reload() async {}
}

class _FakeAuth extends FirebaseAuthPlatform {
  UserPlatform? user;
  final _changes = StreamController<UserPlatform?>.broadcast();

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
  Stream<UserPlatform?> authStateChanges() => _changes.stream;
  @override
  Future<void> signOut() async {
    user = null;
    _changes.add(null);
  }
}

/// Documents by path. Records every write made through the real service.
class _FakeFirestore extends FirebaseFirestorePlatform {
  final documents = <String, Map<String, dynamic>>{};
  final writes = <Map<String, dynamic>>[];

  /// Holds a write until completed; an error makes it fail.
  Completer<void>? pendingWrite;

  @override
  FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    String? databaseId,
    String? databaseURL,
  }) => this;
  @override
  CollectionReferencePlatform collection(String collectionPath) =>
      _FakeCollection(this, collectionPath);
  @override
  DocumentReferencePlatform doc(String documentPath) =>
      _FakeDocument(this, documentPath);
}

class _FakeCollection extends CollectionReferencePlatform {
  _FakeCollection(this.store, String path) : super(store, path);
  final _FakeFirestore store;
  @override
  DocumentReferencePlatform doc([String? path]) =>
      _FakeDocument(store, '${this.path}/$path');
}

class _FakeDocument extends DocumentReferencePlatform {
  _FakeDocument(this.store, String path) : super(store, path);
  final _FakeFirestore store;

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    expect(options?.merge, isTrue);
    await store.pendingWrite?.future;
    final fields = Map<String, dynamic>.of(data)..remove('updatedAt');
    store.writes.add(fields);
    (store.documents[path] ??= {}).addAll(fields);
  }

  @override
  Future<DocumentSnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) async => _FakeSnapshot(this, store.documents[path]);
}

class _FakeSnapshot extends Fake
    with MockPlatformInterfaceMixin
    implements DocumentSnapshotPlatform {
  _FakeSnapshot(this.reference, this.fields);
  @override
  final DocumentReferencePlatform reference;
  final Map<String, dynamic>? fields;
  @override
  bool get exists => fields != null;
  @override
  String get id => reference.id;
  @override
  Map<String, dynamic>? data() => fields == null ? null : {...fields!};
}

class _FakeGeolocator extends GeolocatorPlatform {
  LocationPermission permission = LocationPermission.denied;
  bool unreadable = false;
  Completer<Position>? pending;
  int checks = 0;

  @override
  Future<bool> isLocationServiceEnabled() async {
    checks++;
    if (unreadable) throw StateError('Permissions API unavailable');
    return true;
  }

  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async => permission;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      pending?.future ?? Future.value(_position);
}

class _FakeMaps extends GoogleMapsFlutterPlatform {
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    void Function(int id) onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) => const SizedBox.expand();
}

final _position = Position(
  latitude: 5.4,
  longitude: 100.3,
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
late _FakeFirestore _db;
late _FakeGeolocator _gps;

Map<String, dynamic> _profile([String uid = 'first']) =>
    _db.documents['users/$uid']!;

void _saved(Map<String, dynamic> fields, {String uid = 'first'}) =>
    _db.documents['users/$uid'] = {'onboardingCompleted': true, ...fields};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _show(WidgetTester tester, Widget screen) async {
  await tester.binding.setSurfaceSize(const Size(900, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  // A first route below, as in the app, so screens can close themselves.
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => screen)),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
}

Future<void> _logIn(WidgetTester tester, [String uid = 'first']) async {
  await _show(
    tester,
    LoginScreen(
      signIn: ({required email, required password}) async {
        _auth.user = _FakeUser(uid);
        return FirebaseAuth.instance.currentUser!;
      },
    ),
  );
  await tester.enterText(find.byType(TextFormField).first, 'me@nomnom.test');
  await tester.enterText(find.byType(TextFormField).last, 'password1');
  final button = find.widgetWithText(FilledButton, 'Login');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await _settle(tester);
}

/// Answers the reminder an existing user gets at login.
Future<void> _skipReminder(WidgetTester tester) async {
  expect(
    tester
        .widget<EnableLocationScreen>(find.byType(EnableLocationScreen))
        .isOnboarding,
    isFalse,
  );
  await tester.tap(find.text('Skip'));
  await _settle(tester);
  expect(find.byType(EnableLocationScreen), findsNothing);
  expect(find.byType(HomeScreen), findsOneWidget);
}

/// Null while Skip is disabled.
VoidCallback? _skipAction(WidgetTester tester) => tester
    .widget<TextButton>(find.widgetWithText(TextButton, 'Skip'))
    .onPressed;

Future<void> _openSettings(WidgetTester tester, {String pick = 'KLCC'}) =>
    _show(
      tester,
      LocationSettingsScreen(
        pickArea: (_, _) async =>
            LocationPickerSelection.area(findMalaysianArea(pick)!),
      ),
    );

void _expectSettings(WidgetTester tester, {String? area, bool gps = false}) {
  expect(find.text(area ?? 'Choose an area'), findsOneWidget);
  expect(tester.widget<Switch>(find.byType(Switch)).value, gps);
}

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    FirebaseAuthPlatform.instance = _auth;
    GoogleMapsFlutterPlatform.instance = _FakeMaps();
  });
  late _FakeFirestore database;
  setUpAll(
    () => FirebaseFirestorePlatform.instance = database = _FakeFirestore(),
  );
  setUp(() {
    _db = database
      ..documents.clear()
      ..writes.clear()
      ..pendingWrite = null;
    _auth.user = _FakeUser('first');
    GeolocatorPlatform.instance = _gps = _FakeGeolocator();
  });

  testWidgets('KLCC survives save, logout, login and reopening Settings', (
    tester,
  ) async {
    _saved({'useCurrentLocation': false});
    await _openSettings(tester);
    _expectSettings(tester);
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pump();
    final save = find.byKey(const Key('save-location'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _settle(tester);
    expect(_profile()['baseArea'], 'KLCC');
    final stored = {..._profile()};
    _db.writes.clear();

    await FirebaseAuth.instance.signOut();
    await _logIn(tester);
    await _skipReminder(tester);
    expect(find.text('KLCC'), findsWidgets, reason: 'Home searches from KLCC');

    await _openSettings(tester);
    _expectSettings(tester, area: 'KLCC');
    expect(_db.writes, isEmpty);
    expect(_profile(), stored);
  });

  testWidgets('a valid baseArea beats an older selectedArea everywhere', (
    tester,
  ) async {
    _saved({
      'useCurrentLocation': false,
      'baseArea': 'KLCC',
      'selectedArea': 'Ipoh',
    });
    await _logIn(tester);
    await _skipReminder(tester);
    final directory = tester.widget<DirectoryScreen>(
      find.byType(DirectoryScreen),
    );
    expect(directory.currentLocationLabel, 'KLCC');
    await _openSettings(tester);
    _expectSettings(tester, area: 'KLCC');

    final resolver = HomeOriginResolver(
      requestPosition: () => throw StateError('GPS is not needed'),
      lookupLocality: (_) async => null,
    );
    await resolver.resolveSaved(UserProfileService().getCurrentUserProfile);
    expect(resolver.origin.target, findMalaysianArea('KLCC')!.location);
    expect(_db.writes, isEmpty);
  });

  testWidgets('saving a new area in Settings beats the old selectedArea', (
    tester,
  ) async {
    _saved({
      'useCurrentLocation': false,
      'baseArea': 'Ipoh',
      'selectedArea': 'Ipoh',
    });
    await _openSettings(tester);
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pump();
    final save = find.byKey(const Key('save-location'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _settle(tester);
    await FirebaseAuth.instance.signOut();
    await _logIn(tester);
    await _skipReminder(tester);
    expect(
      tester
          .widget<DirectoryScreen>(find.byType(DirectoryScreen))
          .currentLocationLabel,
      'KLCC',
    );
  });

  testWidgets('no saved area: Skip reaches Home, with its own fallback', (
    tester,
  ) async {
    _saved({'useCurrentLocation': false});
    await _logIn(tester);
    await _skipReminder(tester);
    expect(find.text('Bandar Sunway (default search area)'), findsOneWidget);
    expect(_db.writes, isEmpty);
  });

  for (final (label, granted, unreadable) in [
    ('granted', true, false),
    ('missing', false, false),
    ('unreadable', false, true),
  ]) {
    testWidgets('current location off: reminded at every login, permission '
        '$label', (tester) async {
      if (granted) _gps.permission = LocationPermission.whileInUse;
      _gps.unreadable = unreadable;
      _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
      final before = {..._profile()};
      for (var login = 0; login < 2; login++) {
        await _logIn(tester);
        await _skipReminder(tester);
        await FirebaseAuth.instance.signOut();
      }
      expect(_db.writes, isEmpty);
      expect(_profile(), before);
    });
  }

  testWidgets('current location with permission goes to Home', (tester) async {
    _gps.permission = LocationPermission.whileInUse;
    _saved({'useCurrentLocation': true});
    await _logIn(tester);
    expect(find.byType(EnableLocationScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(_db.writes, isEmpty);
  });

  for (final (label, permission, unreadable) in [
    ('denied', LocationPermission.denied, false),
    ('denied forever', LocationPermission.deniedForever, false),
    ('unreadable', LocationPermission.denied, true),
  ]) {
    testWidgets('permission $label: asked, Enable fails, Skip reaches Home '
        'and writes nothing', (tester) async {
      _gps
        ..permission = permission
        ..unreadable = unreadable;
      _saved({'useCurrentLocation': true, 'selectedArea': 'Ipoh'});
      final before = {..._profile()};
      await _logIn(tester);
      expect(
        tester
            .widget<EnableLocationScreen>(find.byType(EnableLocationScreen))
            .isOnboarding,
        isFalse,
      );
      await tester.tap(find.text('Enable location'));
      await _settle(tester);
      expect(find.byType(EnableLocationScreen), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await _settle(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(_db.writes, isEmpty);
      expect(_profile(), before);
    });
  }

  testWidgets('Skip never clears a saved area', (tester) async {
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    await _show(tester, const EnableLocationScreen(isOnboarding: false));
    await tester.tap(find.text('Skip'));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(_db.writes, isEmpty);
    expect(_profile()['baseArea'], 'KLCC');
  });

  testWidgets('Skip works while GPS is pending; its late answer is ignored', (
    tester,
  ) async {
    _gps
      ..permission = LocationPermission.whileInUse
      ..pending = Completer();
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    await _show(tester, const EnableLocationScreen(isOnboarding: false));
    await tester.tap(find.text('Enable location'));
    await tester.pump();
    await tester.tap(find.text('Skip'));
    await tester.pump();
    _gps.pending!.complete(_position);
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(_db.writes, isEmpty);
  });

  testWidgets('Skip waits while the GPS choice is being saved', (tester) async {
    _gps.permission = LocationPermission.whileInUse;
    _db.pendingWrite = Completer();
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    await _logIn(tester);
    expect(_skipAction(tester), isNotNull);
    await tester.tap(find.text('Enable location'));
    await _settle(tester);
    expect(_skipAction(tester), isNull);
    await tester.tap(find.text('Skip'));
    await _settle(tester);
    expect(find.byType(EnableLocationScreen), findsOneWidget);

    _db.pendingWrite!.complete();
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(_profile()['useCurrentLocation'], isTrue);
  });

  testWidgets('a failed save gives Skip back and keeps the area', (
    tester,
  ) async {
    _gps.permission = LocationPermission.whileInUse;
    _db.pendingWrite = Completer();
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    final before = {..._profile()};
    await _logIn(tester);
    await tester.tap(find.text('Enable location'));
    await _settle(tester);
    expect(_skipAction(tester), isNull);
    _db.pendingWrite!.completeError(StateError('save failed'));
    await _settle(tester);
    expect(
      find.text('Couldn’t set your location. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('save failed'), findsNothing);
    expect(_skipAction(tester), isNotNull);
    await _skipReminder(tester);
    expect(_db.writes, isEmpty);
    expect(_profile(), before);
  });

  testWidgets('Enable switches an existing user to GPS', (tester) async {
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    await _logIn(tester);
    _gps.permission = LocationPermission.whileInUse;
    await tester.tap(find.text('Enable location'));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(_db.writes, hasLength(1));
    expect(_profile()['useCurrentLocation'], isTrue);
    expect(_profile()['baseArea'], isNull);
    expect((_profile()['currentLocation'] as GeoPoint).latitude, 5.4);
  });

  for (final enable in [false, true]) {
    testWidgets('new users keep onboarding: ${enable ? 'Enable' : 'Skip'}', (
      tester,
    ) async {
      if (enable) _gps.permission = LocationPermission.whileInUse;
      await _logIn(tester);
      expect(
        tester
            .widget<EnableLocationScreen>(find.byType(EnableLocationScreen))
            .isOnboarding,
        isTrue,
      );
      await tester.tap(find.text(enable ? 'Enable location' : 'Skip'));
      await _settle(tester);
      expect(find.byType(BudgetScreen), findsOneWidget);
      expect(_db.writes, hasLength(1));
      expect(_profile()['useCurrentLocation'], enable);
    });
  }

  testWidgets('a second account never gets the first account\'s area', (
    tester,
  ) async {
    _saved({'useCurrentLocation': false, 'baseArea': 'KLCC'});
    _saved({'useCurrentLocation': false, 'baseArea': 'Ipoh'}, uid: 'second');
    await _logIn(tester);
    await _skipReminder(tester);
    await FirebaseAuth.instance.signOut();
    await _logIn(tester, 'second');
    await _skipReminder(tester);
    expect(find.text('KLCC'), findsNothing);
    await _openSettings(tester);
    _expectSettings(tester, area: 'Ipoh');
    expect(_profile()['baseArea'], 'KLCC');
    expect(_db.writes, isEmpty);
  });
}
