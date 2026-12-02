import 'dart:convert';

import '../../models/recommendation_request.dart';
import '../../models/restaurant.dart';
import '../../services/restaurant_service.dart';
import '../home/home_search_coordinator.dart';
import 'directory_recommendation_adapter.dart';

typedef DirectoryLegacyLoader = Future<List<Restaurant>> Function({
  required double latitude,
  required double longitude,
  required double radiusMeters,
  String? query,
  List<String>? cuisineIds,
  double? minimumRating,
  double? maxBudget,
  bool strictHalal,
});

/// Owns the applied search for the Home route and its Directory route.
class DirectoryController {
  DirectoryController({
    required String? Function() currentUid,
    required String? initialUid,
  }) : _currentUid = currentUid,
       _session = HomeAuthSessionGuard(initialUid);

  final String? Function() _currentUid;
  final HomeAuthSessionGuard _session;
  Map<String, dynamic>? _profile;
  RecommendationRequest? _request;
  DirectoryLoadResult? _result;
  Object? _error;
  Future<DirectoryLoadResult?>? _pending;
  String? _key;
  int _revision = 0;

  HomeAuthSessionToken? captureSession() => _session.capture(_currentUid());

  bool isCurrentSession(HomeAuthSessionToken session) =>
      _session.isCurrent(session, _currentUid());

  bool get _signedIn => captureSession() != null;
  Map<String, dynamic>? get savedProfile => _signedIn ? _profile : null;
  RecommendationRequest? get request => _signedIn ? _request : null;
  DirectoryLoadResult? get result => _signedIn ? _result : null;
  Object? get error => _signedIn ? _error : null;
  bool get isLoading => _signedIn && _pending != null;

  void updateSession(String? uid) {
    if (!_session.update(uid)) return;
    _profile = null;
    _request = null;
    invalidateResults();
  }

  void saveProfile(HomeAuthSessionToken session, Map<String, dynamic> profile) {
    if (!isCurrentSession(session)) return;
    final cuisines = profile['cuisinePreferences'];
    final snapshot = Map<String, dynamic>.unmodifiable({
      ...profile,
      if (cuisines is List) 'cuisinePreferences': List.unmodifiable(cuisines),
    });
    bool changed(String field) =>
        jsonEncode(_profile?[field]) != jsonEncode(snapshot[field]);
    if (_profile == null ||
        [
          'cuisinePreferences',
          'budgetPerPerson',
          'preferredDistanceKm',
          'halalRequired',
        ].any(changed)) {
      invalidateResults();
    }
    _profile = snapshot;
  }

  void invalidateResults() {
    _revision++;
    _key = null;
    _pending = null;
    _result = null;
    _error = null;
  }

  Future<DirectoryLoadResult?> load({
    required RecommendationRequest request,
    required bool recommendationEnabled,
    required double legacyRadiusKm,
    required DirectoryLegacyLoader loadLegacy,
    required Future<DirectoryLoadResult> Function(RecommendationRequest)
        loadRecommendations,
  }) {
    final session = captureSession();
    if (session == null) return Future.value();
    final filters = request.directory!;
    final halalRequired =
        filters.halalRequired == true || _profile?['halalRequired'] == true;
    final key = jsonEncode([
      request.toJson(),
      recommendationEnabled,
      if (!recommendationEnabled) ...[legacyRadiusKm, halalRequired],
    ]);
    if (_key == key) {
      if (_pending != null) return _pending!;
      if (_result != null) return Future.value(_result);
    }

    invalidateResults();
    _key = key;
    _request = request;
    final revision = _revision;
    final profileKnown = _profile != null;
    final budget = filters.budget;

    return _pending = Future<DirectoryLoadResult>.sync(() async {
      if (recommendationEnabled) return loadRecommendations(request);
      if (!profileKnown) {
        throw RestaurantServiceException(
          'Unable to load saved preferences. Please try again.',
        );
      }
      return DirectoryLoadResult(
        restaurants: await loadLegacy(
          latitude: request.origin.latitude,
          longitude: request.origin.longitude,
          radiusMeters: legacyRadiusKm * 1000,
          query: request.searchQuery ?? '',
          cuisineIds: filters.cuisineIds ?? const [],
          minimumRating: filters.minimumRating,
          maxBudget: budget is UpToRecommendationBudget ? budget.amountMyr : null,
          strictHalal: halalRequired,
        ),
        recommendations: const {},
      );
    }).then(
      (value) {
        if (revision != _revision || !isCurrentSession(session)) return null;
        _pending = null;
        return _result = value;
      },
      onError: (Object error, StackTrace stack) {
        if (revision != _revision || !isCurrentSession(session)) return null;
        _pending = null;
        _error = error;
        Error.throwWithStackTrace(error, stack);
      },
    );
  }
}
