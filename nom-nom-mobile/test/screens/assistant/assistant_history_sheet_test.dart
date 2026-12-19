import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_history_sheet.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_mascot.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Client implements AssistantCallableClient {
  @override
  Future<Object?> call(String name, Map<String, dynamic> data) async => null;
}

class HistoryController extends AssistantController {
  HistoryController()
    : super(
        AssistantService(
          authState: _Auth(),
          callableClient: _Client(),
          enabled: true,
        ),
      );
  Completer<void>? pending;
  Completer<bool>? renamePending;
  Completer<void>? deletePending;
  bool fail = false;
  int renames = 0;
  int deletes = 0;
  int pageCalls = 0;
  bool pageFail = false;
  @override
  Future<void> refreshSessions() async {
    if (pending != null) await pending!.future;
    if (fail) throw Exception();
  }

  @override
  Future<void> loadMoreSessions() async {
    pageCalls++;
    if (pageFail) throw Exception();
    sessions = [
      ...sessions,
      AssistantSessionSummary(
        sessionId: 'b',
        revision: 0,
        updatedAt: DateTime.utc(2026),
        expiresAt: DateTime.utc(2027),
        title: 'Older',
      ),
    ];
    nextSessionCursor = null;
  }

  @override
  Future<bool> renameChat(String id, String title) async {
    renames++;
    if (renamePending != null) return renamePending!.future;
    if (fail) throw Exception();
    return true;
  }

  @override
  Future<void> deleteChat(String id) async {
    deletes++;
    if (deletePending != null) await deletePending!.future;
    if (fail) throw Exception();
    sessions = [];
  }
}

final _session = AssistantSessionSummary(
  sessionId: 'a',
  revision: 1,
  updatedAt: DateTime.utc(2026),
  expiresAt: DateTime.utc(2027),
  title: 'Lunch',
);
Future<void> _mount(
  WidgetTester tester,
  HistoryController controller,
  ValueNotifier<bool> valid,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AssistantHistoryScreen(
          controller: controller,
          sessionValid: valid,
          onChanged: () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

class _ResumeController extends HistoryController {
  final resumed = <String>[];
  @override
  Future<void> resume(String sessionId) async => resumed.add(sessionId);
}

AssistantSessionSummary _at(String id, DateTime updatedAt, {String? title}) =>
    AssistantSessionSummary(
      sessionId: id,
      revision: 1,
      updatedAt: updatedAt,
      expiresAt: updatedAt.add(const Duration(days: 30)),
      title: title,
    );

/// A placeholder AI Guide that opens Chat History as a full page.
Future<void> _mountAsPage(
  WidgetTester tester,
  HistoryController controller,
  ValueNotifier<bool> valid, {
  VoidCallback? onChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AssistantHistoryScreen(
                  controller: controller,
                  sessionValid: valid,
                  onChanged: onChanged ?? () {},
                ),
              ),
            ),
            child: const Text('AI Guide'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('AI Guide'));
  await tester.pumpAndSettle();
}

/// Opens the conversation's ⋮ menu and chooses [item].
Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('Chat options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

PopupMenuButton<Object?> _menuButton(WidgetTester tester) =>
    tester.widget<PopupMenuButton<Object?>>(
      find.byWidgetPredicate((widget) => widget is PopupMenuButton),
    );

void main() {
  testWidgets('loading, failure, retry and empty states', (tester) async {
    final controller = HistoryController()..pending = Completer<void>();
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    controller.fail = true;
    controller.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to load'), findsOneWidget);
    controller.fail = false;
    controller.pending = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets('rename validates empty title and submits trimmed title', (
    tester,
  ) async {
    final controller = HistoryController()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await _menu(tester, 'Rename');
    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(controller.renames, 0);
    await tester.enterText(find.byType(TextField), 'New name');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.renames, 1);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets('delete asks for confirmation and cancellation keeps chat', (
    tester,
  ) async {
    final controller = HistoryController()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await _menu(tester, 'Delete');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 0);
    await _menu(tester, 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 1);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets('rename failure is shown without discarding the list', (
    tester,
  ) async {
    final controller = HistoryController()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    controller.fail = true;
    await _menu(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'New name');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to rename'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets(
    'pending rename is not submitted twice and is hidden after logout',
    (tester) async {
      final controller = HistoryController()
        ..sessions = [_session]
        ..renamePending = Completer<bool>();
      final valid = ValueNotifier(true);
      await _mount(tester, controller, valid);
      await tester.pumpAndSettle();
      await _menu(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'New name');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.renames, 1);
      expect(_menuButton(tester).enabled, isFalse);
      valid.value = false;
      await tester.pump();
      controller.renamePending!.complete(true);
      await tester.pump();
      expect(find.text('Lunch'), findsNothing);
      expect(controller.renames, 1);
      await tester.pumpWidget(const SizedBox());
      valid.dispose();
    },
  );

  testWidgets('pending delete cannot be submitted twice', (tester) async {
    final controller = HistoryController()
      ..sessions = [_session]
      ..deletePending = Completer<void>();
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await _menu(tester, 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 1);
    expect(_menuButton(tester).enabled, isFalse);
    controller.deletePending!.complete();
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets(
    'load more failure keeps conversations and retries the same page',
    (tester) async {
      final controller = HistoryController()
        ..sessions = [_session]
        ..nextSessionCursor = 'next'
        ..pageFail = true;
      final valid = ValueNotifier(true);
      await _mount(tester, controller, valid);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load More Conversations'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unable to load more'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      controller.pageFail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(controller.pageCalls, 2);
      expect(find.text('Older'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      valid.dispose();
    },
  );

  testWidgets('authentication invalidation hides history', (tester) async {
    final controller = HistoryController()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    expect(find.text('Lunch'), findsOneWidget);
    valid.value = false;
    await tester.pump();
    expect(find.text('Lunch'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('groups by day, shows only the time in each card', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 15, 18);
    final controller = HistoryController()
      ..sessions = [
        _at('a', DateTime(2026, 12, 15, 14, 32), title: 'Ramen tonight'),
        _at('b', DateTime(2026, 12, 15, 9, 5), title: 'Breakfast'),
        _at('c', DateTime(2026, 12, 14, 20, 0), title: 'Late supper'),
        _at('d', DateTime(2026, 12, 2, 12, 0)),
      ];
    final valid = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: AssistantHistoryScreen(
          controller: controller,
          sessionValid: valid,
          onChanged: () {},
          now: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Chat History'), findsOneWidget);
    expect(find.text('Revisit your previous conversations.'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('2 Dec 2026'), findsOneWidget);
    expect(find.text('14:32'), findsOneWidget);
    expect(find.text('09:05'), findsOneWidget);
    expect(find.textContaining('15/12/2026'), findsNothing);
    // Existing order and the existing fallback title are kept.
    final ramen = tester.getTopLeft(find.text('Ramen tonight')).dy;
    final breakfast = tester.getTopLeft(find.text('Breakfast')).dy;
    final supper = tester.getTopLeft(find.text('Late supper')).dy;
    expect(ramen < breakfast && breakfast < supper, isTrue);
    expect(find.text('Chat 1'), findsOneWidget);
    // No mascot in a populated list.
    expect(find.byType(NomNomChatHistoryMascot), findsNothing);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('long titles fit a 320 px phone and the menu is 48 px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final controller = HistoryController()
      ..sessions = [
        _at(
          'a',
          DateTime.utc(2026),
          title:
              'A very long conversation title about halal Japanese '
              'restaurants near Sunway Pyramid for a birthday dinner',
        ),
      ];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final menu = tester.getSize(find.byTooltip('Chat options'));
    expect(menu.width >= 48 && menu.height >= 48, isTrue);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('empty history shows the chat-history mascot', (tester) async {
    final controller = HistoryController();
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    expect(find.byType(NomNomChatHistoryMascot), findsOneWidget);
    expect(
      tester
          .widget<NomNomChatHistoryMascot>(find.byType(NomNomChatHistoryMascot))
          .size,
      92,
    );
    expect(
      find.text(
        'Your conversations with Nom Nom will appear here once you start '
        'chatting.',
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('choosing a conversation resumes it and closes the page', (
    tester,
  ) async {
    final controller = _ResumeController()..sessions = [_session];
    final valid = ValueNotifier(true);
    var changes = 0;
    await _mountAsPage(tester, controller, valid, onChanged: () => changes++);
    await tester.tap(find.text('Lunch'));
    await tester.pumpAndSettle();
    expect(controller.resumed, ['a']);
    expect(changes, 1);
    expect(find.byType(AssistantHistoryScreen), findsNothing);
    expect(find.text('AI Guide'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('Back closes the page without resuming anything', (tester) async {
    final controller = _ResumeController()..sessions = [_session];
    final valid = ValueNotifier(true);
    var changes = 0;
    await _mountAsPage(tester, controller, valid, onChanged: () => changes++);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(controller.resumed, isEmpty);
    expect(changes, 0);
    expect(find.byType(AssistantHistoryScreen), findsNothing);
    expect(find.text('AI Guide'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets('Delete chat confirmation uses the destructive red', (
    tester,
  ) async {
    final controller = HistoryController()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await _menu(tester, 'Delete');
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Delete'),
    );
    expect(
      button.style!.backgroundColor!.resolve(<WidgetState>{}),
      const Color(0xFFA63D32),
    );
    expect(find.text('This conversation will be deleted.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 0);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
}
