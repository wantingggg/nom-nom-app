import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _QueueClient implements AssistantCallableClient {
  final responses = <Object?>[];
  final requests = <Map<String, dynamic>>[];
  Completer<Object?>? pending;

  @override
  Future<Object?> call(String functionName, Map<String, dynamic> data) {
    requests.add(data);
    if (pending case final pending?) return pending.future;
    return Future.value(responses.removeAt(0));
  }
}

void main() {
  test('resume preserves reconstructed explanations in message order', () async {
    final client = _QueueClient()..responses.add({
      'status': 'session_loaded', 'session': _session(2),
      'recommendationRefreshRequired': true,
      'messages': [
        {'role': 'user', 'text': 'Tell me more about the first restaurant.',
          'createdAt': '2026-11-17T10:00:00.000Z'},
        {'role': 'assistant', 'text': 'Current details', 'responseKind': 'explanation',
          'createdAt': '2026-11-17T10:00:01.000Z',
          'explanation': {'kind': 'restaurant', 'title': 'Current details',
            'placeId': 'place-one', 'points': ['It serves Japanese food.']}},
        {'role': 'assistant', 'text': 'Earlier explanation unavailable.',
          'responseKind': 'explanation', 'createdAt': '2026-11-17T10:00:02.000Z'},
      ],
    });
    final controller = AssistantController(_service(client));
    await controller.resume('123e4567-e89b-42d3-a456-426614174000');
    expect(controller.entries, hasLength(3));
    expect(controller.entries[1].explanation?.placeId, 'place-one');
    expect(controller.entries[1].explanation?.points, ['It serves Japanese food.']);
    expect(controller.entries[2].text, 'Earlier explanation unavailable.');
    expect(controller.entries[2].explanation, isNull);
  });
  test('null migrated recommendation does not restore a card', () async {
    final client = _QueueClient()
      ..responses.add({
        'status': 'session_loaded',
        'session': _session(2),
        'messages': [
          {
            'role': 'assistant',
            'text': 'Restaurant recommendations are ready.',
            'createdAt': '2026-11-17T10:00:00.000Z',
            'responseKind': 'recommendation',
          },
        ],
        'lastRecommendation': null,
      });
    final controller = AssistantController(_service(client));
    await controller.resume('123e4567-e89b-42d3-a456-426614174000');
    expect(controller.entries.single.recommendation, isNull);
    expect(controller.recommendationRefreshRequired, isFalse);
  });
  test('reference-only resume cannot expose a stale official card', () async {
    final client = _QueueClient()
      ..responses.add({
        'status': 'session_loaded',
        'session': _session(2),
        'messages': [
          {
            'role': 'assistant',
            'text': 'Restaurant recommendations are ready.',
            'createdAt': '2026-11-17T10:00:00.000Z',
            'responseKind': 'recommendation',
          },
        ],
        'lastRecommendation': null,
        'recommendationRefreshRequired': true,
      });
    final controller = AssistantController(_service(client));
    await controller.resume('123e4567-e89b-42d3-a456-426614174000');
    expect(controller.recommendationRefreshRequired, isTrue);
    expect(controller.entries.single.recommendation, isNull);
    expect(client.requests, hasLength(1));
  });
  test(
    'older controller hides returned stale cards when refresh is required',
    () async {
      final client = _QueueClient()
        ..responses.add({
          'status': 'session_loaded',
          'session': _session(2),
          'messages': [
            {
              'role': 'assistant',
              'text': 'Restaurant recommendations are ready.',
              'createdAt': '2026-11-17T10:00:00.000Z',
              'responseKind': 'recommendation',
            },
          ],
          'lastRecommendation': {
            'status': 'ranked',
            'origin': {'source': 'gps', 'latitude': 3.0, 'longitude': 101.0},
            'mainResults': [
              {
                'restaurant': {
                  'placeId': 'place-1',
                  'name': 'Test',
                  'latitude': 3.0,
                  'longitude': 101.0,
                },
                'halalStatus': 'officially_verified',
                'budgetGroup': 'main',
                'displayPosition': 1,
              'cuisineEvidence': <Object>[],
              'priceAssessments': <Object>[],
              'explanations': <Object>[],
              },
            ],
            'alternatives': <Object>[],
            'counts': {
              'received': 1,
              'eligible': 1,
              'main': 1,
              'alternatives': 0,
              'excluded': 0,
            },
            'exclusionReasons': <String, int>{},
            'retrievalWarnings': <String>[],
          },
          'recommendationRefreshRequired': true,
        });
      final controller = AssistantController(_service(client));
      await controller.resume('123e4567-e89b-42d3-a456-426614174000');
      expect(controller.entries.single.recommendation, isNull);
    },
  );
  test('resuming a stale session requires a fresh recommendation', () async {
    final client = _QueueClient()
      ..responses.addAll([
        {
          'status': 'session_loaded',
          'session': _session(2),
          'messages': <Object>[],
          'recommendationRefreshRequired': true,
        },
        {
          'status': 'clarification',
          'session': _session(3),
          'question': 'Where?',
        },
        {'status': 'session_created', 'session': _session(0)},
        {'status': 'session_list', 'sessions': <Object>[]},
      ]);
    final controller = AssistantController(_service(client));
    await controller.resume('123e4567-e89b-42d3-a456-426614174000');
    expect(controller.recommendationRefreshRequired, isTrue);
    await controller.sendMessage('Please refresh my recommendations.');
    expect(controller.recommendationRefreshRequired, isTrue);
    await controller.newChat();
    expect(controller.recommendationRefreshRequired, isFalse);
  });
  test('initializes by resuming most recent session', () async {
    final client = _QueueClient()
      ..responses.addAll([
        {
          'status': 'session_list',
          'sessions': [_session(2)],
        },
        {
          'status': 'session_loaded',
          'session': _session(2),
          'messages': [
            {
              'role': 'user',
              'text': 'Japanese food',
              'createdAt': '2026-11-17T10:00:00.000Z',
              'responseKind': null,
            },
          ],
          'lastRecommendation': null,
        },
      ]);
    final controller = AssistantController(_service(client));
    await controller.initialize();
    expect(controller.session!.revision, 2);
    expect(controller.entries.single.text, 'Japanese food');
  });

  test('uses and updates session revision for follow-up turn', () async {
    final client = _QueueClient()
      ..responses.addAll([
        {'status': 'session_list', 'sessions': <Object>[]},
        {'status': 'session_created', 'session': _session(0)},
        {
          'status': 'session_list',
          'sessions': [_session(0)],
        },
        {
          'status': 'clarification',
          'session': _session(1),
          'question': 'Which location should I search around?',
          'issues': <Object>[],
        },
      ]);
    final controller = AssistantController(_service(client));
    await controller.initialize();
    await controller.sendMessage('Japanese food');
    expect(client.requests.last['expectedRevision'], 0);
    expect(controller.session!.revision, 1);
    expect(controller.entries.last.text, contains('location'));
  });

  test('prevents duplicate sends while request is pending', () async {
    final client = _QueueClient()
      ..responses.addAll([
        {'status': 'session_list', 'sessions': <Object>[]},
        {'status': 'session_created', 'session': _session(0)},
        {
          'status': 'session_list',
          'sessions': [_session(0)],
        },
      ]);
    final controller = AssistantController(_service(client));
    await controller.initialize();
    client.pending = Completer<Object?>();
    final first = controller.sendMessage('Sushi');
    expect(await controller.sendMessage('Ramen'), isFalse);
    client.pending!.complete({
      'status': 'controlled_error',
      'session': _session(1),
      'error': {'code': 'test', 'message': 'Try again.'},
    });
    await first;
    expect(
      client.requests.where((request) => request['action'] == 'turn'),
      hasLength(1),
    );
  });
}

AssistantService _service(_QueueClient client) =>
    AssistantService(callableClient: client, authState: _Auth(), enabled: true);

Map<String, dynamic> _session(int revision) => {
  'sessionId': '123e4567-e89b-42d3-a456-426614174000',
  'revision': revision,
  'updatedAt': '2026-11-17T10:00:00.000Z',
  'expiresAt': '2026-12-17T10:00:00.000Z',
};
