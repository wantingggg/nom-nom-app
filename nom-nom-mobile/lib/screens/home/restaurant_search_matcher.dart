import '../../models/restaurant.dart';
import '../../models/restaurant_place_suggestion.dart';

String _normalizedRestaurantName(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

Restaurant? findExactRestaurantNameMatch(
  Iterable<Restaurant> restaurants,
  String query,
) {
  final normalizedQuery = _normalizedRestaurantName(query);
  if (normalizedQuery.isEmpty) return null;

  for (final restaurant in restaurants) {
    if (_normalizedRestaurantName(restaurant.name) == normalizedQuery) {
      return restaurant;
    }
  }
  return null;
}

class RestaurantSuggestionCycle {
  String _query = '';
  List<RestaurantPlaceSuggestion> _suggestions = const [];
  int _nextIndex = 0;

  void update(String query, List<RestaurantPlaceSuggestion> suggestions) {
    final normalizedQuery = _normalizedRestaurantName(query);
    final sameResults =
        normalizedQuery == _query &&
        suggestions.length == _suggestions.length &&
        suggestions.indexed.every(
          (entry) => entry.$2.placeId == _suggestions[entry.$1].placeId,
        );
    if (sameResults) return;

    _query = normalizedQuery;
    _suggestions = List.unmodifiable(suggestions);
    _nextIndex = 0;
  }

  RestaurantPlaceSuggestion? next(String query) {
    if (_normalizedRestaurantName(query) != _query || _suggestions.isEmpty) {
      return null;
    }
    final suggestion = _suggestions[_nextIndex % _suggestions.length];
    _nextIndex = (_nextIndex + 1) % _suggestions.length;
    return suggestion;
  }

  void clear() {
    _query = '';
    _suggestions = const [];
    _nextIndex = 0;
  }
}
