import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_controller.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_history_sheet.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

class _Client implements AssistantCallableClient {
  @override
  Future<Object?> call(String name, Map<String, dynamic> data) async => null;
}

class _Controller extends AssistantController {
  _Controller()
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
  _Controller controller,
  ValueNotifier<bool> valid,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AssistantHistorySheet(
          controller: controller,
          sessionValid: valid,
          onChanged: () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('loading, failure, retry and empty states', (tester) async {
    final controller = _Controller()..pending = Completer<void>();
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    controller.fail = true;
    controller.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to load'), findsOneWidget);
    controller.fail = false;
    controller.pending = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No chats yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets('rename validates empty title and submits trimmed title', (
    tester,
  ) async {
    final controller = _Controller()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rename chat'));
    await tester.pumpAndSettle();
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
    final controller = _Controller()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 0);
    await tester.tap(find.byTooltip('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 1);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });
  testWidgets('rename failure is shown without discarding the list', (
    tester,
  ) async {
    final controller = _Controller()..sessions = [_session];
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    controller.fail = true;
    await tester.tap(find.byTooltip('Rename chat'));
    await tester.pumpAndSettle();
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
      final controller = _Controller()
        ..sessions = [_session]
        ..renamePending = Completer<bool>();
      final valid = ValueNotifier(true);
      await _mount(tester, controller, valid);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rename chat'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'New name');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.renames, 1);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.edit_outlined),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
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
    final controller = _Controller()
      ..sessions = [_session]
      ..deletePending = Completer<void>();
    final valid = ValueNotifier(true);
    await _mount(tester, controller, valid);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(controller.deletes, 1);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byIcon(Icons.delete_outline_rounded),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
    controller.deletePending!.complete();
    await tester.pumpAndSettle();
    expect(find.text('No chats yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    valid.dispose();
  });

  testWidgets(
    'load more failure keeps conversations and retries the same page',
    (tester) async {
      final controller = _Controller()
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
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(controller.pageCalls, 2);
      expect(find.text('Older'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      valid.dispose();
    },
  );

  testWidgets('authentication invalidation hides history', (tester) async {
    final controller = _Controller()..sessions = [_session];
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
}
