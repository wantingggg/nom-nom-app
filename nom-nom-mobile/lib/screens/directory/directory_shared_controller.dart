import 'package:flutter/foundation.dart';

import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../models/restaurant.dart';
import '../home/home_preference_policy.dart';

typedef SharedDirectorySearch =
    Future<void> Function(HomeExplicitFilters filters, String query);

/// Shared only by the Map and Directory for the current authentication session.
class DirectorySharedController extends ChangeNotifier {
  DirectorySharedController(this._uid);

  String? _uid;
  int _generation = 0;
  int get sessionVersion => _generation;
  int _request = 0;
  HomeSavedPreferenceValues? savedPreferences;
  HomeExplicitFilters filters = const HomeExplicitFilters();
  RecommendationOrigin? confirmedOrigin;
  RecommendationRequest? request;
  RecommendationResponse? response;
  List<Restaurant> restaurants = const [];
  bool loading = false;
  String? error;
  bool hasResults = false;
  SharedDirectorySearch? search;
  Future<void> Function()? refreshPreferences;
  void Function()? showHome;
  void Function()? showDirectory;

  bool updateSession(String? uid) {
    if (_uid == uid) return false;
    _uid = uid;
    _generation++;
    _request++;
    savedPreferences = null;
    filters = const HomeExplicitFilters();
    confirmedOrigin = null;
    request = null;
    response = null;
    restaurants = const [];
    loading = false;
    error = null;
    hasResults = false;
    notifyListeners();
    return true;
  }

  bool isSession(String? uid) => uid != null && uid == _uid;

  void setPreferences(String? uid, HomeSavedPreferenceValues value) {
    if (!isSession(uid)) return;
    savedPreferences = value;
    notifyListeners();
  }

  int? begin(String? uid, HomeExplicitFilters value) {
    if (!isSession(uid)) return null;
    filters = value;
    loading = true;
    error = null;
    final token = ++_request;
    notifyListeners();
    return token;
  }

  bool complete({
    required String? uid,
    required int token,
    required RecommendationOrigin origin,
    required RecommendationRequest? sourceRequest,
    required RecommendationResponse? sourceResponse,
    required List<Restaurant> results,
  }) {
    if (!isSession(uid) || token != _request) return false;
    confirmedOrigin = origin;
    request = sourceRequest;
    response = sourceResponse;
    restaurants = List.unmodifiable(results);
    loading = false;
    error = null;
    hasResults = true;
    notifyListeners();
    return true;
  }

  void fail(String? uid, int token, String message) {
    if (!isSession(uid) || token != _request) return;
    loading = false;
    error = message;
    notifyListeners();
  }

  /// Drops results from an area that is no longer searched. Filters stay.
  void clearResults(String? uid) {
    if (!isSession(uid)) return;
    request = null;
    response = null;
    restaurants = const [];
    hasResults = false;
    notifyListeners();
  }

  Future<void> apply(
    HomeExplicitFilters value,
    String query,
    String? uid,
  ) async {
    if (!isSession(uid)) return;
    final generation = _generation;
    final callback = search;
    if (callback == null) return;
    await callback(value, query);
    if (generation != _generation) return;
  }
}
