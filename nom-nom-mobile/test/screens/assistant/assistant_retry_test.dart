// Recovery after a reply or a failed message, with a fake Assistant backend.
import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';

const _timeoutText = 'Nom Nom took too long to reply. Please try again.';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

Map<String, dynamic> _session(int revision) => {
  'sessionId': '123e4567-e89b-42d3-a456-426614174000',
  'revision': revision,
  'updatedAt': '2026-12-15T10:00:00.000Z',
  'expiresAt': '2027-01-14T10:00:00.000Z',
};

/// Turns wait until the test answers them.
class _Client implements AssistantCallableClient {
  final turns = <Map<String, dynamic>>[];
  late Completer<Object?> _turn;

  @override
  Future<Object?> call(String name, Map<String, dynamic> data) async {
    switch (data['action']) {
      case 'new_chat':
        return {'status': 'session_created', 'session': _session(0)};
      case 'list_chats_page':
        return {'status': 'session_list', 'sessions': <Object>[]};
    }
    turns.add(data);
    return (_turn = Completer()).future;
  }

  void reply(String question, int revision) => _turn.complete({
    'status': 'clarification',
    'question': question,
    'issues': <Object>[],
    'session': _session(revision),
  });

  void timeOut() => _turn.completeError(
    FirebaseFunctionsException(
      code: 'deadline-exceeded',
      message: 'Gemini interpretation timed out.',
    ),
  );
}

final _field = find.descendant(
  of: find.byType(AssistantComposer),
  matching: find.byType(TextField),
);

/// Runs on one platform and restores it before the framework checks.
void _test(
  String name,
  TargetPlatform platform,
  Future<void> Function(WidgetTester tester, _Client client) body, {
  GroupDiningService Function()? group,
  ValueNotifier<bool>? visible,
}) => testWidgets(name, (tester) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = _Client();
    final screen = AssistantScreen(
      embedded: true,
      groupService: group?.call(),
      service: AssistantService(
        callableClient: client,
        authState: _Auth(),
        enabled: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: visible == null
            ? screen
            : AssistantDestinationVisibility(visible: visible, child: screen),
      ),
    );
    await tester.pumpAndSettle();
    await body(tester, client);
    await tester.pumpWidget(const SizedBox());
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
});

TextField _input(WidgetTester tester) => tester.widget<TextField>(_field);
String _text(WidgetTester tester) => _input(tester).controller!.text;
bool _focused(WidgetTester tester) => _input(tester).focusNode!.hasFocus;

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.tap(find.byTooltip('Send message'));
  await tester.pump();
  expect(_input(tester).enabled, isFalse);
  expect(_focused(tester), isFalse);
}

void main() {
  _test('desktop: typing continues after a reply without a click', .macOS, (
    tester,
    client,
  ) async {
    await _send(tester, 'Japanese around RM30');
    client.reply('Which location?', 1);
    await tester.pumpAndSettle();
    expect(_focused(tester), isTrue);
    expect(_text(tester), isEmpty);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    tester.testTextInput.enterText('Bandar Sunway');
    await tester.pump();
    expect(_text(tester), 'Bandar Sunway');
  });

  _test('a failed follow-up is restored and retried once by hand', .macOS, (
    tester,
    client,
  ) async {
    await _send(tester, 'Japanese around RM30');
    client.reply('Which location?', 1);
    await tester.pumpAndSettle();
    await _send(tester, 'Bandar Sunway');
    client.timeOut();
    await tester.pumpAndSettle();
    expect(find.text(_timeoutText), findsOneWidget);
    expect(_text(tester), 'Bandar Sunway');
    expect(_input(tester).controller!.selection.baseOffset, 13);
    expect(_focused(tester), isTrue);

    // Nothing is resent until the user asks for it.
    await tester.pump(const Duration(minutes: 2));
    expect(client.turns, hasLength(2));

    // Two quick presses still send one request.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(client.turns, hasLength(3));
    expect(_text(tester), isEmpty);
    expect(find.text(_timeoutText), findsNothing);
    client.reply('Any cuisine?', 2);
    await tester.pumpAndSettle();

    // Same conversation, same revision, and one copy of each message.
    expect(client.turns[2], client.turns[1]);
    expect(client.turns[2]['expectedRevision'], 1);
    for (final text in [
      'Japanese around RM30',
      'Which location?',
      'Bandar Sunway',
      'Any cuisine?',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(_text(tester), isEmpty);
  });

  _test('repeated failures keep one copy', .macOS, (tester, client) async {
    await _send(tester, 'Sushi');
    for (var attempt = 1; attempt <= 3; attempt++) {
      expect(client.turns, hasLength(attempt));
      client.timeOut();
      await tester.pumpAndSettle();
      expect(find.text(_timeoutText), findsOneWidget);
      expect(_text(tester), 'Sushi');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }
    client.reply('Where?', 1);
    await tester.pumpAndSettle();
    expect(find.text('Sushi'), findsOneWidget);
  });

  _test('an edited retry keeps the failed attempt visible', .macOS, (
    tester,
    client,
  ) async {
    await _send(tester, 'Sushi');
    client.timeOut();
    await tester.pumpAndSettle();
    await _send(tester, 'Ramen');
    client.reply('Where?', 1);
    await tester.pumpAndSettle();
    expect(find.text('Sushi'), findsOneWidget);
    expect(find.text(_timeoutText), findsOneWidget);
    expect(find.text('Ramen'), findsOneWidget);
  });

  _test('text already in the input is not replaced', .macOS, (
    tester,
    client,
  ) async {
    await _send(tester, 'Sushi');
    _input(tester).controller!.text = 'My draft';
    client.timeOut();
    await tester.pumpAndSettle();
    expect(_text(tester), 'My draft');
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    _test('${platform.name}: the keyboard stays closed', platform, (
      tester,
      client,
    ) async {
      await _send(tester, 'Sushi');
      client.timeOut();
      await tester.pumpAndSettle();
      expect(_text(tester), 'Sushi');
      expect(_focused(tester), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await _send(tester, 'Sushi');
      client.reply('Where?', 1);
      await tester.pumpAndSettle();
      expect(_focused(tester), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });
  }

  for (final fails in [false, true]) {
    final outcome = fails ? 'failure' : 'reply';
    void answer(_Client client) =>
        fails ? client.timeOut() : client.reply('Where?', 1);

    _test('another page on top keeps focus after a $outcome', .macOS, (
      tester,
      client,
    ) async {
      await _send(tester, 'Sushi');
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      answer(client);
      await tester.pumpAndSettle();
      final input = tester.widget<TextField>(
        find.byType(TextField, skipOffstage: false),
      );
      expect(input.focusNode!.hasFocus, isFalse);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(_text(tester), fails ? 'Sushi' : isEmpty);
    });

    final visible = ValueNotifier(true);
    _test('another tab keeps focus after a $outcome', .macOS, (
      tester,
      client,
    ) async {
      await _send(tester, 'Sushi');
      visible.value = false;
      answer(client);
      await tester.pumpAndSettle();
      expect(_focused(tester), isFalse);
    }, visible: visible);

    final accounts = StreamController<String?>.broadcast(sync: true);
    _test(
      'an account switch gets no text or focus after a $outcome',
      .macOS,
      (tester, client) async {
        await _send(tester, 'Sushi');
        accounts.add('second');
        answer(client);
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Sushi'), findsNothing);
        expect(_text(tester), isEmpty);
        expect(_focused(tester), isFalse);
      },
      group: () => GroupDiningService(
        currentUserId: () => 'first',
        accountChangesStream: accounts.stream,
      ),
    );
  }
}
