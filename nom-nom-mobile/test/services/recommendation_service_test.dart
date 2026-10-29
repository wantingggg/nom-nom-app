import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/services/recommendation_service.dart';

class FakeCallableClient implements RecommendationCallableClient {
  FakeCallableClient({this.response, this.error});

  final Object? response;
  final Object? error;
  int calls = 0;
  String? functionName;
  Map<String, dynamic>? data;

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async {
    calls += 1;
    this.functionName = functionName;
    this.data = data;
    if (error != null) throw error!;
    return response;
  }
}

class FakeAuthState implements RecommendationAuthState {
  FakeAuthState(this.isSignedIn);

  @override
  final bool isSignedIn;
}

const request = RecommendationRequest(
  mode: RecommendationMode.directory,
  origin: RecommendationOrigin(
    source: RecommendationOriginSource.mapPosition,
    latitude: 3,
    longitude: 101,
  ),
);

Map<String, dynamic> emptyResponse() => {
  'status': 'no_eligible_candidates',
  'origin': {'source': 'map_position', 'latitude': 3, 'longitude': 101},
  'mainResults': [],
  'alternatives': [],
  'counts': {
    'received': 0,
    'eligible': 0,
    'main': 0,
    'alternatives': 0,
    'excluded': 0,
  },
  'exclusionReasons': {},
  'retrievalWarnings': [],
  'error': null,
};

void main() {
  test('calls V1 endpoint without sending a uid or saved profile', () async {
    final client = FakeCallableClient(response: emptyResponse());
    final service = RecommendationService(
      callableClient: client,
      authState: FakeAuthState(true),
      enabled: true,
    );

    final response = await service.recommend(request);

    expect(response.mainResults, isEmpty);
    expect(client.functionName, 'recommendRestaurantsV1');
    expect(client.data?.containsKey('uid'), isFalse);
    expect(client.data?.containsKey('profile'), isFalse);
  });

  test('feature flag off prevents the callable from running', () async {
    final client = FakeCallableClient(response: emptyResponse());
    final service = RecommendationService(
      callableClient: client,
      authState: FakeAuthState(true),
      enabled: false,
    );

    await expectLater(
      service.recommend(request),
      throwsA(
        isA<RecommendationServiceException>().having(
          (error) => error.kind,
          'kind',
          RecommendationServiceErrorKind.featureDisabled,
        ),
      ),
    );
    expect(client.calls, 0);
  });

  test('signed-out user is rejected before the callable', () async {
    final client = FakeCallableClient(response: emptyResponse());
    final service = RecommendationService(
      callableClient: client,
      authState: FakeAuthState(false),
      enabled: true,
    );

    await expectLater(
      service.recommend(request),
      throwsA(
        isA<RecommendationServiceException>().having(
          (error) => error.kind,
          'kind',
          RecommendationServiceErrorKind.unauthenticated,
        ),
      ),
    );
    expect(client.calls, 0);
  });

  test('maps callable timeout to a safe service error', () async {
    final client = FakeCallableClient(
      error: FirebaseFunctionsException(
        code: 'deadline-exceeded',
        message: 'internal timeout detail',
      ),
    );
    final service = RecommendationService(
      callableClient: client,
      authState: FakeAuthState(true),
      enabled: true,
    );

    await expectLater(
      service.recommend(request),
      throwsA(
        isA<RecommendationServiceException>()
            .having(
              (error) => error.kind,
              'kind',
              RecommendationServiceErrorKind.timeout,
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('internal timeout detail')),
            ),
      ),
    );
  });

  test('rejects malformed callable responses safely', () async {
    final service = RecommendationService(
      callableClient: FakeCallableClient(response: 'not an object'),
      authState: FakeAuthState(true),
      enabled: true,
    );

    await expectLater(
      service.recommend(request),
      throwsA(
        isA<RecommendationServiceException>().having(
          (error) => error.kind,
          'kind',
          RecommendationServiceErrorKind.malformedResponse,
        ),
      ),
    );
  });
}
