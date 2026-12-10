import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

import 'assistant_paging_fixtures.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

/// Records every photo URL request and lets the test complete each one.
class _PhotoLoader {
  final requests = <String>[];
  final _pending = <String, Completer<String?>>{};

  Future<String?> call(String photoName) {
    requests.add(photoName);
    return (_pending[photoName] = Completer<String?>()).future;
  }

  void complete(String photoName, String? url) =>
      _pending[photoName]!.complete(url);
}

/// A saved recommendation whose restaurant has a displayable Google photo.
Map<String, dynamic> _savedWithPhoto(String placeId, String photoName) {
  final recommendation = recommendationJson(placeId);
  final restaurant =
      ((recommendation['mainResults'] as List).first as Map)['restaurant']
          as Map;
  restaurant['photoName'] = photoName;
  restaurant['photoGoogleMapsUri'] = 'https://maps.google.com/?cid=1';
  return recommendation;
}

Finder _networkImage(String url) => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      widget.image is NetworkImage &&
      (widget.image as NetworkImage).url == url,
);

Future<PendingClient> _open(WidgetTester tester, _PhotoLoader photos) async {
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
        photoUrlLoader: photos.call,
      ),
    ),
  );
  client.complete({
    'status': 'session_page',
    'sessions': [
      {...sessionJson(sessionA, 20), 'title': 'Chat A'},
      {...sessionJson(sessionB, 4), 'title': 'Chat B'},
    ],
    'nextCursor': null,
  });
  await tester.pump();
  client.complete(
    page(sessionA, revision: 20, from: 11, to: 20, older: 11)
      ..['lastRecommendation'] = _savedWithPhoto('place-a', 'photo/a'),
  );
  await tester.pump();
  await tester.pump();
  return client;
}

Future<void> _openFromHistory(
  WidgetTester tester,
  PendingClient client,
  String title,
) async {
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
  await tester.tap(find.text(title));
  await tester.pump();
}

/// Runs route and sheet transitions to completion. pumpAndSettle cannot be
/// used while the typing indicator animates for an outstanding request.
Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 6; step++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('unrelated rebuilds reuse the pending photo request', (
    tester,
  ) async {
    final photos = _PhotoLoader();
    final client = await _open(tester, photos);
    expect(find.text('Saved place-a'), findsOneWidget);
    expect(photos.requests, ['photo/a']);

    // Typing, scrolling, frame pumps and prepending an older page all
    // rebuild the conversation without asking for the photo again.
    await tester.enterText(find.byType(TextField), 'something spicy');
    await tester.pump();
    final scroll = tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(
                of: find.text('Saved place-a'),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!;
    scroll.jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('Load earlier messages'));
    await tester.pump();
    client.complete(page(sessionA, revision: 20, from: 1, to: 10));
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump();
    }
    expect(find.text('user 1'), findsOneWidget);
    expect(photos.requests, ['photo/a']);

    // A completed request is reused too: no second request after it resolves.
    photos.complete('photo/a', null);
    await tester.pump();
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.enterText(find.byType(TextField), 'anything halal');
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
    expect(photos.requests, ['photo/a']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed photo falls back without retrying on rebuild', (
    tester,
  ) async {
    final photos = _PhotoLoader();
    final client = await _open(tester, photos);
    photos._pending['photo/a']!.completeError(StateError('offline'));
    await tester.pump();
    expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
    // Prepending an older page rebuilds every card in the conversation.
    tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(
                of: find.text('Saved place-a'),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!
        .jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('Load earlier messages'));
    await tester.pump();
    client.complete(page(sessionA, revision: 20, from: 1, to: 10));
    await tester.pump();
    await tester.pump();
    expect(find.text('user 1'), findsOneWidget);
    expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
    expect(photos.requests, ['photo/a']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a late photo response never appears on a different restaurant card',
    (tester) async {
      final photos = _PhotoLoader();
      final client = await _open(tester, photos);
      expect(photos.requests, ['photo/a']);

      await _openFromHistory(tester, client, 'Chat B');
      client.complete(
        page(sessionB, revision: 4, from: 1, to: 4, prefix: 'b')
          ..['lastRecommendation'] = _savedWithPhoto('place-b', 'photo/b'),
      );
      await _settle(tester);
      expect(find.text('Saved place-b'), findsOneWidget);
      expect(find.text('Saved place-a'), findsNothing);
      // The changed photo reference starts exactly one new request.
      expect(photos.requests, ['photo/a', 'photo/b']);

      // Chat A's photo arrives after the switch and is ignored.
      photos.complete('photo/a', 'https://photos.example/a.jpg');
      await tester.pump();
      await tester.pump();
      expect(_networkImage('https://photos.example/a.jpg'), findsNothing);
      expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);

      photos.complete('photo/b', 'https://photos.example/b.jpg');
      await tester.pump();
      await tester.pump();
      expect(_networkImage('https://photos.example/b.jpg'), findsOneWidget);
      expect(_networkImage('https://photos.example/a.jpg'), findsNothing);
      expect(photos.requests, ['photo/a', 'photo/b']);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
