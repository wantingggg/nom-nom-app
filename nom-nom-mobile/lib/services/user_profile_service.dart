import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class UserProfileService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Future<void> saveOnboardingPreferences({
    required double? budgetPerPerson,
    required double? preferredDistanceKm,
  }) async {
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('No signed-in user found.');
    }

    await _firestore.collection('users').doc(user.uid).set({
      'budgetPerPerson': budgetPerPerson,
      'preferredDistanceKm': preferredDistanceKm,
      'onboardingCompleted': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}