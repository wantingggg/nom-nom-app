import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';

/// An authentication error with a message that is ready to show in the UI.
class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The outcome of [AuthService.signUp]: the account was created, and the
/// verification email request either was accepted by Firebase or failed.
class SignUpResult {
  const SignUpResult({
    required this.user,
    required this.verificationEmailRequested,
    this.verificationEmailError,
  });

  final User user;
  final bool verificationEmailRequested;
  final String? verificationEmailError;
}

/// Keeps Firebase Authentication calls out of the screen widgets.
class AuthService {
  AuthService({FirebaseAuth? auth}) : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  Stream<User?> authStateChanges() => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  /// Creates the account and asks Firebase to send the verification email.
  ///
  /// Account creation and the email request are reported separately: once the
  /// account exists, a failed email request does not throw (the account
  /// cannot be created twice), it is returned in [SignUpResult] so the app can
  /// offer a resend. A successful request only means Firebase accepted it, not
  /// that the email reached the inbox.
  Future<SignUpResult> signUp({
    required String username,
    required String email,
    required String password,
  }) async {
    final User user;
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final created = credential.user;

      if (created == null) {
        throw const AuthException('Unable to create your account.');
      }

      await created.updateDisplayName(username.trim());
      user = created;
    } on FirebaseAuthException catch (error) {
      throw AuthException(_messageFor(error));
    }

    try {
      await user.sendEmailVerification();
      return SignUpResult(user: user, verificationEmailRequested: true);
    } on FirebaseAuthException catch (error) {
      return SignUpResult(
        user: user,
        verificationEmailRequested: false,
        verificationEmailError: _messageFor(error),
      );
    } catch (_) {
      return SignUpResult(
        user: user,
        verificationEmailRequested: false,
        verificationEmailError: 'Something went wrong. Please try again.',
      );
    }
  }

  Future<User> signIn({required String email, required String password}) async {
    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user;

      if (user == null) {
        throw const AuthException('Unable to sign in. Please try again.');
      }

      return user;
    } on FirebaseAuthException catch (error) {
      throw AuthException(_messageFor(error));
    }
  }

  /// Sends a password reset email. The project has email enumeration
  /// protection, so Firebase normally succeeds for unknown addresses; a
  /// `user-not-found` reply is treated the same way so the app never reveals
  /// whether an account exists.
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (error) {
      if (error.code == 'user-not-found') return;
      throw AuthException(_messageFor(error));
    }
  }

  Future<void> resendEmailVerification() async {
    final user = _auth.currentUser;

    if (user == null) {
      throw const AuthException(
        'Please sign in before requesting verification.',
      );
    }

    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (error) {
      throw AuthException(_messageFor(error));
    }
  }

  Future<void> signOut() => _auth.signOut();

  Future<void> deleteAccount({required String password}) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null) {
      throw const AuthException('Please sign in again to delete your account.');
    }

    try {
      final credential = EmailAuthProvider.credential(
        email: email,
        password: password,
      );
      await user.reauthenticateWithCredential(credential);
      await user.getIdToken(true);
      final functions = FirebaseFunctions.instanceFor(
        region: 'asia-southeast1',
      );
      final result = await functions.httpsCallable('deleteAccountV1').call();
      if (result.data is! Map || result.data['status'] != 'deleted') {
        throw const AuthException(
          'Your account could not be deleted. Please try again.',
        );
      }
      await _auth.signOut();
    } on FirebaseAuthException catch (error) {
      throw AuthException(_messageFor(error));
    } on FirebaseFunctionsException catch (error) {
      throw AuthException(
        error.message ?? 'Your account could not be deleted. Please try again.',
      );
    }
  }

  String _messageFor(FirebaseAuthException error) {
    switch (error.code) {
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'email-already-in-use':
        return 'An account already exists for this email.';
      case 'weak-password':
        return 'Your password is too weak.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'requires-recent-login':
        return 'Please sign in again before deleting your account.';
      case 'operation-not-allowed':
        return 'Email/password sign-in is not enabled in Firebase.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      default:
        return error.message ?? 'Something went wrong. Please try again.';
    }
  }
}
