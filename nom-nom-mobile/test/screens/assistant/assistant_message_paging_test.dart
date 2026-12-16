import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

import 'assistant_paging_fixtures.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

AssistantController _controller(PendingClient client) => AssistantController(
  AssistantService(callableClient: client, authState: _Auth(), enabled: true),
);

/// Opens chat [id] whose newest page covers turns [from]..[to].
Future<AssistantController> _opened(
  PendingClient client, {
  String id = sessionA,
  int from = 16,
  int to = 25,
  int? older = 16,
}) async {
  final controller = _controller(client);
  final opening = controller.resume(id);
  client.complete(page(id, revision: to, from: from, to: to, older: older));
  await opening;
  return controller;
}

List<String> _texts(AssistantController controller) =>
    controller.entries.map((entry) => entry.text).toList();

void main() {
  test('opening a chat requests only the newest page', () async {
    final client = PendingClient();
    final controller = await _opened(client);
    expect(client.requests.single, {
      'action': 'load_messages_page',
      'sessionId': sessionA,
    });
    expect(controller.entries.map((entry) => (entry.turn, entry.turnPart)), [
      for (var turn = 16; turn <= 25; turn++) ...[(turn, 0), (turn, 1)],
    ]);
    expect(controller.entries.first.id, 'm16-0');
    expect(
      controller.entries.first.orderSource,
      AssistantMessageOrderSource.sequenced,
    );
    expect(controller.olderMessagesCursor, 16);
    expect(controller.historyIncomplete, isNull);
  });

  test(
    'older pages prepend in chronological order until the cursor ends',
    () async {
      final client = PendingClient();
      final controller = await _opened(client);

      final second = controller.loadOlderMessages();
      expect(controller.isLoadingOlderMessages, isTrue);
      client.complete(page(sessionA, revision: 25, from: 6, to: 15, older: 6));
      expect(await second, AssistantOlderMessagesResult.loaded);

      final third = controller.loadOlderMessages();
      client.complete(page(sessionA, revision: 25, from: 1, to: 5));
      expect(await third, AssistantOlderMessagesResult.loaded);

      expect(client.requests.skip(1).map((request) => request['beforeTurn']), [
        16,
        6,
      ]);
      expect(_texts(controller), [
        for (var turn = 1; turn <= 25; turn++) ...['user $turn', 'reply $turn'],
      ]);
      expect(
        controller.entries.map((entry) => entry.id).toSet(),
        hasLength(50),
      );
      expect(controller.olderMessagesCursor, isNull);
      expect(controller.isLoadingOlderMessages, isFalse);
      expect(
        await controller.loadOlderMessages(),
        AssistantOlderMessagesResult.discarded,
      );
      expect(client.requests, hasLength(3));
    },
  );

  test('overlapping page requests are not sent twice', () async {
    final client = PendingClient();
    final controller = await _opened(client);
    final first = controller.loadOlderMessages();
    expect(
      await controller.loadOlderMessages(),
      AssistantOlderMessagesResult.discarded,
    );
    expect(client.requests, hasLength(2));
    client.complete(page(sessionA, revision: 25, from: 6, to: 15, older: 6));
    expect(await first, AssistantOlderMessagesResult.loaded);
  });

  test('messages already shown are never duplicated', () async {
    final client = PendingClient();
    final controller = await _opened(client);
    final request = controller.loadOlderMessages();
    final repeated = page(sessionA, revision: 25, from: 6, to: 15, older: 6);
    // The server repeats an identity that is already on screen.
    ((repeated['messages'] as List).last as Map)['messageId'] = 'm16-0';
    client.complete(repeated);
    await request;
    final ids = controller.entries.map((entry) => entry.id).toList();
    expect(ids.toSet().length, ids.length);
    expect(ids.where((id) => id == 'm16-0'), hasLength(1));
  });

  test(
    'a page that would leave a gap is rejected without losing messages',
    () async {
      final client = PendingClient();
      final controller = await _opened(client);
      final before = _texts(controller);
      final request = controller.loadOlderMessages();
      client.complete(page(sessionA, revision: 25, from: 4, to: 13, older: 4));
      expect(await request, AssistantOlderMessagesResult.failed);
      expect(_texts(controller), before);
      expect(controller.olderMessagesCursor, 16);
      expect(controller.olderMessagesError, isNotNull);
    },
  );

  test(
    'a failed page keeps loaded messages and the cursor for retry',
    () async {
      final client = PendingClient();
      final controller = await _opened(client);
      final before = _texts(controller);
      final failed = controller.loadOlderMessages();
      client.fail(
        FirebaseFunctionsException(code: 'unavailable', message: 'down'),
      );
      expect(await failed, AssistantOlderMessagesResult.failed);
      expect(_texts(controller), before);
      expect(controller.olderMessagesCursor, 16);
      expect(
        controller.olderMessagesError,
        "Sorry, I can't be reached right now. Please try again in a moment.",
      );
      expect(controller.isLoadingOlderMessages, isFalse);

      final retry = controller.loadOlderMessages();
      expect(controller.olderMessagesError, isNull);
      client.complete(page(sessionA, revision: 25, from: 6, to: 15, older: 6));
      expect(await retry, AssistantOlderMessagesResult.loaded);
      expect(client.requests.last['beforeTurn'], 16);
      expect(controller.entries, hasLength(40));
    },
  );

  test(
    'a message sent while an older page loads is kept after the page arrives',
    () async {
      final client = PendingClient();
      final controller = await _opened(client);
      final older = controller.loadOlderMessages();
      final sent = controller.sendMessage('something nearby');
      expect(client.requests.last['expectedRevision'], 25);
      client.completeAt(2, {
        'status': 'clarification',
        'session': sessionJson(sessionA, 26),
        'question': 'Which area?',
      });
      expect(await sent, isTrue);
      // The older page reports the revision it saw; it must not roll back.
      client.completeAt(
        1,
        page(sessionA, revision: 25, from: 6, to: 15, older: 6),
      );
      expect(await older, AssistantOlderMessagesResult.loaded);
      expect(controller.session?.revision, 26);
      expect(controller.olderMessagesCursor, 6);
      final texts = _texts(controller);
      expect(texts.first, 'user 6');
      expect(texts.sublist(texts.length - 2), [
        'something nearby',
        'Which area?',
      ]);
      expect(texts.indexOf('user 15'), lessThan(texts.indexOf('user 16')));
    },
  );

  test('incomplete and over-limit history are explicit', () async {
    final client = PendingClient();
    final incomplete = _controller(client);
    final opening = incomplete.resume(sessionA);
    client.complete(
      page(
        sessionA,
        revision: 12,
        from: 9,
        to: 12,
        incomplete: 'invalid_records',
      ),
    );
    await opening;
    expect(
      incomplete.historyIncomplete,
      AssistantHistoryIncomplete.invalidRecords,
    );
    expect(incomplete.olderMessagesCursor, isNull);
    expect(incomplete.entries, hasLength(8));

    final limited = _controller(client);
    final limitedOpening = limited.resume(sessionA);
    client.complete({
      'status': 'message_page',
      'session': sessionJson(sessionA, 51),
      'messages': <Object>[],
      'olderCursor': null,
      'historyIncomplete': 'legacy_limit_exceeded',
    });
    await limitedOpening;
    expect(
      limited.historyIncomplete,
      AssistantHistoryIncomplete.legacyLimitExceeded,
    );
    expect(limited.entries, isEmpty);
  });

  test('legacy pages keep their recovered order source', () async {
    final client = PendingClient();
    final controller = await _opened(client, from: 3, to: 5, older: 3);
    final request = controller.loadOlderMessages();
    client.complete(
      page(sessionA, revision: 5, from: 1, to: 2, source: 'legacy_timestamp'),
    );
    await request;
    expect(
      controller.entries.take(4).map((entry) => entry.orderSource).toSet(),
      {AssistantMessageOrderSource.legacyTimestamp},
    );
    expect(controller.olderMessagesCursor, isNull);
  });

  group('stale older-page responses are discarded', () {
    Future<void> expectDiscarded(
      Future<void> Function(AssistantController, PendingClient) interrupt,
      void Function(AssistantController) verify,
    ) async {
      final client = PendingClient();
      final controller = await _opened(client);
      final older = controller.loadOlderMessages();
      await interrupt(controller, client);
      client.completeAt(
        1,
        page(sessionA, revision: 25, from: 6, to: 15, older: 6),
      );
      expect(await older, AssistantOlderMessagesResult.discarded);
      expect(_texts(controller), isNot(contains('user 6')));
      verify(controller);
    }

    test('after switching conversation', () async {
      await expectDiscarded(
        (controller, client) async {
          final switching = controller.resume(sessionB);
          client.completeAt(
            2,
            page(sessionB, revision: 2, from: 1, to: 2, prefix: 'b'),
          );
          await switching;
        },
        (controller) {
          expect(controller.session?.sessionId, sessionB);
          expect(controller.olderMessagesCursor, isNull);
          expect(controller.isLoadingOlderMessages, isFalse);
        },
      );
    });

    test('after reopening the same conversation', () async {
      await expectDiscarded((controller, client) async {
        final reopening = controller.resume(sessionA);
        client.completeAt(
          2,
          page(sessionA, revision: 25, from: 16, to: 25, older: 16),
        );
        await reopening;
      }, (controller) => expect(controller.entries, hasLength(20)));
    });

    test('after creating a chat', () async {
      await expectDiscarded(
        (controller, client) async {
          final creating = controller.newChat();
          client.completeAt(2, {
            'status': 'session_created',
            'session': sessionJson(sessionB, 0),
          });
          await Future<void>.delayed(Duration.zero);
          client.completeAt(3, {
            'status': 'session_page',
            'sessions': [sessionJson(sessionB, 0)],
            'nextCursor': null,
          });
          await creating;
        },
        (controller) {
          expect(controller.session?.sessionId, sessionB);
          expect(controller.entries, isEmpty);
        },
      );
    });

    test('after deleting the open conversation', () async {
      await expectDiscarded((controller, client) async {
        final deleting = controller.deleteChat(sessionA);
        client.completeAt(2, {
          'status': 'session_deleted',
          'sessionId': sessionA,
        });
        await Future<void>.delayed(Duration.zero);
        client.completeAt(3, {
          'status': 'session_page',
          'sessions': [sessionJson(sessionB, 2)],
          'nextCursor': null,
        });
        await Future<void>.delayed(Duration.zero);
        client.completeAt(
          4,
          page(sessionB, revision: 2, from: 1, to: 2, prefix: 'b'),
        );
        await deleting;
      }, (controller) => expect(controller.session?.sessionId, sessionB));
    });

    test('after logout or an account change', () async {
      await expectDiscarded(
        (controller, _) async {
          controller.invalidate();
        },
        (controller) {
          expect(controller.entries, isEmpty);
          expect(controller.session, isNull);
          expect(controller.olderMessagesCursor, isNull);
        },
      );
    });
  });

  test('a failed delete keeps the open chat and its cursor', () async {
    final client = PendingClient();
    final controller = await _opened(client);
    final deleting = controller.deleteChat(sessionA);
    client.fail(FirebaseFunctionsException(code: 'unavailable', message: 'x'));
    await expectLater(deleting, throwsA(isA<AssistantServiceException>()));
    expect(controller.session?.sessionId, sessionA);
    expect(controller.olderMessagesCursor, 16);
    expect(controller.entries, hasLength(20));
  });

  group('recommendation provenance', () {
    test('only the exact verified message is marked current', () async {
      final client = PendingClient();
      final controller = _controller(client);
      final opening = controller.resume(sessionA);
      client.complete(
        page(
          sessionA,
          revision: 5,
          from: 1,
          to: 5,
          recommendationTurns: {2, 4},
          currentTurn: 4,
        )..['recommendationRefreshRequired'] = true,
      );
      await opening;
      expect(
        controller.entries
            .where((entry) => entry.isCurrentRecommendation)
            .map((entry) => entry.id),
        ['m4-1'],
      );
      // Restored history never carries a card or Select for Group provenance.
      expect(
        controller.entries.every(
          (entry) =>
              entry.recommendation == null &&
              entry.recommendationSessionId == null,
        ),
        isTrue,
      );
    });

    test('the marker on a user message is rejected as malformed', () async {
      final client = PendingClient();
      final controller = _controller(client);
      final opening = controller.resume(sessionA);
      final response = page(sessionA, revision: 1, from: 1, to: 1);
      ((response['messages'] as List).first as Map)['currentRecommendation'] =
          true;
      client.complete(response);
      await expectLater(opening, throwsA(isA<AssistantServiceException>()));
      expect(controller.entries, isEmpty);
    });

    test('conflicting markers across pages are both dropped', () async {
      final client = PendingClient();
      final controller = _controller(client);
      final opening = controller.resume(sessionA);
      client.complete(
        page(
          sessionA,
          revision: 12,
          from: 3,
          to: 12,
          older: 3,
          recommendationTurns: {10},
          currentTurn: 10,
        ),
      );
      await opening;
      final older = controller.loadOlderMessages();
      client.complete(
        page(
          sessionA,
          revision: 12,
          from: 1,
          to: 2,
          recommendationTurns: {1},
          currentTurn: 1,
        ),
      );
      await older;
      expect(
        controller.entries.where((entry) => entry.isCurrentRecommendation),
        isEmpty,
      );
    });

    test(
      'a live recommendation supersedes restored markers and saved cards',
      () async {
        final client = PendingClient();
        final controller = _controller(client);
        final opening = controller.resume(sessionA);
        client.complete(
          page(
            sessionA,
            revision: 6,
            from: 2,
            to: 6,
            older: 2,
            recommendationTurns: {3},
            currentTurn: 3,
          )..['lastRecommendation'] = recommendationJson('saved-place'),
        );
        await opening;
        expect(controller.savedRecommendation, isNotNull);
        final sending = controller.sendMessage('show more');
        client.complete({
          'status': 'recommendation',
          'session': sessionJson(sessionA, 7),
          'recommendation': recommendationJson('live-place'),
          'notices': <Object>[],
        });
        await sending;
        expect(controller.savedRecommendation, isNull);
        expect(
          controller.entries.where((entry) => entry.isCurrentRecommendation),
          isEmpty,
        );
        expect(controller.entries.last.recommendationSessionId, sessionA);
        // An older page loaded afterwards cannot mark an older message current.
        final older = controller.loadOlderMessages();
        client.complete(
          page(
            sessionA,
            revision: 7,
            from: 1,
            to: 1,
            recommendationTurns: {1},
            currentTurn: 1,
          ),
        );
        await older;
        expect(
          controller.entries.where((entry) => entry.isCurrentRecommendation),
          isEmpty,
        );
      },
    );

    test(
      'a legacy saved card stays unattached and has no group provenance',
      () async {
        final client = PendingClient();
        final controller = _controller(client);
        final opening = controller.resume(sessionA);
        client.complete(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2})
            ..['lastRecommendation'] = recommendationJson('saved-place'),
        );
        await opening;
        expect(
          controller.savedRecommendation?.mainResults.single.restaurant.placeId,
          'saved-place',
        );
        expect(
          controller.entries.every((entry) => entry.recommendation == null),
          isTrue,
        );
      },
    );
  });

  test('a backend without paging falls back to the unpaged request', () async {
    final client = PendingClient();
    final controller = _controller(client);
    final opening = controller.resume(sessionA);
    client.fail(
      FirebaseFunctionsException(
        code: 'invalid-argument',
        message: 'action is unsupported.',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(client.requests.last, {
      'action': 'resume_chat',
      'sessionId': sessionA,
    });
    client.complete({
      'status': 'session_loaded',
      'session': sessionJson(sessionA, 1),
      'messages': [
        {'role': 'user', 'text': 'hello', 'createdAt': '2026-11-17T10:00:00Z'},
      ],
    });
    await opening;
    expect(_texts(controller), ['hello']);
    expect(controller.olderMessagesCursor, isNull);
  });

  test('a response for another conversation is rejected', () async {
    final client = PendingClient();
    final controller = _controller(client);
    final opening = controller.resume(sessionA);
    client.complete(page(sessionB, revision: 1, from: 1, to: 1));
    await expectLater(opening, throwsA(isA<AssistantServiceException>()));
    expect(controller.session, isNull);
  });

  group('page model validation', () {
    AssistantResponse parse(Map<String, dynamic> json) =>
        AssistantResponse.fromJson(json);

    test('accepts a complete page and its request shape', () {
      final response = parse(
        page(sessionA, revision: 25, from: 16, to: 25, older: 16),
      );
      expect(response.status, AssistantResponseStatus.messagePage);
      expect(response.olderCursor, 16);
      expect(
        const AssistantLoadMessagesPageRequest(
          sessionA,
          beforeTurn: 16,
        ).toJson(),
        {
          'action': 'load_messages_page',
          'sessionId': sessionA,
          'beforeTurn': 16,
        },
      );
    });

    for (final (name, mutate)
        in <(String, void Function(Map<String, dynamic>))>[
          (
            'a missing message',
            (json) => (json['messages'] as List).removeAt(3),
          ),
          (
            'a turn gap',
            (json) => ((json['messages'] as List)[2] as Map)['turn'] = 19,
          ),
          (
            'a swapped part',
            (json) => ((json['messages'] as List)[0] as Map)['turnPart'] = 1,
          ),
          (
            'a duplicate id',
            (json) =>
                ((json['messages'] as List)[1] as Map)['messageId'] = 'm16-0',
          ),
          (
            'a missing id',
            (json) =>
                ((json['messages'] as List)[1] as Map).remove('messageId'),
          ),
          ('a cursor that skips turns', (json) => json['olderCursor'] = 12),
          ('a non-integer cursor', (json) => json['olderCursor'] = '16'),
          (
            'an unknown order source',
            (json) =>
                ((json['messages'] as List)[0] as Map)['orderSource'] = 'x',
          ),
        ]) {
      test('rejects $name', () {
        final json = page(sessionA, revision: 25, from: 16, to: 25, older: 16);
        mutate(json);
        expect(() => parse(json), throwsFormatException);
      });
    }
  });
}
