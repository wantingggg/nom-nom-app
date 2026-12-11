import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/restaurant.dart';
import 'restaurant_service.dart';

/// Valid saved Place IDs in stored order. Legacy entries with extra
/// restaurant fields stay readable; malformed entries and repeat IDs are
/// ignored (the first occurrence keeps its position).
List<String> favouritePlaceIds(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return raw
      .whereType<Map>()
      .map((item) => item['id'])
      .whereType<String>()
      .where((id) => isValidFavouritePlaceId(id) && seen.add(id))
      .toList();
}

/// A Place ID worth storing: not empty or whitespace-only. Valid IDs are
/// otherwise used exactly as supplied.
bool isValidFavouritePlaceId(String id) => id.trim().isNotEmpty;

Map<String, dynamic> favouriteIdEntry(String id) => {'id': id};

/// The stored favourites rewritten as ID-only entries.
List<Map<String, dynamic>> normalizedFavourites(Object? raw) =>
    favouritePlaceIds(raw).map(favouriteIdEntry).toList();

/// ID-only favourites with [id] moved to (or added at) the front.
/// Throws [ArgumentError] for an empty or whitespace-only [id].
List<Map<String, dynamic>> favouritesWithAdded(Object? raw, String id) {
  if (!isValidFavouritePlaceId(id)) {
    throw ArgumentError.value(id, 'id', 'A favourite needs a Place ID.');
  }
  return [
    favouriteIdEntry(id),
    ...normalizedFavourites(raw).where((item) => item['id'] != id),
  ];
}

/// ID-only favourites without [id].
List<Map<String, dynamic>> favouritesWithRemoved(Object? raw, String id) =>
    normalizedFavourites(raw).where((item) => item['id'] != id).toList();

class FavouriteLookup {
  const FavouriteLookup({required this.id, this.restaurant});
  final String id;
  final Restaurant? restaurant;
}

Future<List<FavouriteLookup>> resolveFavouriteRestaurants(
  Object? raw,
  Future<Restaurant> Function(String id) load,
) => Future.wait(
  favouritePlaceIds(raw).map((id) async {
    try {
      final restaurant = await load(id);
      return FavouriteLookup(
        id: id,
        restaurant: restaurant.id == id ? restaurant : null,
      );
    } catch (_) {
      return FavouriteLookup(id: id);
    }
  }),
);

class UserProfileService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Future<void> saveOnboardingPreferences({
    required double? budgetPerPerson,
    required double? preferredDistanceKm,
  }) async {
    final user = _currentUserOrThrow();

    await _firestore.collection('users').doc(user.uid).set({
      'budgetPerPerson': budgetPerPerson,
      'preferredDistanceKm': preferredDistanceKm,
      'onboardingCompleted': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> saveFoodPreferences({
    required bool halalRequired,
    required List<String> cuisinePreferences,
    required List<String> dietaryPreferences,
  }) async {
    final user = _currentUserOrThrow();

    await _firestore.collection('users').doc(user.uid).set({
      'halalRequired': halalRequired,
      'cuisinePreferences': cuisinePreferences,
      'dietaryPreferences': dietaryPreferences,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<Map<String, dynamic>> getCurrentUserProfile() async {
    final user = _currentUserOrThrow();

    final snapshot = await _firestore.collection('users').doc(user.uid).get();

    return snapshot.data() ?? {};
  }

  Future<bool> hasCompletedOnboarding() async {
    final profile = await getCurrentUserProfile();
    return profile['onboardingCompleted'] == true;
  }

  Future<List<String>> getFavouriteIds() async {
    final profile = await getCurrentUserProfile();
    return favouritePlaceIds(profile['favouriteRestaurants']);
  }

  Future<List<FavouriteLookup>> getFavouriteRestaurants() async {
    final profile = await getCurrentUserProfile();
    final rawFavourites = profile['favouriteRestaurants'];
    final places = RestaurantService();
    return resolveFavouriteRestaurants(rawFavourites, (id) async {
      final restaurant = (await places.getDetails(id)).restaurant;
      if (restaurant.id != id) {
        throw const RestaurantServiceException(
          'Restaurant details did not match the saved place.',
        );
      }
      return restaurant;
    });
  }

  Future<void> saveFavouriteRestaurant(Restaurant restaurant) async {
    if (!isValidFavouritePlaceId(restaurant.id)) {
      throw ArgumentError.value(
        restaurant.id,
        'restaurant.id',
        'A favourite needs a Place ID.',
      );
    }
    final user = _currentUserOrThrow();
    final reference = _firestore.collection('users').doc(user.uid);

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(reference);
      final rawFavourites = snapshot.data()?['favouriteRestaurants'];
      final favourites = favouritesWithAdded(rawFavourites, restaurant.id);
      transaction.set(reference, {
        'favouriteRestaurants': favourites,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }

  Future<void> removeFavouriteRestaurant(String restaurantId) async {
    final user = _currentUserOrThrow();
    final reference = _firestore.collection('users').doc(user.uid);

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(reference);
      final rawFavourites = snapshot.data()?['favouriteRestaurants'];
      final favourites = favouritesWithRemoved(rawFavourites, restaurantId);
      transaction.set(reference, {
        'favouriteRestaurants': favourites,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }

  Future<void> saveBudgetAndDistancePreferences({
    required double budgetPerPerson,
    required double preferredDistanceKm,
  }) async {
    final user = _currentUserOrThrow();

    await _firestore.collection('users').doc(user.uid).set({
      'budgetPerPerson': budgetPerPerson,
      'preferredDistanceKm': preferredDistanceKm,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> saveLocationPreferences({
    required bool useCurrentLocation,
    String? baseArea,
    GeoPoint? currentLocation,
  }) async {
    final user = _currentUserOrThrow();

    await _firestore.collection('users').doc(user.uid).set({
      'useCurrentLocation': useCurrentLocation,
      'baseArea': useCurrentLocation ? null : baseArea,
      'currentLocation': useCurrentLocation ? currentLocation : null,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> saveSelectedArea(String area) async {
    final user = _currentUserOrThrow();

    await _firestore.collection('users').doc(user.uid).set({
      'selectedArea': area,
      'baseArea': area,
      'useCurrentLocation': false,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  User _currentUserOrThrow() {
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('No signed-in user found.');
    }

    return user;
  }
}
