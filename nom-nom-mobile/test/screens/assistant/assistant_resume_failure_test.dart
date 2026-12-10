import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

import 'assistant_paging_fixtures.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

FirebaseFunctionsException get _unavailable =>
    FirebaseFunctionsException(code: 'unavailable', message: 'down');

/// Chat A: turns 16..25 loaded, older cursor 16, a saved recommendation and
/// an incomplete-history notice, so every piece of state is observable.
Future<AssistantController> _openedA(PendingClient client) async {
  final controller = AssistantController(
    AssistantService(callableClient: client, authState: _Auth(), enabled: true),
  );
  final opening = controller.resume(sessionA);
  client.complete(
    page(
      sessionA,
      revision: 25,
      from: 16,
      to: 25,
      older: 16,
      currentTurn: 25,
      recommendationTurns: {25},
    )..['lastRecommendation'] = recommendationJson('saved-a'),
  );
  await opening;
  return controller;
}

typedef _Snapshot = (
  String?,
  int?,
  int?,
  String,
  AssistantHistoryIncomplete?,
  String?,
  bool,
  int,
);

_Snapshot _snapshot(AssistantController controller) => (
  controller.session?.sessionId,
  controller.session?.revision,
  controller.olderMessagesCursor,
  controller.entries.map((entry) => entry.id).join(','),
  controller.historyIncomplete,
  controller.savedRecommendation?.mainResults.first.restaurant.placeId,
  controller.recommendationRefreshRequired,
  controller.conversationEpoch,
);

/// Runs route and sheet transitions to completion. pumpAndSettle cannot be
/// used while the typing indicator animates for an outstanding request.
Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 6; step++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  group('opening another chat (controller)', () {
    test(
      'a failed open keeps the displayed chat and its paging state',
      () async {
        final client = PendingClient();
        final controller = await _openedA(client);
        final before = _snapshot(controller);
        expect(before.$3, 16);
        expect(before.$6, 'saved-a');
        expect(controller.entries.last.isCurrentRecommendation, isTrue);

        final opening = controller.resume(sessionB);
        expect(controller.isBusy, isTrue);
        // Nothing is cleared while the request is outstanding.
        expect(_snapshot(controller), before);
        client.fail(_unavailable);
        await expectLater(opening, throwsA(isA<AssistantServiceException>()));

        expect(_snapshot(controller), before);
        expect(controller.isBusy, isFalse);
        expect(controller.entries.last.isCurrentRecommendation, isTrue);

        // The preserved cursor still pages the preserved chat.
        final older = controller.loadOlderMessages();
        expect(client.requests.last, {
          'action': 'load_messages_page',
          'sessionId': sessionA,
          'beforeTurn': 16,
        });
        client.complete(
          page(sessionA, revision: 25, from: 6, to: 15, older: 6),
        );
        expect(await older, AssistantOlderMessagesResult.loaded);
        expect(controller.entries.first.id, 'm6-0');
        expect(controller.olderMessagesCursor, 6);
      },
    );

    test('a malformed or mismatched response also keeps the chat', () async {
      final client = PendingClient();
      final controller = await _openedA(client);
      final before = _snapshot(controller);

      final mismatched = controller.resume(sessionB);
      client.complete(page(sessionA, revision: 25, from: 16, to: 25));
      await expectLater(mismatched, throwsA(isA<AssistantServiceException>()));
      expect(_snapshot(controller), before);

      final malformed = controller.resume(sessionB);
      client.complete({'status': 'message_page', 'session': null});
      await expectLater(malformed, throwsA(isA<AssistantServiceException>()));
      expect(_snapshot(controller), before);
    });

    test('an incomplete-history notice survives a failed open', () async {
      final client = PendingClient();
      final controller = AssistantController(
        AssistantService(
          callableClient: client,
          authState: _Auth(),
          enabled: true,
        ),
      );
      final opening = controller.resume(sessionA);
      client.complete(
        page(
          sessionA,
          revision: 8,
          from: 3,
          to: 8,
          incomplete: 'invalid_records',
        ),
      );
      await opening;
      expect(
        controller.historyIncomplete,
        AssistantHistoryIncomplete.invalidRecords,
      );

      final failing = controller.resume(sessionB);
      client.fail(_unavailable);
      await expectLater(failing, throwsA(anything));
      expect(
        controller.historyIncomplete,
        AssistantHistoryIncomplete.invalidRecords,
      );
      expect(controller.olderMessagesCursor, isNull);
      expect(controller.session?.sessionId, sessionA);
    });

    test('a successful switch replaces every piece of chat state', () async {
      final client = PendingClient();
      final controller = await _openedA(client);
      final epoch = controller.conversationEpoch;

      final opening = controller.resume(sessionB);
      client.complete(
        page(
          sessionB,
          revision: 4,
          from: 1,
          to: 4,
          prefix: 'b',
          incomplete: 'legacy_limit_exceeded',
        ),
      );
      await opening;

      expect(controller.session?.sessionId, sessionB);
      expect(controller.entries.first.id, 'bm1-0');
      expect(controller.entries.any((e) => e.id.startsWith('m')), isFalse);
      expect(controller.olderMessagesCursor, isNull);
      expect(
        controller.historyIncomplete,
        AssistantHistoryIncomplete.legacyLimitExceeded,
      );
      expect(controller.savedRecommendation, isNull);
      expect(controller.conversationEpoch, greaterThan(epoch));
    });

    test(
      'an older page in flight is discarded by a successful switch',
      () async {
        final client = PendingClient();
        final controller = await _openedA(client);

        final older = controller.loadOlderMessages(); // request index 1
        final opening = controller.resume(sessionB); // request index 2
        client.completeAt(
          2,
          page(sessionB, revision: 5, from: 2, to: 5, older: 2, prefix: 'b'),
        );
        await opening;
        client.completeAt(
          1,
          page(sessionA, revision: 25, from: 6, to: 15, older: 6),
        );
        expect(await older, AssistantOlderMessagesResult.discarded);
        expect(controller.session?.sessionId, sessionB);
        expect(controller.entries.first.id, 'bm2-0');
        expect(controller.olderMessagesCursor, 2);
        expect(controller.isLoadingOlderMessages, isFalse);
      },
    );

    test(
      'an older page in flight still lands in the chat a failed open kept',
      () async {
        final client = PendingClient();
        final controller = await _openedA(client);

        final older = controller.loadOlderMessages(); // request index 1
        final opening = controller.resume(sessionB); // request index 2
        client.completeAt(2, null);
        await expectLater(opening, throwsA(anything));
        expect(controller.isLoadingOlderMessages, isTrue);
        client.completeAt(
          1,
          page(sessionA, revision: 25, from: 6, to: 15, older: 6),
        );
        expect(await older, AssistantOlderMessagesResult.loaded);
        expect(controller.session?.sessionId, sessionA);
        expect(controller.entries.first.id, 'm6-0');
        expect(controller.olderMessagesCursor, 6);
      },
    );

    test('a delayed open is discarded when a newer open wins', () async {
      final client = PendingClient();
      final controller = await _openedA(client);

      final first = controller.resume(sessionB); // request index 1
      final second = controller.resume(sessionA); // request index 2
      client.completeAt(
        2,
        page(sessionA, revision: 26, from: 17, to: 26, older: 17, prefix: 'n'),
      );
      await second;
      client.completeAt(
        1,
        page(sessionB, revision: 4, from: 1, to: 4, prefix: 'b'),
      );
      await first;
      expect(controller.session?.sessionId, sessionA);
      expect(controller.entries.first.id, 'nm17-0');
      expect(controller.olderMessagesCursor, 17);
      expect(controller.isBusy, isFalse);
    });

    test('a delayed failure from a superseded open changes nothing', () async {
      final client = PendingClient();
      final controller = await _openedA(client);

      final first = controller.resume(sessionB); // request index 1
      final second = controller.resume(sessionB); // request index 2
      client.completeAt(
        2,
        page(sessionB, revision: 4, from: 1, to: 4, prefix: 'b'),
      );
      await second;
      final after = _snapshot(controller);
      client.fail(_unavailable);
      await first; // superseded: neither throws nor changes state
      expect(_snapshot(controller), after);
      expect(controller.isBusy, isFalse);
    });

    test('signing out during an open discards its response', () async {
      final client = PendingClient();
      final controller = await _openedA(client);

      final opening = controller.resume(sessionB);
      controller.invalidate();
      client.complete(page(sessionB, revision: 4, from: 1, to: 4, prefix: 'b'));
      await opening;
      expect(controller.session, isNull);
      expect(controller.entries, isEmpty);
      expect(controller.olderMessagesCursor, isNull);
      expect(controller.savedRecommendation, isNull);
    });

    test('a failure after signing out stays silent and cleared', () async {
      final client = PendingClient();
      final controller = await _openedA(client);

      final opening = controller.resume(sessionB);
      controller.invalidate();
      client.fail(_unavailable);
      await opening;
      expect(controller.session, isNull);
      expect(controller.entries, isEmpty);
    });
  });

  group('opening another chat (screen)', () {
    Future<PendingClient> open(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = PendingClient();
      await tester.pumpWidget(
        MaterialApp(
          home: AssistantScreen(
            service: AssistantService(
              callableClient: client,
              authState: _Auth(),
              enabled: true,
            ),
            photoUrlLoader: (_) async => null,
          ),
        ),
      );
      client.complete({
        'status': 'session_page',
        'sessions': [sessionJson(sessionA, 20)],
        'nextCursor': null,
      });
      await tester.pump();
      client.complete(
        page(sessionA, revision: 20, from: 11, to: 20, older: 11)
          ..['lastRecommendation'] = recommendationJson('saved-a'),
      );
      await tester.pump();
      await tester.pump();
      return client;
    }

    ScrollController scrollOf(WidgetTester tester) => tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(
                of: find.text('user 20'),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!;

    Future<void> chooseChatB(WidgetTester tester, PendingClient client) async {
      await tester.tap(find.byTooltip('Chat history'));
      await _settle(tester);
      client.complete({
        'status': 'session_page',
        'sessions': [
          {...sessionJson(sessionA, 20), 'title': 'Chat A'},
          {...sessionJson(sessionB, 4), 'title': 'Chat B'},
        ],
        'nextCursor': null,
      });
      await _settle(tester);
      await tester.tap(find.text('Chat B'));
      await tester.pump();
    }

    testWidgets(
      'a failed open keeps the messages, scroll position and older-page control',
      (tester) async {
        final client = await open(tester);
        final scroll = scrollOf(tester);
        scroll.jumpTo(scroll.position.maxScrollExtent / 2);
        await tester.pump();
        final offset = scroll.offset;
        expect(offset, greaterThan(0));

        await chooseChatB(tester, client);
        client.fail(_unavailable);
        await _settle(tester);
        expect(
          find.text('Unable to open this chat. Please try again.'),
          findsOneWidget,
        );
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await _settle(tester);

        expect(scroll.offset, offset);
        expect(find.text('user 11'), findsOneWidget);
        expect(find.text('Saved saved-a'), findsOneWidget);
        scroll.jumpTo(0);
        await tester.pump();
        await tester.tap(find.text('Load earlier messages'));
        await tester.pump();
        expect(client.requests.last, {
          'action': 'load_messages_page',
          'sessionId': sessionA,
          'beforeTurn': 11,
        });
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('a successful open shows the new chat at its newest message', (
      tester,
    ) async {
      final client = await open(tester);
      final scroll = scrollOf(tester);
      scroll.jumpTo(0);
      await tester.pump();

      await chooseChatB(tester, client);
      client.complete(
        page(sessionB, revision: 30, from: 21, to: 30, older: 21, prefix: 'b'),
      );
      await _settle(tester);
      expect(find.text('user 11'), findsNothing);
      expect(find.text('Saved saved-a'), findsNothing);
      expect(find.text('buser 30'), findsOneWidget);
      expect(scroll.offset, scroll.position.maxScrollExtent);
      expect(find.text('Load earlier messages'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
