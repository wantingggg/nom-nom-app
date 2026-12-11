import 'package:cloud_functions/cloud_functions.dart';
import '../models/restaurant.dart';
import '../models/restaurant_place_suggestion.dart';
import '../widgets/google_photo_attribution.dart' show safePhotoSourceUri;

class RestaurantServiceException implements Exception {
  const RestaurantServiceException(this.message, {this.code});

  final String message;

  /// The callable error code, when the backend returned one.
  final String? code;

  @override
  String toString() => message;
}

class ResolvedRestaurantPhoto {
  const ResolvedRestaurantPhoto({
    required this.url,
    required this.attributions,
    required this.googleMapsUri,
  });

  final String url;
  final List<RestaurantPhotoAttribution> attributions;
  final String googleMapsUri;
}

Future<ResolvedRestaurantPhoto?> resolveRestaurantPhoto({
  required Restaurant restaurant,
  required Future<String?> Function(String photoName) loadUrl,
  required Future<RestaurantDetails> Function(String placeId) loadDetails,
}) async {
  final savedName = restaurant.photoName;
  try {
    final details = await loadDetails(restaurant.id);
    if (details.photos.isNotEmpty) {
      final photo = details.photos.first;
      if (safePhotoSourceUri(photo.googleMapsUri) == null) return null;
      final url = await loadUrl(photo.name);
      if (url != null && url.isNotEmpty) {
        final name = photo.attributionName?.trim();
        return ResolvedRestaurantPhoto(
          url: url,
          googleMapsUri: photo.googleMapsUri!,
          attributions: photo.attributions.isNotEmpty
              ? photo.attributions
              : name == null || name.isEmpty
              ? const []
              : [
                  RestaurantPhotoAttribution(
                    displayName: name,
                    uri: photo.attributionUri,
                  ),
                ],
        );
      }
    }
  } catch (_) {}

  if (savedName == null ||
      savedName.isEmpty ||
      safePhotoSourceUri(restaurant.photoGoogleMapsUri) == null) {
    return null;
  }
  try {
    final url = await loadUrl(savedName);
    if (url == null || url.isEmpty) return null;
    return ResolvedRestaurantPhoto(
      url: url,
      googleMapsUri: restaurant.photoGoogleMapsUri!,
      attributions: restaurant.photoAttributions,
    );
  } catch (_) {
    return null;
  }
}

class RestaurantService {
  RestaurantService({FirebaseFunctions? functions})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-southeast1');

  final FirebaseFunctions _functions;

  Future<List<RestaurantPlaceSuggestion>> autocompleteRestaurants(
    String query,
  ) async {
    final normalized = query.trim();
    if (normalized.length < 2) return const [];
    try {
      final callable = _functions.httpsCallable('restaurantAutocomplete');
      final result = await callable.call<Map<String, dynamic>>({
        'query': normalized,
      });
      final values = result.data['suggestions'];
      if (values is! List) return const [];
      return values
          .whereType<Map>()
          .map(
            (value) => RestaurantPlaceSuggestion.fromMap(
              Map<String, dynamic>.from(value),
            ),
          )
          .where(
            (value) => value.placeId.isNotEmpty && value.displayText.isNotEmpty,
          )
          .toList(growable: false);
    } on FirebaseFunctionsException catch (error) {
      throw RestaurantServiceException(
        error.message ?? 'Unable to load restaurant suggestions.',
      );
    } catch (_) {
      throw const RestaurantServiceException(
        'Unable to load restaurant suggestions. Check your connection.',
      );
    }
  }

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
    try {
      final callable = _functions.httpsCallable('nearbyRestaurants');
      final result = await callable.call<Map<String, dynamic>>({
        'latitude': latitude,
        'longitude': longitude,
        'radiusMeters': radiusMeters,
        'maxResults': maxResults,
        'query': query,
        'cuisineIds': cuisineIds,
        'minimumRating': minimumRating,
        'maxBudget': maxBudget,
        'strictHalal': strictHalal,
      });
      final rawRestaurants = result.data['restaurants'];

      if (rawRestaurants is! List) return const [];

      return rawRestaurants
          .whereType<Map>()
          .map((item) => Restaurant.fromMap(Map<String, dynamic>.from(item)))
          .where((restaurant) => restaurant.id.isNotEmpty)
          .toList(growable: false);
    } on FirebaseFunctionsException catch (error) {
      throw RestaurantServiceException(
        error.message ?? 'Unable to load nearby restaurants.',
      );
    } catch (_) {
      throw const RestaurantServiceException(
        'Unable to load nearby restaurants. Check your connection.',
      );
    }
  }

  Future<String?> getPhotoUrl(String photoName) async {
    try {
      final callable = _functions.httpsCallable('restaurantPhotoUrl');
      final result = await callable.call<Map<String, dynamic>>({
        'photoName': photoName,
      });
      return result.data['photoUrl'] as String?;
    } on FirebaseFunctionsException catch (error) {
      throw RestaurantServiceException(
        error.message ?? 'Unable to load the restaurant photo.',
      );
    } catch (_) {
      throw const RestaurantServiceException(
        'Unable to load the restaurant photo. Check your connection.',
      );
    }
  }

  Future<RestaurantDetails> getDetails(String placeId) async {
    try {
      final callable = _functions.httpsCallable('restaurantDetails');
      final result = await callable.call<Map<String, dynamic>>({
        'placeId': placeId,
      });
      return RestaurantDetails.fromMap(result.data);
    } on FirebaseFunctionsException catch (error) {
      throw RestaurantServiceException(
        error.message ?? 'Unable to load restaurant details.',
        code: error.code,
      );
    } catch (_) {
      throw const RestaurantServiceException(
        'Unable to load restaurant details. Check your connection.',
      );
    }
  }
}
