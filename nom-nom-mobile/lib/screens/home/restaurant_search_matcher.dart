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

const _supportedFoodTypes = {
  'restaurant',
  'food',
  'cafe',
  'coffee_shop',
  'bakery',
  'dessert_shop',
  'ice_cream_shop',
  'meal_takeaway',
  'meal_delivery',
};

bool isSupportedFoodRestaurant(Restaurant restaurant) {
  final types = <String>{
    if (restaurant.primaryType != null) restaurant.primaryType!,
    ...restaurant.types,
  };
  return types.any(
    (type) =>
        _supportedFoodTypes.contains(type) || type.endsWith('_restaurant'),
  );
}

bool hasValidRestaurantLocation(Restaurant restaurant) {
  return restaurant.latitude.isFinite &&
      restaurant.longitude.isFinite &&
      restaurant.latitude >= -90 &&
      restaurant.latitude <= 90 &&
      restaurant.longitude >= -180 &&
      restaurant.longitude <= 180 &&
      !(restaurant.latitude == 0 && restaurant.longitude == 0);
}

Restaurant? validateSelectedRestaurant(
  RestaurantPlaceSuggestion suggestion,
  Restaurant restaurant,
) {
  if (restaurant.id != suggestion.placeId ||
      !isSupportedFoodRestaurant(restaurant) ||
      !hasValidRestaurantLocation(restaurant)) {
    return null;
  }
  return restaurant;
}
