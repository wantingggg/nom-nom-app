import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';

import 'assistant_paging_fixtures.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

/// Messages of clearly different heights, with unique searchable prefixes.
String _text(int turn, int part) => part == 0
    ? 'user $turn.${' A longer question about places to eat nearby.' * (turn % 4)}'
    : 'reply $turn.${' Some more detail about the suggestion.' * ((turn % 3) * 3)}';

Finder _message(String prefix) => find.textContaining(prefix);

Finder get _conversation => find
    .ancestor(
      of: _message('user 11.'),
      matching: find.byType(SingleChildScrollView),
    )
    .first;

ScrollController _scroll(WidgetTester tester) =>
    tester.widget<SingleChildScrollView>(_conversation).controller!;

/// Distance of [finder]'s top from the top of the conversation viewport.
double _offsetOf(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder).dy - tester.getTopLeft(_conversation).dy;

Future<PendingClient> _open(
  WidgetTester tester, {
  Map<String, dynamic>? firstPage,
  GroupDiningService? groupService,
  VoidCallback? onOpenGroup,
}) async {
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
        groupService: groupService,
        onOpenGroup: onOpenGroup,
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
    firstPage ??
        page(sessionA, revision: 20, from: 11, to: 20, older: 11, text: _text),
  );
  await tester.pump();
  await tester.pump();
  return client;
}

void main() {
  testWidgets('a reopened chat starts at its newest message', (tester) async {
    final client = await _open(tester);
    expect(client.requests[1], {
      'action': 'load_messages_page',
      'sessionId': sessionA,
    });
    final position = _scroll(tester).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, position.maxScrollExtent);
    expect(find.text('Load earlier messages'), findsOneWidget);
  });

  testWidgets(
    'loading earlier messages keeps the visible message where it was',
    (tester) async {
      final client = await _open(tester);
      _scroll(tester).jumpTo(0);
      await tester.pump();
      final before = _offsetOf(tester, _message('user 11.'));

      await tester.tap(find.text('Load earlier messages'));
      await tester.pump();
      expect(find.text('Loading earlier messages...'), findsOneWidget);
      expect(client.requests.last['beforeTurn'], 11);

      client.complete(
        page(sessionA, revision: 20, from: 1, to: 10, text: _text),
      );
      await tester.pump();
      await tester.pump();

      expect(_offsetOf(tester, _message('user 11.')), closeTo(before, .5));
      expect(
        _offsetOf(tester, _message('reply 10.')),
        lessThan(_offsetOf(tester, _message('user 11.'))),
      );
      expect(find.text('Load earlier messages'), findsNothing);
      expect(find.text('Loading earlier messages...'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the message in view when the page arrives is the one preserved',
    (tester) async {
      final client = await _open(tester);
      _scroll(tester).jumpTo(0);
      await tester.pump();
      await tester.tap(find.text('Load earlier messages'));
      await tester.pump();
      // The user keeps reading while the request is in flight.
      _scroll(tester).jumpTo(260);
      await tester.pump();
      final readingUser = _offsetOf(tester, _message('user 13.'));
      final readingReply = _offsetOf(tester, _message('reply 14.'));

      client.complete(
        page(sessionA, revision: 20, from: 6, to: 10, older: 6, text: _text),
      );
      await tester.pump();
      await tester.pump();

      expect(_offsetOf(tester, _message('user 13.')), closeTo(readingUser, .5));
      expect(
        _offsetOf(tester, _message('reply 14.')),
        closeTo(readingReply, .5),
      );
      expect(find.text('Load earlier messages'), findsOneWidget);
    },
  );

  testWidgets(
    'later layout changes above the anchor are corrected until the user scrolls',
    (tester) async {
      final client = await _open(tester);
      _scroll(tester).jumpTo(0);
      await tester.pump();
      final before = _offsetOf(tester, _message('user 11.'));
      await tester.tap(find.text('Load earlier messages'));
      await tester.pump();
      client.complete(
        page(sessionA, revision: 20, from: 1, to: 10, text: _text),
      );
      await tester.pump();
      await tester.pump();

      // Older messages re-wrap and grow after the page was inserted.
      await tester.binding.setSurfaceSize(const Size(320, 800));
      await tester.pump();
      await tester.pump();
      expect(_offsetOf(tester, _message('user 11.')), closeTo(before, .5));

      // Once the user scrolls, the position is theirs.
      await tester.drag(_conversation, const Offset(0, -60));
      await tester.pump();
      final afterDrag = _offsetOf(tester, _message('user 11.'));
      expect(afterDrag, lessThan(before - 30));
      await tester.binding.setSurfaceSize(const Size(400, 800));
      await tester.pump();
      await tester.pump();
      expect(
        _offsetOf(tester, _message('user 11.')),
        isNot(closeTo(before, 1)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed page shows a retry that keeps existing messages', (
    tester,
  ) async {
    final client = await _open(tester);
    _scroll(tester).jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('Load earlier messages'));
    await tester.pump();
    client.fail(FirebaseFunctionsException(code: 'unavailable', message: 'x'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text(
        "Sorry, I can't be reached right now. Please try again in a moment.",
      ),
      findsOneWidget,
    );
    expect(_message('user 11.'), findsOneWidget);
    expect(_message('reply 20.'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(client.requests.last['beforeTurn'], 11);
    client.complete(page(sessionA, revision: 20, from: 1, to: 10, text: _text));
    await tester.pump();
    await tester.pump();
    expect(_message('user 1.'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('incomplete history is explained and offers no older page', (
    tester,
  ) async {
    await _open(
      tester,
      firstPage: page(
        sessionA,
        revision: 20,
        from: 11,
        to: 20,
        incomplete: 'invalid_records',
        text: _text,
      ),
    );
    expect(
      find.text(
        "Some earlier messages in this chat couldn't be loaded, so older history isn't shown.",
      ),
      findsOneWidget,
    );
    expect(find.text('Load earlier messages'), findsNothing);
  });

  testWidgets('an over-limit legacy chat says so instead of truncating', (
    tester,
  ) async {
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
        ),
      ),
    );
    client.complete({
      'status': 'session_page',
      'sessions': [sessionJson(sessionA, 60)],
      'nextCursor': null,
    });
    await tester.pump();
    client.complete({
      'status': 'message_page',
      'session': sessionJson(sessionA, 60),
      'messages': <Object>[],
      'olderCursor': null,
      'historyIncomplete': 'legacy_limit_exceeded',
    });
    await tester.pump();
    await tester.pump();
    expect(
      find.text(
        "This chat's earlier history is too long to show here. Your recent messages are still available.",
      ),
      findsOneWidget,
    );
    expect(find.text('Load earlier messages'), findsNothing);
  });

  testWidgets(
    'refresh guidance sits under the exact current recommendation message',
    (tester) async {
      await _open(
        tester,
        firstPage: page(
          sessionA,
          revision: 20,
          from: 11,
          to: 20,
          older: 11,
          text: _text,
          recommendationTurns: {13, 17},
          currentTurn: 13,
        )..['recommendationRefreshRequired'] = true,
      );
      final notice = find.textContaining(
        'Earlier recommendation cards are unavailable.',
      );
      expect(notice, findsOneWidget);
      final top = tester.getTopLeft(notice).dy;
      expect(top, greaterThan(tester.getTopLeft(_message('reply 13.')).dy));
      expect(top, lessThan(tester.getTopLeft(_message('user 14.')).dy));
    },
  );

  testWidgets(
    'a saved legacy card is shown on its own without Select for Group',
    (tester) async {
      final events = StreamController<String?>.broadcast(sync: true);
      addTearDown(events.close);
      await _open(
        tester,
        groupService: GroupDiningService(
          currentUserId: () => 'account',
          accountChangesStream: events.stream,
        ),
        onOpenGroup: () {},
        firstPage: page(
          sessionA,
          revision: 20,
          from: 11,
          to: 20,
          older: 11,
          text: _text,
          recommendationTurns: {20},
        )..['lastRecommendation'] = recommendationJson('saved-place'),
      );
      expect(find.text('Saved saved-place'), findsOneWidget);
      expect(
        find.text('Your most recent saved recommendations in this chat:'),
        findsOneWidget,
      );
      expect(find.byType(AssistantGroupAction), findsNothing);
    },
  );

  testWidgets(
    'logout and same-account sign-in discard an outstanding older page',
    (tester) async {
      final events = StreamController<String?>.broadcast(sync: true);
      addTearDown(events.close);
      final client = await _open(
        tester,
        groupService: GroupDiningService(
          currentUserId: () => 'account',
          accountChangesStream: events.stream,
        ),
      );
      _scroll(tester).jumpTo(0);
      await tester.pump();
      await tester.tap(find.text('Load earlier messages'));
      await tester.pump();
      events.add(null);
      events.add('account');
      client.complete(
        page(sessionA, revision: 20, from: 1, to: 10, text: _text),
      );
      await tester.pump();
      await tester.pump();
      expect(_message('user 1.'), findsNothing);
      expect(_message('user 11.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
