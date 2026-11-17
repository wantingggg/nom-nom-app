import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

class _Auth implements AssistantAuthState {
  _Auth(this.isSignedIn);
  @override
  final bool isSignedIn;
}

class _Client implements AssistantCallableClient {
  _Client(this.response);
  final Object? response;
  String? functionName;
  Map<String, dynamic>? data;
  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) async {
    this.functionName = functionName;
    this.data = data;
    return response;
  }
}

void main() {
  test('calls assistantTurnV1 in typed service', () async {
    final client = _Client({'status': 'session_created', 'session': _session});
    final service = AssistantService(
      callableClient: client,
      authState: _Auth(true),
      enabled: true,
    );

    final response = await service.send(const AssistantNewChatRequest());
    expect(client.functionName, AssistantService.callableName);
    expect(client.data, {'action': 'new_chat'});
    expect(response.status, AssistantResponseStatus.sessionCreated);
  });

  test('feature flag off prevents callable use', () async {
    final service = AssistantService(
      callableClient: _Client(null),
      authState: _Auth(true),
      enabled: false,
    );
    await expectLater(
      service.send(const AssistantNewChatRequest()),
      throwsA(
        isA<AssistantServiceException>().having(
          (error) => error.kind,
          'kind',
          AssistantServiceErrorKind.featureDisabled,
        ),
      ),
    );
  });

  test('requires authenticated Firebase user', () async {
    final service = AssistantService(
      callableClient: _Client(null),
      authState: _Auth(false),
      enabled: true,
    );
    await expectLater(
      service.send(const AssistantNewChatRequest()),
      throwsA(
        isA<AssistantServiceException>().having(
          (error) => error.kind,
          'kind',
          AssistantServiceErrorKind.unauthenticated,
        ),
      ),
    );
  });
}

const _session = {
  'sessionId': '123e4567-e89b-42d3-a456-426614174000',
  'revision': 0,
  'updatedAt': '2026-11-17T10:00:00.000Z',
  'expiresAt': '2026-12-17T10:00:00.000Z',
};
