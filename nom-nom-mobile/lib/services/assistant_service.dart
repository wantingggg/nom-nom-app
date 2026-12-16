import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../config/feature_flags.dart';
import '../models/assistant_models.dart';

enum AssistantServiceErrorKind {
  featureDisabled,
  unauthenticated,
  invalidRequest,
  notFound,
  conflict,
  timeout,
  unavailable,
  malformedResponse,
  rejected,
  unknown,
}

class AssistantServiceException implements Exception {
  const AssistantServiceException({required this.kind, required this.message});
  final AssistantServiceErrorKind kind;
  final String message;

  /// Whether sending the same message again could work.
  bool get isRetryable => switch (kind) {
    AssistantServiceErrorKind.timeout ||
    AssistantServiceErrorKind.unavailable ||
    AssistantServiceErrorKind.malformedResponse ||
    AssistantServiceErrorKind.unknown => true,
    AssistantServiceErrorKind.featureDisabled ||
    AssistantServiceErrorKind.unauthenticated ||
    AssistantServiceErrorKind.invalidRequest ||
    AssistantServiceErrorKind.notFound ||
    AssistantServiceErrorKind.conflict ||
    AssistantServiceErrorKind.rejected => false,
  };

  @override
  String toString() => message;
}

abstract interface class AssistantCallableClient {
  Future<Object?> call(String functionName, Map<String, dynamic> data);
}

class FirebaseAssistantCallableClient implements AssistantCallableClient {
  FirebaseAssistantCallableClient({FirebaseFunctions? functions})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-southeast1');

  final FirebaseFunctions _functions;

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async {
    final result = await _functions
        .httpsCallable(functionName)
        .call<Map<String, dynamic>>(data);
    return result.data;
  }
}

abstract interface class AssistantAuthState {
  bool get isSignedIn;
}

class FirebaseAssistantAuthState implements AssistantAuthState {
  FirebaseAssistantAuthState({FirebaseAuth? auth})
    : _auth = auth ?? FirebaseAuth.instance;
  final FirebaseAuth _auth;
  @override
  bool get isSignedIn => _auth.currentUser != null;
}

class AssistantService {
  AssistantService({
    AssistantCallableClient? callableClient,
    AssistantAuthState? authState,
    bool? enabled,
  }) : _callableClient = callableClient ?? FirebaseAssistantCallableClient(),
       _authState = authState ?? FirebaseAssistantAuthState(),
       _enabled = enabled ?? FeatureFlags.aiAssistantV1;

  static const callableName = 'assistantTurnV1';
  final AssistantCallableClient _callableClient;
  final AssistantAuthState _authState;
  final bool _enabled;

  Future<AssistantResponse> send(AssistantRequest request) async {
    if (!_enabled) {
      throw const AssistantServiceException(
        kind: AssistantServiceErrorKind.featureDisabled,
        message: 'The AI Assistant is not enabled yet.',
      );
    }
    if (!_authState.isSignedIn) {
      throw const AssistantServiceException(
        kind: AssistantServiceErrorKind.unauthenticated,
        message: 'Please sign in to use the AI Assistant.',
      );
    }
    try {
      final raw = await _callableClient.call(callableName, request.toJson());
      if (raw is! Map) {
        throw const FormatException('Assistant response must be an object.');
      }
      return AssistantResponse.fromJson(Map<String, dynamic>.from(raw));
    } on FirebaseFunctionsException catch (error) {
      throw _firebaseException(error.code);
    } on FormatException {
      throw const AssistantServiceException(
        kind: AssistantServiceErrorKind.malformedResponse,
        message: 'Sorry, I couldn\'t read that reply. Let\'s try again.',
      );
    } on AssistantServiceException {
      rethrow;
    } catch (_) {
      throw const AssistantServiceException(
        kind: AssistantServiceErrorKind.unavailable,
        message:
            'Sorry, I can\'t be reached right now. Please try again in a moment.',
      );
    }
  }

  AssistantServiceException _firebaseException(String code) {
    return switch (code) {
      'unauthenticated' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.unauthenticated,
        message: 'Please sign in to use the AI Assistant.',
      ),
      'invalid-argument' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.invalidRequest,
        message:
            'Sorry, I couldn\'t use that request. Could you try it another way?',
      ),
      'not-found' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.notFound,
        message: 'Sorry, this chat is no longer available.',
      ),
      'aborted' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.conflict,
        message:
            'This chat was updated somewhere else. Please reopen it from your chat '
            'history and try again.',
      ),
      'deadline-exceeded' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.timeout,
        message:
            'Sorry, that took a little longer than expected. Let\'s try again.',
      ),
      'unavailable' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.unavailable,
        message:
            'Sorry, I can\'t be reached right now. Please try again in a moment.',
      ),
      'failed-precondition' ||
      'permission-denied' ||
      'already-exists' ||
      'out-of-range' ||
      'unimplemented' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.rejected,
        message: 'Sorry, I can\'t complete that right now.',
      ),
      _ => const AssistantServiceException(
        kind: AssistantServiceErrorKind.unknown,
        message: 'Sorry, something went wrong on my side. Let\'s try again.',
      ),
    };
  }
}
