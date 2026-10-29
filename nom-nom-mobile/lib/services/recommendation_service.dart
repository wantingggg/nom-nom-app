import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../config/feature_flags.dart';
import '../models/recommendation_request.dart';
import '../models/recommendation_response.dart';

enum RecommendationServiceErrorKind {
  featureDisabled,
  unauthenticated,
  invalidRequest,
  savedPreferencesInvalid,
  timeout,
  rateLimited,
  unavailable,
  malformedResponse,
  unknown,
}

class RecommendationServiceException implements Exception {
  const RecommendationServiceException({
    required this.kind,
    required this.message,
  });

  final RecommendationServiceErrorKind kind;
  final String message;

  @override
  String toString() => message;
}

abstract interface class RecommendationCallableClient {
  Future<Object?> call(String functionName, Map<String, dynamic> data);
}

class FirebaseRecommendationCallableClient
    implements RecommendationCallableClient {
  FirebaseRecommendationCallableClient({FirebaseFunctions? functions})
    : _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'asia-southeast1');

  final FirebaseFunctions _functions;

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async {
    final callable = _functions.httpsCallable(functionName);
    final result = await callable.call<Map<String, dynamic>>(data);
    return result.data;
  }
}

abstract interface class RecommendationAuthState {
  bool get isSignedIn;
}

class FirebaseRecommendationAuthState implements RecommendationAuthState {
  FirebaseRecommendationAuthState({FirebaseAuth? auth})
    : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  @override
  bool get isSignedIn => _auth.currentUser != null;
}

class RecommendationService {
  RecommendationService({
    RecommendationCallableClient? callableClient,
    RecommendationAuthState? authState,
    bool? enabled,
  }) : _callableClient =
           callableClient ?? FirebaseRecommendationCallableClient(),
       _authState = authState ?? FirebaseRecommendationAuthState(),
       _enabled = enabled ?? FeatureFlags.recommendationPipelineV1;

  static const callableName = 'recommendRestaurantsV1';

  final RecommendationCallableClient _callableClient;
  final RecommendationAuthState _authState;
  final bool _enabled;

  Future<RecommendationResponse> recommend(
    RecommendationRequest request,
  ) async {
    if (!_enabled) {
      throw const RecommendationServiceException(
        kind: RecommendationServiceErrorKind.featureDisabled,
        message: 'The new recommendation service is not enabled yet.',
      );
    }
    if (!_authState.isSignedIn) {
      throw const RecommendationServiceException(
        kind: RecommendationServiceErrorKind.unauthenticated,
        message: 'Please sign in before requesting recommendations.',
      );
    }

    try {
      final raw = await _callableClient.call(callableName, request.toJson());
      if (raw is! Map) {
        throw const FormatException('Callable response must be an object.');
      }
      return RecommendationResponse.fromJson(Map<String, dynamic>.from(raw));
    } on FirebaseFunctionsException catch (error) {
      throw _fromFirebaseError(error);
    } on FormatException catch (_) {
      throw const RecommendationServiceException(
        kind: RecommendationServiceErrorKind.malformedResponse,
        message: 'The recommendation response could not be read.',
      );
    } on RecommendationServiceException {
      rethrow;
    } catch (_) {
      throw const RecommendationServiceException(
        kind: RecommendationServiceErrorKind.unavailable,
        message: 'Recommendations are unavailable. Please try again.',
      );
    }
  }

  RecommendationServiceException _fromFirebaseError(
    FirebaseFunctionsException error,
  ) {
    final kind = switch (error.code) {
      'unauthenticated' => RecommendationServiceErrorKind.unauthenticated,
      'invalid-argument' => RecommendationServiceErrorKind.invalidRequest,
      'failed-precondition' =>
        RecommendationServiceErrorKind.savedPreferencesInvalid,
      'deadline-exceeded' => RecommendationServiceErrorKind.timeout,
      'resource-exhausted' => RecommendationServiceErrorKind.rateLimited,
      'unavailable' => RecommendationServiceErrorKind.unavailable,
      _ => RecommendationServiceErrorKind.unknown,
    };
    final message = switch (kind) {
      RecommendationServiceErrorKind.unauthenticated =>
        'Please sign in before requesting recommendations.',
      RecommendationServiceErrorKind.invalidRequest =>
        'The recommendation request is not valid.',
      RecommendationServiceErrorKind.savedPreferencesInvalid =>
        'Your saved preferences need to be updated.',
      RecommendationServiceErrorKind.timeout =>
        'The recommendation request took too long. Please try again.',
      RecommendationServiceErrorKind.rateLimited =>
        'Too many recommendation requests. Please try again shortly.',
      RecommendationServiceErrorKind.unavailable =>
        'Recommendations are temporarily unavailable.',
      _ => 'Recommendations could not be prepared. Please try again.',
    };
    return RecommendationServiceException(kind: kind, message: message);
  }
}
