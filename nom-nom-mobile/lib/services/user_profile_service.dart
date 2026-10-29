import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/restaurant.dart';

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

  Future<List<Restaurant>> getFavouriteRestaurants() async {
    final profile = await getCurrentUserProfile();
    final rawFavourites = profile['favouriteRestaurants'];
    if (rawFavourites is! List) return const [];

    return rawFavourites
        .whereType<Map>()
        .map((item) => Restaurant.fromMap(Map<String, dynamic>.from(item)))
        .where((restaurant) => restaurant.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> saveFavouriteRestaurant(Restaurant restaurant) async {
    final user = _currentUserOrThrow();
    final reference = _firestore.collection('users').doc(user.uid);

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(reference);
      final rawFavourites = snapshot.data()?['favouriteRestaurants'];
      final favourites = rawFavourites is List
          ? rawFavourites
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList()
          : <Map<String, dynamic>>[];
      favourites.removeWhere((item) => item['id'] == restaurant.id);
      favourites.insert(0, restaurant.toFavouriteMap());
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
      final favourites = rawFavourites is List
          ? rawFavourites
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList()
          : <Map<String, dynamic>>[];
      favourites.removeWhere((item) => item['id'] == restaurantId);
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
