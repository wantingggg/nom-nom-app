import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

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
