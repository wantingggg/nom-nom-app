// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/assistant_models.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_group_activity.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_historical_recommendations.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_host_eligibility.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/services/assistant_group_selection_request.dart';
import 'package:nom_nom_mobile/services/assistant_service.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/services/restaurant_service.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';

import 'assistant_paging_fixtures.dart';

// Phase 3F.2B. Synthetic identifiers and mocked services only.

class _Auth implements AssistantAuthState {
  @override
  bool get isSignedIn => true;
}

typedef _ExactCall = ({
  String messageId,
  String generationId,
  String placeId,
  int? sessionRevision,
});

class _Meta implements SnapshotMetadata {
  _Meta(this.isFromCache);
  @override
  final bool isFromCache;
  @override
  bool get hasPendingWrites => false;
}

/// A group or selection document of one group.
class _Doc implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.groupId, this.value, {this.cached = false});
  final String groupId;
  final Map<String, dynamic>? value;
  final bool cached;
  @override
  Map<String, dynamic>? data() => value;
  @override
  SnapshotMetadata get metadata => _Meta(cached);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _groupA = '12345678901234567890';
const _groupB = '22345678901234567890';
const _hostGroup = {'status': 'open', 'hostUid': 'host', 'memberCount': 3};

/// Group Dining fake: records every eligibility and selection request.
///
/// Group and selection watches replay each group's current document, like
/// Firestore, and count their underlying listeners.
class _Group extends GroupDiningService {
  _Group() : super(currentUserId: () => 'host');
  final accounts = StreamController<String?>.broadcast(sync: true);
  final groups =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final selections =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final groupDocs = <String, _Doc>{_groupA: _Doc(_groupA, _hostGroup)};
  final selectionDocs = <String, _Doc>{_groupA: _Doc(_groupA, null)};
  int groupListeners = 0;
  int selectionListeners = 0;
  int groupListens = 0;
  int selectionListens = 0;
  String statusState = 'none';
  String? active = _groupA;

  /// Overrides the active-group response, e.g. to hold it pending.
  Future<String?> Function()? activeResponder;
  int activeCalls = 0;

  /// AI Group Selection as the server reports it.
  bool featureEnabled = true;
  Future<bool> Function()? featureResponder;
  int featureCalls = 0;

  @override
  Future<bool> assistantSelectionFeatureEnabled() async {
    featureCalls++;
    return featureResponder != null ? featureResponder!() : featureEnabled;
  }

  int revisionCalls = 0;
  final exactCalls = <_ExactCall>[];
  final requests = <AssistantGroupSelectionRequest>[];

  /// Overrides the exact-provenance response; default echoes the request.
  Future<Map<String, dynamic>> Function(_ExactCall call)? respond;

  @override
  Stream<String?> get accountChanges => accounts.stream;
  @override
  Future<String?> activeGroup() async {
    activeCalls++;
    return activeResponder != null ? activeResponder!() : active;
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _replay(
    String id,
    Map<String, _Doc> docs,
    StreamController<DocumentSnapshot<Map<String, dynamic>>> source,
    void Function(int change) count,
  ) => Stream.multi((controller) {
    count(1);
    final current = docs[id];
    if (current != null) controller.add(current);
    final subscription = source.stream
        .where((doc) => doc is! _Doc || doc.groupId == id)
        .listen(controller.add, onError: controller.addError);
    controller.onCancel = () {
      count(-1);
      return subscription.cancel();
    };
  });

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String id) =>
      _replay(id, groupDocs, groups, (change) {
        groupListeners += change;
        if (change > 0) groupListens++;
      });
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> selection(String id) =>
      _replay(id, selectionDocs, selections, (change) {
        selectionListeners += change;
        if (change > 0) selectionListens++;
      });

  void setGroup(String id, Map<String, dynamic>? data, {bool cached = false}) {
    final doc = _Doc(id, data, cached: cached);
    groupDocs[id] = doc;
    groups.add(doc);
  }

  void setSelection(
    String id,
    Map<String, dynamic>? data, {
    bool cached = false,
  }) {
    final doc = _Doc(id, data, cached: cached);
    selectionDocs[id] = doc;
    selections.add(doc);
  }

  @override
  Future<String> groupName(String id) async => 'Dinner Group';
  @override
  Future<Map<String, dynamic>> selectionStatus(String id) async => {
    'state': statusState,
  };

  @override
  Future<Map<String, dynamic>> assistantSelectionContext({
    required String groupId,
    required String sessionId,
    required int sessionRevision,
    required String placeId,
  }) async {
    revisionCalls++;
    return {
      'generationId': 'latest-generation',
      'messageId': 'latest-message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': false,
      'confirmed': false,
    };
  }

  @override
  Future<Map<String, dynamic>> assistantSelectionContextForMessage({
    required String groupId,
    required String sessionId,
    required String messageId,
    required String generationId,
    required String placeId,
    int? sessionRevision,
  }) {
    final call = (
      messageId: messageId,
      generationId: generationId,
      placeId: placeId,
      sessionRevision: sessionRevision,
    );
    exactCalls.add(call);
    return respond?.call(call) ??
        Future.value({
          'generationId': generationId,
          'messageId': messageId,
          'groupVersion': 3,
          'hasUnknownDietaryRequirements': false,
          'confirmed': false,
        });
  }

  @override
  Future<Map<String, dynamic>> selectAssistantRestaurant(
    AssistantGroupSelectionRequest request,
  ) async {
    requests.add(request);
    return {'selectionId': 'new', 'source': 'assistant', 'unchanged': false};
  }

  Future<void> close() async {
    await accounts.close();
    await groups.close();
    await selections.close();
  }
}

Restaurant _restaurant(String id) => Restaurant(
  id: id,
  name: 'Current $id',
  address: 'Synthetic address',
  latitude: 3,
  longitude: 101,
  rating: 4.2,
  userRatingCount: 10,
  types: const ['restaurant'],
);

Map<String, dynamic> _live(
  int revision,
  String placeId, {
  String? messageId,
  String? generationId,
  String status = 'recommendation',
}) => {
  'status': status,
  'session': sessionJson(sessionA, revision),
  'recommendation': recommendationJson(placeId),
  'notices': <Object>[],
  if (messageId != null)
    'recommendationReference': {
      'messageId': messageId,
      'generationId': generationId,
    },
};

Map<String, Object?> _refs(
  List<String> main, {
  String? generationId,
  List<String> alt = const [],
}) => {
  'status': 'available',
  'generationId': ?generationId,
  'mainPlaceIds': main,
  'alternativePlaceIds': alt,
};

/// Adds references (and optionally a response kind) to the assistant
/// message of each turn.
Map<String, dynamic> _withHistory(
  Map<String, dynamic> response,
  Map<int, Object?> byTurn, {
  Map<int, String> kinds = const {},
}) {
  for (final message in response['messages'] as List) {
    final map = message as Map<String, dynamic>;
    if (map['turnPart'] != 1) continue;
    if (kinds.containsKey(map['turn'])) {
      map['responseKind'] = kinds[map['turn']];
    }
    if (byTurn.containsKey(map['turn'])) {
      map['historicalRecommendation'] = byTurn[map['turn']];
    }
  }
  return response;
}

Widget _screen(
  PendingClient client,
  _Group group, {
  VoidCallback? onOpenGroup,
}) => AssistantScreen(
  service: AssistantService(
    callableClient: client,
    authState: _Auth(),
    enabled: true,
  ),
  historicalDetailsLoader: (id) async => _restaurant(id),
  photoUrlLoader: (_) async => null,
  groupService: group,
  onOpenGroup: onOpenGroup,
);

Future<void> _load(
  WidgetTester tester,
  PendingClient client,
  Map<String, dynamic> firstPage,
) async {
  client.complete({
    'status': 'session_page',
    'sessions': [
      {...sessionJson(sessionA, 6), 'title': 'Chat A'},
    ],
    'nextCursor': null,
  });
  await tester.pump();
  client.complete(firstPage);
  await tester.pump();
  await tester.pump();
}

Future<PendingClient> _open(
  WidgetTester tester,
  Map<String, dynamic> firstPage,
  _Group group, {
  VoidCallback? onOpenGroup,
}) async {
  await tester.binding.setSurfaceSize(const Size(500, 3000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final client = PendingClient();
  await tester.pumpWidget(
    MaterialApp(home: _screen(client, group, onOpenGroup: onOpenGroup)),
  );
  await _load(tester, client, firstPage);
  return client;
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 6; step++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _send(
  WidgetTester tester,
  PendingClient client,
  Map<String, dynamic> response,
) async {
  await tester.enterText(find.byType(TextField), 'Recommend dinner');
  await tester.tap(find.byTooltip('Send message'));
  await tester.pump();
  client.complete(response);
  await _settle(tester);
}

Finder _action(String placeId) => find.byWidgetPredicate(
  (widget) =>
      widget is AssistantGroupAction &&
      (widget.placeId ?? widget.item?.restaurant.placeId) == placeId,
);

Finder _menu(String placeId) => find.descendant(
  of: _action(placeId),
  matching: find.byTooltip('More actions'),
);

/// Opens one card's menu, chooses Select for Group and confirms.
Future<void> _selectFor(WidgetTester tester, String placeId) async {
  await tester.tap(_menu(placeId));
  await _settle(tester);
  await tester.tap(find.text('Select for Group'));
  await _settle(tester);
  await tester.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, 'Select'),
    ),
  );
  await _settle(tester);
}

void main() {
  group('model', () {
    test('turn responses carry provenance only for recommendations', () {
      AssistantResponse parse(Map<String, dynamic> json) =>
          AssistantResponse.fromJson(json);
      final ok = parse(
        _live(
          5,
          'p-place-1',
          messageId: 'message-0001',
          generationId: 'gen-0001',
        ),
      ).recommendationReference;
      expect(ok?.messageId, 'message-0001');
      expect(ok?.generationId, 'gen-0001');
      expect(parse(_live(5, 'p-place-1')).recommendationReference, isNull);
      expect(
        parse(
          _live(
            5,
            'p-place-1',
            messageId: 'message-0001',
            generationId: 'gen-0001',
            status: 'no_results',
          ),
        ).recommendationReference,
        isNull,
      );
      for (final (message, generation) in [
        ('bad id!', 'gen-0001'),
        ('message-0001', null),
        ('', 'gen-0001'),
        ('message-0001', 'x' * 101),
      ]) {
        expect(
          parse(
            _live(5, 'p', messageId: message, generationId: generation),
          ).recommendationReference,
          isNull,
          reason: '$message $generation',
        );
      }
    });

    test(
      'restored provenance needs a recommendation message and its generation',
      () {
        AssistantSessionMessage message(
          String? kind,
          Object? refs, {
          String role = 'assistant',
        }) => AssistantSessionMessage.fromJson({
          'role': role,
          'text': 'x',
          'createdAt': '2026-11-17T10:00:00Z',
          'responseKind': ?kind,
          'messageId': 'stored-message-1',
          'historicalRecommendation': refs,
        });
        final selectable = message(
          'recommendation',
          _refs(['r-place-1'], generationId: 'stored-gen-1'),
        ).groupSelectionProvenance;
        expect(selectable?.messageId, 'stored-message-1');
        expect(selectable?.generationId, 'stored-gen-1');
        final viewOnly = <AssistantSessionMessage>[
          message('recommendation', _refs(['r-place-1'])), // older server
          message(
            'recommendation',
            _refs(['r-place-1'], generationId: 'bad id!'),
          ),
          message('recommendation', {'status': 'unavailable'}),
          message(
            'no_results',
            _refs(['r-place-1'], generationId: 'stored-gen-1'),
          ),
          message(
            'clarification',
            _refs(['r-place-1'], generationId: 'stored-gen-1'),
          ),
          message(
            null,
            _refs(['r-place-1'], generationId: 'stored-gen-1'),
            role: 'user',
          ),
        ];
        for (final (index, entry) in viewOnly.indexed) {
          expect(entry.groupSelectionProvenance, isNull, reason: '$index');
        }
        // Display is unaffected by a missing or malformed generation.
        expect(viewOnly[0].historicalRecommendation?.available, isTrue);
        expect(viewOnly[1].historicalRecommendation?.available, isTrue);
      },
    );

    test(
      'the service rejects a context for another message or generation',
      () async {
        final calls = <Map<String, dynamic>>[];
        Map<String, dynamic> reply = {};
        final service = GroupDiningService(
          currentUserId: () => 'host',
          accountChangesStream: const Stream.empty(),
          votingTransport: (_, _, data) async {
            calls.add(data);
            return reply;
          },
        );
        Future<Map<String, dynamic>> ask() =>
            service.assistantSelectionContextForMessage(
              groupId: '12345678901234567890',
              sessionId: sessionA,
              messageId: 'message-0001',
              generationId: 'gen-0001',
              placeId: 'p-place-1',
            );
        final valid = {
          'generationId': 'gen-0001',
          'messageId': 'message-0001',
          'groupVersion': 2,
          'hasUnknownDietaryRequirements': false,
          'confirmed': false,
        };
        reply = valid;
        expect((await ask())['messageId'], 'message-0001');
        expect(calls.single, {
          'action': 'assistantContext',
          'groupId': '12345678901234567890',
          'sessionId': sessionA,
          'messageId': 'message-0001',
          'generationId': 'gen-0001',
          'placeId': 'p-place-1',
        });
        for (final stale in [
          {...valid, 'messageId': 'message-0002'},
          {...valid, 'generationId': 'gen-0002'},
          {...valid, 'groupVersion': '2'},
        ]) {
          reply = stale;
          await expectLater(ask(), throwsStateError);
        }
      },
    );

    test(
      'only confirmed not-found details are permanent; others retry',
      () async {
        final failures = <String, Object>{
          'gone-place': const RestaurantServiceException(
            'gone',
            code: 'not-found',
          ),
          'bad-request': const RestaurantServiceException(
            'x',
            code: 'invalid-argument',
          ),
          'quota-place': const RestaurantServiceException(
            'x',
            code: 'resource-exhausted',
          ),
          'upstream-1': const RestaurantServiceException('x', code: 'internal'),
          'offline-01': const RestaurantServiceException(
            'Check your connection.',
          ),
        };
        final loader = AssistantHistoricalRecommendationLoader(
          AssistantHistoricalRecommendation.fromJson(
            _refs(failures.keys.toList()),
          )!,
          (id) => Future.error(failures[id]!),
        );
        loader.showMore();
        await pumpEventQueue();
        expect(loader.slots.map((s) => s.status), [
          HistoricalPlaceStatus.unavailable,
          HistoricalPlaceStatus.failed,
          HistoricalPlaceStatus.failed,
          HistoricalPlaceStatus.failed,
          HistoricalPlaceStatus.failed,
        ]);
        expect(loader.slots.map((s) => s.position), [1, 2, 3, 4, 5]);
        loader.dispose();
      },
    );
  });

  group('screen', () {
    testWidgets(
      'earlier live cards keep Match and select from their exact message on demand',
      (tester) async {
        final group = _Group();
        var opened = 0;
        final client = await _open(
          tester,
          page(sessionA, revision: 4, from: 1, to: 4),
          group,
          onOpenGroup: () => opened++,
        );
        await _send(
          tester,
          client,
          _live(
            5,
            'live-place-a',
            messageId: 'live-message-a',
            generationId: 'live-gen-a',
          ),
        );
        // The latest card keeps the original eager check, now with provenance.
        expect(group.exactCalls.map((c) => c.messageId), ['live-message-a']);
        expect(group.exactCalls.single.sessionRevision, 5);
        await _send(tester, client, {
          'status': 'clarification',
          'session': sessionJson(sessionA, 6),
          'question': 'Anything else?',
          'issues': <Object>[],
        });
        await _send(
          tester,
          client,
          _live(
            7,
            'live-place-b',
            messageId: 'live-message-b',
            generationId: 'live-gen-b',
          ),
        );
        expect(
          find.text('80% Match'),
          findsNWidgets(2),
          reason: 'both live cards keep Match',
        );
        expect(_action('live-place-a'), findsOneWidget);
        expect(_action('live-place-b'), findsOneWidget);
        final earlier = tester.widget<AssistantGroupAction>(
          _action('live-place-a'),
        );
        expect(earlier.checkOnDemand, isTrue);
        expect(
          tester
              .widget<AssistantGroupAction>(_action('live-place-b'))
              .checkOnDemand,
          isFalse,
        );
        final before = group.exactCalls.length;
        final activeBefore = group.activeCalls;
        await _settle(tester);
        expect(
          group.exactCalls.where((c) => c.messageId == 'live-message-a'),
          hasLength(1),
          reason: 'the earlier card made no further request on its own',
        );
        expect(group.exactCalls.length, before);

        await _selectFor(tester, 'live-place-a');
        expect(group.activeCalls, greaterThan(activeBefore));
        expect(
          group.exactCalls
              .skip(before)
              .map((c) => (c.messageId, c.generationId, c.placeId))
              .toSet(),
          {('live-message-a', 'live-gen-a', 'live-place-a')},
        );
        final request = group.requests.single;
        expect(
          (
            request.messageId,
            request.generationId,
            request.placeId,
            request.groupVersion,
          ),
          ('live-message-a', 'live-gen-a', 'live-place-a', 3),
        );
        expect(opened, 1);
        expect(find.text('80% Match'), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
        await group.close();
      },
    );

    testWidgets(
      'restored cards keep Rank labels and check eligibility only when opened',
      (tester) async {
        final group = _Group();
        var opened = 0;
        await _open(
          tester,
          _withHistory(
            page(
              sessionA,
              revision: 6,
              from: 1,
              to: 6,
              recommendationTurns: {2, 4, 5, 6},
              currentTurn: 6,
            ),
            {
              2: _refs(ids3('jp'), generationId: 'gen-jp', alt: ['jp-alt-1']),
              4: _refs(['kr-place-1'], generationId: 'gen-kr'),
              5: _refs(['nr-place-1'], generationId: 'gen-nr'),
              6: _refs(['old-place-1']), // older server: no generation
            },
            kinds: {5: 'no_results'},
          ),
          group,
          onOpenGroup: () => opened++,
        );
        final view = find.textContaining(RegExp(r'^View \d+ earlier'));
        expect(view, findsNWidgets(4));
        while (view.evaluate().isNotEmpty) {
          await tester.tap(view.first);
          await tester.pump();
          await tester.pump();
        }
        expect(find.text('Current jp-place-1'), findsOneWidget);
        expect(find.text('Current kr-place-1'), findsOneWidget);
        expect(find.text('Current nr-place-1'), findsOneWidget);
        expect(find.text('Current old-place-1'), findsOneWidget);
        expect(find.textContaining('% Match'), findsNothing);
        expect(find.text('Alternative rank #1'), findsOneWidget);
        // Only recommendation messages with server provenance offer the action.
        expect(_action('jp-place-1'), findsOneWidget);
        expect(_action('jp-alt-1'), findsOneWidget);
        expect(_action('kr-place-1'), findsOneWidget);
        expect(
          _action('nr-place-1'),
          findsNothing,
          reason: 'no_results stays view-only',
        );
        expect(
          _action('old-place-1'),
          findsNothing,
          reason: 'no generation, no action',
        );
        await _settle(tester);
        expect(
          group.activeCalls,
          1,
          reason: 'one shared host lookup for every on-demand card',
        );
        expect(group.exactCalls, isEmpty);
        expect(group.revisionCalls, 0);

        await _selectFor(tester, 'jp-place-2');
        // One check when opened, one fresh check before the confirmation dialog.
        expect(group.exactCalls, [
          for (var i = 0; i < 2; i++)
            (
              messageId: 'm2-1',
              generationId: 'gen-jp',
              placeId: 'jp-place-2',
              sessionRevision: null,
            ),
        ]);
        final request = group.requests.single;
        expect(
          (
            request.sessionId,
            request.messageId,
            request.generationId,
            request.placeId,
          ),
          (sessionA, 'm2-1', 'gen-jp', 'jp-place-2'),
        );
        expect(opened, 1);
        expect(
          find.text('Rank #2'),
          findsWidgets,
          reason: 'Rank labels are unchanged',
        );
        // The shared lookup, the on-demand check, then the existing
        // before/after selection checks.
        expect(group.activeCalls, 4);
        await tester.pumpWidget(const SizedBox());
        await group.close();
      },
    );

    testWidgets('rejected, stale or ineligible checks never select', (
      tester,
    ) async {
      final group = _Group();
      await _open(
        tester,
        _withHistory(
          page(sessionA, revision: 2, from: 1, to: 2, recommendationTurns: {2}),
          {
            2: _refs([
              'st-place-1',
              'st-place-2',
              'st-place-3',
              'st-place-4',
            ], generationId: 'gen-st'),
          },
        ),
        group,
        onOpenGroup: () {},
      );
      await tester.tap(find.text('View 4 earlier recommendations'));
      await tester.pump();
      await tester.pump();

      Future<void> expectMessage(String placeId, String text) async {
        await tester.tap(_menu(placeId));
        await _settle(tester);
        expect(find.text(text), findsOneWidget, reason: placeId);
        expect(find.text('Select for Group'), findsNothing, reason: placeId);
        ScaffoldMessenger.of(
          tester.element(_action(placeId)),
        ).removeCurrentSnackBar();
        await _settle(tester);
      }

      group.respond = (_) => Future.error(
        FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'out of date',
        ),
      );
      await expectMessage(
        'st-place-1',
        'This recommendation cannot be selected for your group right now.',
      );
      group.respond = (_) =>
          Future.error(StateError('Invalid assistant selection response.'));
      await expectMessage(
        'st-place-2',
        'The group or recommendation changed. Refresh and try again.',
      );
      group.respond = (call) async => {
        'generationId': call.generationId,
        'messageId': call.messageId,
        'groupVersion': 3,
        'hasUnknownDietaryRequirements': false,
        'confirmed': true,
      };
      await expectMessage(
        'st-place-3',
        'Reopen voting before changing the confirmed restaurant.',
      );
      group.respond = null;
      group.active = null;
      await expectMessage(
        'st-place-4',
        'Host an open group to select restaurants for it.',
      );
      group.active = '12345678901234567890';
      group.respond = (_) => Future.error(
        FirebaseFunctionsException(
          code: 'permission-denied',
          message: 'not host',
        ),
      );
      await expectMessage(
        'st-place-1',
        'Only the host of an open group can select restaurants.',
      );
      expect(group.requests, isEmpty);
      // A check that passed but went stale before selection is refused by _select.
      var count = 0;
      group.respond = (call) async {
        if (++count == 2) {
          throw StateError('Invalid assistant selection response.');
        }
        return {
          'generationId': call.generationId,
          'messageId': call.messageId,
          'groupVersion': 3,
          'hasUnknownDietaryRequirements': false,
          'confirmed': false,
        };
      };
      await tester.tap(_menu('st-place-2'));
      await _settle(tester);
      await tester.tap(find.text('Select for Group'));
      await _settle(tester);
      expect(
        find.text(
          'The group or recommendation changed. Refresh and try again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(group.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await group.close();
    });

    testWidgets('on-demand cards stay idle on refreshes and visibility changes', (
      tester,
    ) async {
      final group = _Group();
      final refresh = ChangeNotifier();
      final visible = ValueNotifier(true);
      final eligibility = AssistantHostEligibility(group, visible);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantGroupAction(
              service: group,
              sessionId: sessionA,
              placeId: 'idle-place-1',
              restaurantName: 'Idle Cafe',
              provenance: const AssistantRecommendationProvenance(
                messageId: 'idle-message',
                generationId: 'idle-gen',
              ),
              checkOnDemand: true,
              refreshSignal: refresh,
              activity: visible,
              hostEligibility: eligibility,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byTooltip('More actions'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        visible.value = false;
        await tester.pump();
        expect(find.byTooltip('More actions'), findsNothing);
        visible.value = true;
        await tester.pump();
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        refresh.notifyListeners();
        await tester.pump();
      }
      // Only the shared host lookup, once per activation; the card is idle.
      expect(group.activeCalls, 4);
      expect(group.exactCalls, isEmpty);
      expect(group.revisionCalls, 0);
      await tester.tap(find.byTooltip('More actions'));
      await _settle(tester);
      expect(find.text('Select for Group'), findsOneWidget);
      expect(group.exactCalls.single.messageId, 'idle-message');
      await tester.pumpWidget(const SizedBox());
      eligibility.dispose();
      refresh.dispose();
      visible.dispose();
      await group.close();
    });

    testWidgets(
      'older servers keep latest-only live cards and view-only history',
      (tester) async {
        final group = _Group();
        final client = await _open(
          tester,
          _withHistory(
            page(
              sessionA,
              revision: 2,
              from: 1,
              to: 2,
              recommendationTurns: {2},
            ),
            {
              2: _refs(['legacy-place-1']),
            },
          ),
          group,
          onOpenGroup: () {},
        );
        await _send(tester, client, _live(3, 'plain-place-a'));
        await _send(tester, client, _live(4, 'plain-place-b'));
        expect(find.text('80% Match'), findsNWidgets(2));
        expect(
          _action('plain-place-a'),
          findsNothing,
          reason: 'no provenance: latest only',
        );
        expect(_action('plain-place-b'), findsOneWidget);
        expect(
          tester
              .widget<AssistantGroupAction>(_action('plain-place-b'))
              .provenance,
          isNull,
        );
        await tester.tap(find.text('View 1 earlier recommendation'));
        await tester.pump();
        await tester.pump();
        expect(_action('legacy-place-1'), findsNothing);
        expect(group.exactCalls, isEmpty);
        expect(
          group.revisionCalls,
          greaterThan(0),
          reason: 'the latest card uses the revision check',
        );
        await tester.pumpWidget(const SizedBox());
        await group.close();
      },
    );

    testWidgets(
      'switching destinations keeps live cards, Match and their actions',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(500, 3000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final group = _Group();
        final client = PendingClient();
        final destination = ValueNotifier<int?>(null);
        await tester.pumpWidget(
          MaterialApp(
            home: PersistentNavigationShell(
              selectionRequest: destination,
              directory: const Text('Directory state'),
              groupBuilder: (_) => const Text('Group room'),
              assistantBuilder: (_) => _screen(
                client,
                group,
                onOpenGroup: () => destination.value = 1,
              ),
              favouritesBuilder: (_) => const Text('Favourites state'),
              profileBuilder: (_) => const Text('Profile state'),
              onDestinationChanged: (_, _) {},
            ),
          ),
        );
        destination.value = 2;
        await tester.pump();
        await tester.pump();
        await _load(
          tester,
          client,
          page(sessionA, revision: 2, from: 1, to: 2),
        );
        await _send(
          tester,
          client,
          _live(
            3,
            'nav-place-a',
            messageId: 'nav-message-a',
            generationId: 'nav-gen-a',
          ),
        );
        await _send(
          tester,
          client,
          _live(
            4,
            'nav-place-b',
            messageId: 'nav-message-b',
            generationId: 'nav-gen-b',
          ),
        );
        final requests = client.requests.length;
        for (final next in [3, 0, 2]) {
          destination.value = next;
          await _settle(tester);
        }
        expect(client.requests.length, requests, reason: 'no reload or resume');
        expect(
          find.text('80% Match'),
          findsNWidgets(2),
          reason: 'still live, not restored',
        );
        expect(find.textContaining('Rank #'), findsNothing);
        expect(_action('nav-place-a'), findsOneWidget);
        await _selectFor(tester, 'nav-place-a');
        expect(group.requests.single.messageId, 'nav-message-a');
        expect(find.text('Group room'), findsOneWidget);
        // The selection is the group's; returning keeps the conversation as it was.
        destination.value = 2;
        await _settle(tester);
        expect(find.text('80% Match'), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
        destination.dispose();
        await group.close();
      },
    );
  });
  _hostEligibilityTests();
}

/// Three on-demand cards sharing one screen-level [eligibility].
Widget _cards(
  _Group group,
  AssistantHostEligibility eligibility,
  ValueListenable<bool> activity,
) => MaterialApp(
  home: Scaffold(
    body: Column(
      children: [
        for (var i = 1; i <= 3; i++)
          AssistantGroupAction(
            key: ValueKey('he-$i'),
            service: group,
            sessionId: sessionA,
            placeId: 'he-place-$i',
            restaurantName: 'Cafe $i',
            provenance: const AssistantRecommendationProvenance(
              messageId: 'he-message',
              generationId: 'he-gen',
            ),
            checkOnDemand: true,
            activity: activity,
            hostEligibility: eligibility,
            onOpenGroup: () {},
          ),
      ],
    ),
  ),
);

final _anyMenu = find.byTooltip('More actions');

/// Lets replayed watch events arrive, then renders them.
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void _hostEligibilityTests() {
  group('host eligibility', () {
    test('the shared condition matches the latest card', () {
      for (final (group, uid, eligible) in <(Object?, String?, bool)>[
        (_hostGroup, 'host', true),
        ({..._hostGroup, 'memberCount': 2}, 'host', true),
        (_hostGroup, 'member', false),
        (_hostGroup, null, false),
        ({..._hostGroup, 'memberCount': 1}, 'host', false),
        ({..._hostGroup, 'memberCount': '3'}, 'host', false),
        ({'status': 'open', 'hostUid': 'host'}, 'host', false),
        ({..._hostGroup, 'status': 'closed'}, 'host', false),
        (null, 'host', false),
        ('open', 'host', false),
      ]) {
        expect(
          isEligibleAssistantHostGroup(group, uid),
          eligible,
          reason: '$group $uid',
        );
      }
    });

    testWidgets(
      'only eligible hosts see the menu; one lookup and one watch serve every card',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        Future<void> expectHiddenThenRestore(
          String reason,
          void Function() change,
        ) async {
          change();
          await _flush(tester);
          expect(_anyMenu, findsNothing, reason: reason);
          expect(eligibility.value, isFalse, reason: reason);
          group.setGroup(_groupA, _hostGroup);
          group.setSelection(_groupA, null);
          await _flush(tester);
          expect(_anyMenu, findsNWidgets(3), reason: 'restored after $reason');
        }

        await expectHiddenThenRestore(
          'non-host member',
          () => group.setGroup(_groupA, {..._hostGroup, 'hostUid': 'other'}),
        );
        await expectHiddenThenRestore(
          'single member',
          () => group.setGroup(_groupA, {..._hostGroup, 'memberCount': 1}),
        );
        await expectHiddenThenRestore(
          'closed group',
          () => group.setGroup(_groupA, {..._hostGroup, 'status': 'closed'}),
        );
        await expectHiddenThenRestore(
          'deleted group',
          () => group.setGroup(_groupA, null),
        );
        await expectHiddenThenRestore(
          'cached-only group',
          () => group.setGroup(_groupA, _hostGroup, cached: true),
        );
        await expectHiddenThenRestore(
          'unavailable group',
          () => group.groups.addError(StateError('offline')),
        );
        await expectHiddenThenRestore(
          'confirmed selection',
          () => group.setSelection(_groupA, {'state': 'confirmed'}),
        );
        await expectHiddenThenRestore(
          'cached-only selection',
          () => group.setSelection(_groupA, null, cached: true),
        );
        // Becoming the host while on screen shows the menu without a lookup.
        expect(group.activeCalls, 1);
        expect(group.groupListens, 1);
        expect(group.selectionListens, 1);
        expect(group.groupListeners, 1);
        expect(group.exactCalls, isEmpty, reason: 'no per-card request');
        expect(group.revisionCalls, 0);

        // Removing every card releases the shared watches.
        await tester.pumpWidget(const SizedBox());
        expect(group.groupListeners, 0);
        expect(group.selectionListeners, 0);
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'no on-demand card, no active group or a failed lookup: hidden, no extra calls',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await _flush(tester);
        expect(group.activeCalls, 0, reason: 'idle without on-demand cards');
        expect(group.groupListeners, 0);

        group.active = null;
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        expect(group.activeCalls, 1);
        expect(group.groupListens, 0);

        group.active = _groupA;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        group.activeResponder = () => Future.error(StateError('offline'));
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNothing, reason: 'unknown fails closed');
        expect(group.groupListeners, 0);
        expect(group.exactCalls, isEmpty);
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'refreshes are coalesced, stale lookups discarded and a new group starts hidden',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final refresh = ChangeNotifier();
        final eligibility = AssistantHostEligibility(group, activity)
          ..setRefreshSignal(refresh);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        final lookups = <Completer<String?>>[];
        group.activeResponder = () {
          final lookup = Completer<String?>();
          lookups.add(lookup);
          return lookup.future;
        };
        for (var i = 0; i < 3; i++) {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          refresh.notifyListeners();
        }
        await _flush(tester);
        expect(group.activeCalls, 2, reason: 'one lookup in flight');
        expect(
          _anyMenu,
          findsNothing,
          reason: 'unknown while the lookup is unresolved, even for group A',
        );

        // The first response predates the later triggers and is discarded.
        lookups[0].complete(_groupB);
        await _flush(tester);
        expect(eligibility.groupId, _groupA);
        expect(group.activeCalls, 3, reason: 'one follow-up for all triggers');
        expect(_anyMenu, findsNothing, reason: 'still unresolved');

        lookups[1].complete(_groupB);
        await _flush(tester);
        expect(eligibility.groupId, _groupB);
        expect(_anyMenu, findsNothing, reason: 'no answer yet for group B');
        expect(group.groupListeners, 1, reason: 'group A watch released');

        group.setGroup(_groupB, _hostGroup);
        group.setSelection(_groupB, null);
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        // Group A's changes no longer matter.
        group.setGroup(_groupA, {..._hostGroup, 'hostUid': 'other'});
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        group.setGroup(_groupB, {..._hostGroup, 'hostUid': 'other'});
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        expect(group.exactCalls, isEmpty);
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        refresh.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'AI Group Selection disabled, enabled or unknown: one shared feature check',
      (tester) async {
        final group = _Group()..featureEnabled = false;
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNothing, reason: 'disabled');
        expect((group.activeCalls, group.featureCalls), (1, 1));

        group.featureEnabled = true;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3), reason: 'enabled');
        expect(group.featureCalls, 2, reason: 'shared by all three cards');

        group.featureResponder = () => Future.error(
          FirebaseFunctionsException(code: 'unavailable', message: 'offline'),
        );
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNothing, reason: 'unknown after an error');

        final pending = Completer<bool>();
        group.featureResponder = () => pending.future;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNothing, reason: 'unknown while pending');
        pending.complete(true);
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        group.featureResponder = null;
        group.active = null;
        final featureCalls = group.featureCalls;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        expect(
          group.featureCalls,
          featureCalls,
          reason: 'no feature request without an active group',
        );
        expect(group.exactCalls, isEmpty, reason: 'no per-card request');
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'switching AI Group Selection off while cards are visible hides them',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        // The server refuses the tap; the shared state is checked once more.
        group.featureEnabled = false;
        group.respond = (_) => Future.error(
          FirebaseFunctionsException(
            code: 'unavailable',
            message: 'Assistant group selection is unavailable.',
          ),
        );
        await tester.tap(_menu('he-place-1'));
        await _settle(tester);
        expect(
          find.text(
            'Could not check this restaurant for your group. Please try again.',
          ),
          findsOneWidget,
        );
        expect(_anyMenu, findsNothing);
        expect(group.featureCalls, 2);
        expect(group.requests, isEmpty);

        group.featureEnabled = true;
        group.respond = null;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3), reason: 'switched back on');
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'a same-group refresh hides until resolved and keeps the shared watch',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));

        final lookup = Completer<String?>();
        group.activeResponder = () => lookup.future;
        eligibility.refresh();
        expect(eligibility.value, isFalse, reason: 'synchronously');
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        expect(group.groupListeners, 1, reason: 'watch kept while resolving');

        lookup.complete(_groupA);
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        expect(group.groupListens, 1, reason: 'no new listener');
        expect(group.selectionListens, 1);
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'a stale feature response is discarded when the group switches',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);

        final features = <Completer<bool>>[];
        group.featureResponder = () {
          final feature = Completer<bool>();
          features.add(feature);
          return feature.future;
        };
        eligibility.refresh(); // group A resolves; its feature check is held
        await _flush(tester);
        group.active = _groupB;
        group.setGroup(_groupB, _hostGroup);
        group.setSelection(_groupB, null);
        eligibility.refresh(); // supersedes it
        features.single.complete(true);
        await _flush(tester);
        expect(_anyMenu, findsNothing, reason: 'group A answer discarded');
        expect(eligibility.groupId, _groupA);
        expect(features, hasLength(2), reason: 'the follow-up for group B');

        features[1].complete(false);
        await _flush(tester);
        expect(eligibility.groupId, _groupB);
        expect(_anyMenu, findsNothing, reason: 'disabled for group B');
        group.featureResponder = null;
        eligibility.refresh();
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        expect(eligibility.groupId, _groupB);
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'on screen: with AI Group Selection off neither latest nor earlier cards offer the menu',
      (tester) async {
        final group = _Group()
          ..featureEnabled = false
          ..respond = (_) => Future.error(
            FirebaseFunctionsException(
              code: 'unavailable',
              message: 'Assistant group selection is unavailable.',
            ),
          );
        final client = await _open(
          tester,
          page(sessionA, revision: 2, from: 1, to: 2),
          group,
          onOpenGroup: () {},
        );
        for (final (revision, id) in [(3, 'off-a'), (4, 'off-b')]) {
          await _send(
            tester,
            client,
            _live(
              revision,
              '$id-place',
              messageId: '$id-msg',
              generationId: id,
            ),
          );
        }
        expect(_action('off-a-place'), findsOneWidget);
        expect(_action('off-b-place'), findsOneWidget);
        expect(_anyMenu, findsNothing);
        expect(group.featureCalls, 1, reason: 'one shared check');
        expect(find.text('80% Match'), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
        await group.close();
      },
    );

    testWidgets('an account switch hides the menu at once and for good', (
      tester,
    ) async {
      final group = _Group();
      final activity = ValueNotifier(true);
      final eligibility = AssistantHostEligibility(group, activity);
      await tester.pumpWidget(_cards(group, eligibility, activity));
      await _flush(tester);
      expect(_anyMenu, findsNWidgets(3));
      group.accounts.add('another-account');
      expect(eligibility.value, isFalse, reason: 'synchronously');
      await _flush(tester);
      expect(_anyMenu, findsNothing);
      expect(group.groupListeners, 0);
      final calls = group.activeCalls;
      group.setGroup(_groupA, _hostGroup);
      eligibility.refresh();
      activity.value = false;
      activity.value = true;
      await _flush(tester);
      expect(eligibility.value, isFalse);
      expect(_anyMenu, findsNothing);
      expect(group.activeCalls, calls);
      await tester.pumpWidget(const SizedBox());
      eligibility.dispose();
      activity.dispose();
      await group.close();
    });

    testWidgets(
      'backgrounding releases the shared watch; resuming looks up once',
      (tester) async {
        final group = _Group();
        final activity = AssistantGroupActivity(group)..setDestination(null);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        expect(group.activeCalls, 1);

        activity.didChangeAppLifecycleState(AppLifecycleState.paused);
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        expect(eligibility.value, isFalse);
        expect(group.groupListeners, 0);
        expect(group.selectionListeners, 0);

        activity.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await _flush(tester);
        await _flush(tester);
        expect(_anyMenu, findsNWidgets(3));
        expect(group.activeCalls, 2);
        expect(group.groupListeners, 1);
        expect(group.exactCalls, isEmpty);
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets('stale selections follow the latest card', (tester) async {
      final group = _Group()..statusState = 'stale';
      final activity = ValueNotifier(true);
      final eligibility = AssistantHostEligibility(group, activity);
      await tester.pumpWidget(_cards(group, eligibility, activity));
      await _flush(tester);
      group.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await _flush(tester);
      await _flush(tester);
      expect(_anyMenu, findsNWidgets(3), reason: 'stale, not confirmed');
      group.statusState = 'none';
      group.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await _flush(tester);
      await _flush(tester);
      expect(_anyMenu, findsNothing, reason: 'unreadable and not stale');
      await tester.pumpWidget(const SizedBox());
      eligibility.dispose();
      activity.dispose();
      await group.close();
    });

    testWidgets(
      'the server still decides when tapped; losing eligibility mid-check never selects',
      (tester) async {
        final group = _Group();
        final activity = ValueNotifier(true);
        final eligibility = AssistantHostEligibility(group, activity);
        await tester.pumpWidget(_cards(group, eligibility, activity));
        await _flush(tester);

        group.respond = (_) => Future.error(
          FirebaseFunctionsException(
            code: 'permission-denied',
            message: 'not host',
          ),
        );
        await tester.tap(_menu('he-place-1'));
        await _settle(tester);
        expect(
          find.text('Only the host of an open group can select restaurants.'),
          findsOneWidget,
        );
        expect(find.text('Select for Group'), findsNothing);
        ScaffoldMessenger.of(
          tester.element(_action('he-place-1')),
        ).removeCurrentSnackBar();
        await _settle(tester);

        final check = Completer<Map<String, dynamic>>();
        group.respond = (_) => check.future;
        await tester.tap(_menu('he-place-2'));
        await _flush(tester);
        group.setGroup(_groupA, {..._hostGroup, 'hostUid': 'other'});
        await _flush(tester);
        expect(_anyMenu, findsNothing);
        check.complete({
          'generationId': 'he-gen',
          'messageId': 'he-message',
          'groupVersion': 3,
          'hasUnknownDietaryRequirements': false,
          'confirmed': false,
        });
        await _settle(tester);
        expect(find.text('Select for Group'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);

        group.respond = null;
        group.setGroup(_groupA, _hostGroup);
        await _flush(tester);
        await _selectFor(tester, 'he-place-3');
        expect(group.requests.single.placeId, 'he-place-3');
        expect(group.requests, hasLength(1));
        await tester.pumpWidget(const SizedBox());
        eligibility.dispose();
        activity.dispose();
        await group.close();
      },
    );

    testWidgets(
      'on screen: latest-only chats skip the shared lookup and every card follows host status',
      (tester) async {
        final group = _Group();
        final client = await _open(
          tester,
          page(sessionA, revision: 2, from: 1, to: 2),
          group,
          onOpenGroup: () {},
        );
        await _send(
          tester,
          client,
          _live(
            3,
            'sc-place-a',
            messageId: 'sc-message-a',
            generationId: 'g-a',
          ),
        );
        expect(_anyMenu, findsOneWidget);
        expect(
          group.activeCalls,
          group.exactCalls.length,
          reason: 'only the latest card\'s own checks; no shared lookup',
        );
        await _send(
          tester,
          client,
          _live(
            4,
            'sc-place-b',
            messageId: 'sc-message-b',
            generationId: 'g-b',
          ),
        );
        expect(_anyMenu, findsNWidgets(2));
        expect(
          group.activeCalls,
          group.exactCalls.length + 1,
          reason: 'one shared lookup once an earlier card exists',
        );
        group.setGroup(_groupA, {..._hostGroup, 'hostUid': 'other'});
        await _settle(tester);
        expect(_anyMenu, findsNothing, reason: 'latest and earlier alike');
        group.setGroup(_groupA, _hostGroup);
        await _settle(tester);
        expect(_anyMenu, findsNWidgets(2));
        expect(find.text('80% Match'), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
        await group.close();
      },
    );
  });
}

List<String> ids3(String prefix) => [
  for (var i = 1; i <= 3; i++) '$prefix-place-$i',
];
