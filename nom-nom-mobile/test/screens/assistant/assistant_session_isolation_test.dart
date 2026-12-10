import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Client implements AssistantCallableClient {
  final pending = <Completer<Object?>>[];
  final requests = <Map<String, dynamic>>[];
  @override
  Future<Object?> call(String name, Map<String, dynamic> data) {
    requests.add(data);
    final c = Completer<Object?>();
    pending.add(c);
    return c.future;
  }
}

Map<String, dynamic> session(String id, [int revision = 0]) => {
  'sessionId': id,
  'revision': revision,
  'updatedAt': '2026-11-17T10:00:00Z',
  'expiresAt': '2026-12-17T10:00:00Z',
};
Map<String, dynamic> loaded(String id) => {
  'status': 'session_loaded',
  'session': session(id),
  'messages': <Object>[],
};
AssistantController _controller(_Client client) => AssistantController(
  AssistantService(callableClient: client, authState: _Auth(), enabled: true),
);

void main() {
  test(
    'switching conversation discards pending turn and restores busy state',
    () async {
      final c = _Client();
      final a = _controller(c);
      final initial = a.resume('a');
      c.pending[0].complete(loaded('a'));
      await initial;
      final turn = a.sendMessage('hello');
      final switchChat = a.resume('b');
      c.pending[2].complete(loaded('b'));
      await switchChat;
      c.pending[1].complete({
        'status': 'clarification',
        'session': session('a', 1),
        'question': 'old',
      });
      expect(await turn, isFalse);
      expect(a.session?.sessionId, 'b');
      expect(a.entries, isEmpty);
      expect(a.isBusy, isFalse);
    },
  );
  test('new chat wins over pending resume', () async {
    final c = _Client();
    final a = _controller(c);
    final old = a.resume('a');
    final next = a.newChat();
    c.pending[1].complete({
      'status': 'session_created',
      'session': session('b'),
    });
    await Future<void>.delayed(Duration.zero);
    c.pending[2].complete({
      'status': 'session_list',
      'sessions': [session('b')],
    });
    await next;
    c.pending[0].complete(loaded('a'));
    await old;
    expect(a.session?.sessionId, 'b');
    expect(a.isBusy, isFalse);
  });
  test('deletion response cannot overwrite a newer conversation', () async {
    final c = _Client();
    final a = _controller(c);
    final old = a.deleteChat('a');
    final next = a.resume('b');
    c.pending[1].complete(loaded('b'));
    await next;
    c.pending[0].complete({'status': 'session_deleted', 'sessionId': 'a'});
    await old;
    expect(a.session?.sessionId, 'b');
    expect(a.isBusy, isFalse);
  });
  testWidgets(
    'logout and same-account login discard a pending screen response',
    (tester) async {
      final events = StreamController<String?>.broadcast(sync: true);
      final client = _Client();
      final group = GroupDiningService(
        currentUserId: () => 'account',
        accountChangesStream: events.stream,
      );
      final service = AssistantService(
        callableClient: client,
        authState: _Auth(),
        enabled: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AssistantScreen(service: service, groupService: group),
        ),
      );
      client.pending[0].complete({
        'status': 'session_list',
        'sessions': [session('a')],
      });
      await tester.pump();
      expect(client.pending.length, 2);
      events.add(null);
      events.add('account');
      client.pending[1].complete({
        'status': 'session_loaded',
        'session': session('a'),
        'messages': [
          {
            'role': 'user',
            'text': 'previous session text',
            'createdAt': '2026-11-17T10:00:00Z',
          },
        ],
      });
      await tester.pump();
      expect(find.text('previous session text'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await events.close();
    },
  );

  test('delayed rename cannot replace a newer conversation', () async {
    final c = _Client();
    final a = _controller(c);
    final initial = a.resume('a');
    c.pending[0].complete(loaded('a'));
    await initial;
    final rename = a.renameChat('a', 'New title');
    final next = a.resume('b');
    c.pending[2].complete(loaded('b'));
    await next;
    c.pending[1].complete({
      'status': 'session_renamed',
      'session': {...session('a'), 'title': 'New title'},
    });
    expect(await rename, isFalse);
    expect(a.session?.sessionId, 'b');
  });

  test(
    'a newer history load cannot make initialization create an extra chat',
    () async {
      final c = _Client();
      final a = _controller(c);
      final initialization = a.initialize();
      final latest = a.refreshSessions();
      c.pending[1].complete({
        'status': 'session_list',
        'sessions': [session('b')],
      });
      await latest;
      c.pending[0].complete({'status': 'session_list', 'sessions': []});
      await initialization;
      expect(
        c.requests.where((request) => request['action'] == 'new_chat'),
        isEmpty,
      );
      expect(a.sessions.single.sessionId, 'b');
      expect(a.isBusy, isFalse);
    },
  );

  test(
    'rename uses the authenticated callable contract and updates only its session',
    () async {
      final c = _Client();
      final a = _controller(c);
      final init = a.resume('a');
      c.pending[0].complete(loaded('a'));
      await init;
      final rename = a.renameChat('a', 'Lunch');
      expect(c.requests.last, {
        'action': 'rename_chat',
        'sessionId': 'a',
        'title': 'Lunch',
      });
      c.pending[1].complete({
        'status': 'session_renamed',
        'session': {...session('a'), 'title': 'Lunch'},
      });
      expect(await rename, isTrue);
      expect(a.session?.title, 'Lunch');
    },
  );

  test(
    'conversation pages deduplicate and reject overlapping requests',
    () async {
      final c = _Client();
      final a = _controller(c);
      final first = a.refreshSessions();
      c.pending[0].complete({
        'status': 'session_page',
        'sessions': [session('a')],
        'nextCursor': 'next',
      });
      await first;
      final more = a.loadMoreSessions();
      final duplicate = a.loadMoreSessions();
      expect(c.requests.length, 2);
      expect(c.requests.last, {'action': 'list_chats_page', 'cursor': 'next'});
      c.pending[1].complete({
        'status': 'session_page',
        'sessions': [session('a'), session('b')],
        'nextCursor': null,
      });
      await more;
      await duplicate;
      expect(a.sessions.map((s) => s.sessionId).toList(), ['a', 'b']);
      expect(a.nextSessionCursor, isNull);
    },
  );

  test(
    'stale page cannot overwrite refreshed history or a new auth session',
    () async {
      final c = _Client();
      final a = _controller(c);
      final first = a.refreshSessions();
      c.pending[0].complete({
        'status': 'session_page',
        'sessions': [session('a')],
        'nextCursor': 'next',
      });
      await first;
      final old = a.loadMoreSessions();
      final fresh = a.refreshSessions();
      c.pending[2].complete({
        'status': 'session_page',
        'sessions': [session('b')],
        'nextCursor': null,
      });
      await fresh;
      c.pending[1].complete({
        'status': 'session_page',
        'sessions': [session('old')],
        'nextCursor': null,
      });
      await old;
      expect(a.sessions.single.sessionId, 'b');
      expect(a.isLoadingMoreSessions, isFalse);
      final late = a.refreshSessions();
      a.invalidate();
      c.pending[3].complete({
        'status': 'session_page',
        'sessions': [session('old')],
        'nextCursor': null,
      });
      await late;
      expect(a.sessions, isEmpty);
    },
  );

  test('newest history refresh wins', () async {
    final c = _Client();
    final a = _controller(c);
    final first = a.refreshSessions();
    final second = a.refreshSessions();
    c.pending[1].complete({
      'status': 'session_list',
      'sessions': [session('b')],
    });
    await second;
    c.pending[0].complete({
      'status': 'session_list',
      'sessions': [session('a')],
    });
    await first;
    expect(a.sessions.single.sessionId, 'b');
  });
  test(
    'invalidated authentication session rejects late response even after same account returns',
    () async {
      final c = _Client();
      final old = _controller(c);
      final request = old.resume('a');
      old.invalidate();
      final fresh = _controller(c);
      final next = fresh.resume('b');
      c.pending[1].complete(loaded('b'));
      await next;
      c.pending[0].complete(loaded('a'));
      await request;
      expect(old.session, isNull);
      expect(old.isBusy, isFalse);
      expect(fresh.session?.sessionId, 'b');
    },
  );
}
