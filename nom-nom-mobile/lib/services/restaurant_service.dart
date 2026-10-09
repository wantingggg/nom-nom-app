import 'package:cloud_functions/cloud_functions.dart';
import '../models/restaurant.dart';

class RestaurantServiceException implements Exception {
  const RestaurantServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RestaurantService {
  RestaurantService({FirebaseFunctions? functions})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-southeast1');

  final FirebaseFunctions _functions;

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
      );
    } catch (_) {
      throw const RestaurantServiceException(
        'Unable to load restaurant details. Check your connection.',
      );
    }
  }
}
