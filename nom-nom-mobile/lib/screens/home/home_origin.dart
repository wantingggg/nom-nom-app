import 'dart:async';

import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../models/malaysian_area.dart';
import '../../models/recommendation_request.dart';
import '../profile/location_settings_screen.dart' show resolveSavedArea;

/// The location saved in a profile: the device location, or a named area.
/// [area] is null when nothing recognisable is saved.
typedef SavedHomeLocation = ({bool current, MalaysianArea? area});

SavedHomeLocation savedHomeLocation(Map<String, dynamic> profile) {
  if (profile['useCurrentLocation'] == true) return (current: true, area: null);
  final saved = profile['baseArea'] ?? profile['selectedArea'];
  return (
    current: false,
    area: resolveSavedArea(saved is String ? saved : null),
  );
}

/// Where Home and Bite Directory search from. Coordinates, name and source are
/// always replaced together, so the shown location matches the one used.
class HomeOrigin {
  const HomeOrigin._({
    required this.target,
    required this.areaName,
    required this.source,
    this.manualArea = false,
    this.isSearchResult = false,
    this.isFallback = false,
    this.isResolving = false,
  });

  static final MalaysianArea _defaultArea = findMalaysianArea('Bandar Sunway')!;

  /// Before the saved location is known. Nothing is searched in this state.
  static final HomeOrigin resolving = HomeOrigin._(
    target: _defaultArea.location,
    areaName: _defaultArea.name,
    source: RecommendationOriginSource.selectedArea,
    isResolving: true,
  );

  /// Bandar Sunway, used only because no valid location is available.
  static final HomeOrigin fallback = HomeOrigin._(
    target: _defaultArea.location,
    areaName: _defaultArea.name,
    source: RecommendationOriginSource.selectedArea,
    isFallback: true,
  );

  factory HomeOrigin.area(MalaysianArea area) => HomeOrigin._(
    target: area.location,
    areaName: area.name,
    source: RecommendationOriginSource.selectedArea,
    manualArea: true,
  );

  /// A place found by searching Malaysia. In memory only, never saved.
  factory HomeOrigin.searchResult(MalaysianArea area) => HomeOrigin._(
    target: area.location,
    areaName: area.name,
    source: RecommendationOriginSource.selectedArea,
    manualArea: true,
    isSearchResult: true,
  );

  factory HomeOrigin.gps(LatLng position, String? locality) => HomeOrigin._(
    target: position,
    areaName: locality ?? 'Current location',
    source: RecommendationOriginSource.gps,
  );

  final LatLng target;
  final String areaName;
  final RecommendationOriginSource source;
  final bool manualArea;

  /// Not one of the listed areas, even when it shares a name with one.
  final bool isSearchResult;
  final bool isFallback;
  final bool isResolving;

  HomeOrigin movedTo(LatLng position) => HomeOrigin._(
    target: position,
    areaName: areaName,
    source: RecommendationOriginSource.mapPosition,
    manualArea: manualArea,
    isSearchResult: isSearchResult,
  );

  RecommendationOrigin toRequestOrigin() => RecommendationOrigin(
    source: source,
    latitude: target.latitude,
    longitude: target.longitude,
    label: source == RecommendationOriginSource.mapPosition
        ? 'Selected map position'
        : areaName,
  );
}

enum HomeLocationOutcome {
  moved,

  /// No coordinates: permission denied, location off, or timed out.
  unavailable,

  /// A newer choice, or an account change, replaced this request.
  superseded,
}

/// Decides Home's origin. Only the newest request may change it, so a slow GPS
/// answer can never replace an area chosen in the meantime. Never saves.
class HomeOriginResolver {
  HomeOriginResolver({
    required this.requestPosition,
    required this.lookupLocality,
    this.profileTimeout = const Duration(seconds: 20),
    this.positionTimeout = const Duration(seconds: 20),
    this.localityTimeout = const Duration(seconds: 5),
  });

  final Future<LatLng> Function() requestPosition;
  final Future<String?> Function(LatLng position) lookupLocality;
  final Duration profileTimeout;
  final Duration positionTimeout;
  final Duration localityTimeout;

  int _generation = 0;
  HomeOrigin _origin = HomeOrigin.resolving;
  HomeOrigin get origin => _origin;

  /// Changes whenever a location is chosen or requested.
  int get generation => _generation;

  /// Forgets everything and discards pending requests (account change).
  void reset() {
    _generation++;
    _origin = HomeOrigin.resolving;
  }

  void selectArea(MalaysianArea area) => _replace(HomeOrigin.area(area));

  void selectSearchResult(MalaysianArea area) =>
      _replace(HomeOrigin.searchResult(area));

  void selectMapPosition(LatLng position) =>
      _replace(_origin.movedTo(position));

  void _replace(HomeOrigin origin) {
    _generation++;
    _origin = origin;
  }

  /// Resolves the saved location: the saved area, else GPS, else the fallback.
  Future<HomeLocationOutcome> resolveSaved(
    Future<Map<String, dynamic>> Function() loadProfile,
  ) async {
    final token = ++_generation;
    MalaysianArea? area;
    try {
      final profile = await loadProfile().timeout(profileTimeout);
      area = savedHomeLocation(profile).area;
    } catch (_) {
      // Without a readable profile, try the device location.
    }
    if (token != _generation) return HomeLocationOutcome.superseded;
    if (area != null) {
      _origin = HomeOrigin.area(area);
      return HomeLocationOutcome.moved;
    }
    final outcome = await _locate(token);
    if (outcome == HomeLocationOutcome.unavailable) {
      _origin = HomeOrigin.fallback;
    }
    return outcome;
  }

  /// Moves to the device location. The origin is unchanged when unavailable.
  Future<HomeLocationOutcome> useCurrentLocation() => _locate(++_generation);

  Future<HomeLocationOutcome> _locate(int token) async {
    final LatLng position;
    try {
      position = await requestPosition().timeout(positionTimeout);
    } catch (_) {
      return token == _generation
          ? HomeLocationOutcome.unavailable
          : HomeLocationOutcome.superseded;
    }
    if (token != _generation) return HomeLocationOutcome.superseded;

    String? locality;
    try {
      locality = await lookupLocality(position).timeout(localityTimeout);
    } catch (_) {
      // Valid coordinates are kept without a place name. The geocoding plugin
      // has no web implementation, so this always happens in Chrome.
    }
    if (token != _generation) return HomeLocationOutcome.superseded;
    _origin = HomeOrigin.gps(position, locality);
    return HomeLocationOutcome.moved;
  }
}
