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
  unknown,
}

class AssistantServiceException implements Exception {
  const AssistantServiceException({required this.kind, required this.message});
  final AssistantServiceErrorKind kind;
  final String message;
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
        message: 'The assistant response could not be read.',
      );
    } on AssistantServiceException {
      rethrow;
    } catch (_) {
      throw const AssistantServiceException(
        kind: AssistantServiceErrorKind.unavailable,
        message: 'Nom Nom AI is temporarily unavailable. Please try again.',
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
        message: 'That request could not be understood safely.',
      ),
      'not-found' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.notFound,
        message: 'This chat is no longer available.',
      ),
      'aborted' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.conflict,
        message: 'This chat changed elsewhere. Refresh and try again.',
      ),
      'deadline-exceeded' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.timeout,
        message: 'Nom Nom took too long to reply. Please try again.',
      ),
      'unavailable' => const AssistantServiceException(
        kind: AssistantServiceErrorKind.unavailable,
        message: 'Nom Nom AI is temporarily unavailable. Please try again.',
      ),
      _ => const AssistantServiceException(
        kind: AssistantServiceErrorKind.unknown,
        message: 'Nom Nom could not complete this message. Please try again.',
      ),
    };
  }
}