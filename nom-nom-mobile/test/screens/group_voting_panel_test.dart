import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_voting_panel.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/services/group_vote_request.dart';

class VotingService implements GroupDiningService {
  String currentUid = 'host';
  final requests = <GroupVoteRequest>[];
  int confirmations = 0;
  Completer<Map<String, dynamic>>? pending;
  bool fail = false;
  @override
  String get uid => currentUid;
  @override
  Future<Map<String, dynamic>> vote(GroupVoteRequest request) async {
    requests.add(request);
    if (fail) throw StateError('conflict');
    return pending?.future ??
        {
          'selectionId': request.selectionId,
          'voteRevision': request.expectedVoteRevision + 1,
        };
  }

  @override
  Future<Map<String, dynamic>> confirmRestaurant(
    String groupId,
    String selectionId,
  ) async {
    confirmations++;
    return {'selectionId': selectionId, 'state': 'confirmed'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const members = [
    {'id': 'host', 'name': 'Host'},
    {'id': 'guest', 'name': 'Guest'},
  ];
  Widget panel(VotingService service, Map selection, {bool isHost = true}) =>
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupVotingPanel(
              service: service,
              groupId: 'group',
              selection: selection,
              members: members,
              isHost: isHost,
            ),
          ),
        ),
      );
  testWidgets('shows pending and submits once without optimistic vote', (
    tester,
  ) async {
    final service = VotingService()..pending = Completer();
    await tester.pumpWidget(
      panel(service, {'selectionId': 's', 'state': 'voting', 'votes': {}}),
    );
    expect(find.text('0/2 voted'), findsOneWidget);
    expect(find.text('0 Yes  ·  0 No  ·  2 Pending'), findsOneWidget);
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(service.requests, hasLength(1));
    expect(service.requests.single.expectedVoteRevision, 0);
    expect(find.text('0/2 voted'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.ancestor(
              of: find.text('No'),
              matching: find.byType(OutlinedButton),
            ),
          )
          .onPressed,
      isNull,
    );
    service.pending!.complete({'selectionId': 's', 'voteRevision': 1});
    await tester.pump();
  });
  testWidgets(
    'tie blocks confirmation, majority permits host only and confirmed hides voting',
    (tester) async {
      final service = VotingService();
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'yes', 'guest': 'no'},
        }),
      );
      expect(find.text('1 Yes  ·  1 No  ·  0 Pending'), findsOneWidget);
      expect(
        find.text(
          'Majority approval not reached. Please consider another restaurant.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirm Restaurant'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'yes', 'guest': 'yes'},
        }),
      );
      expect(find.text('Majority approval reached.'), findsOneWidget);
      await tester.ensureVisible(find.text('Confirm Restaurant'));
      await tester.tap(find.text('Confirm Restaurant'));
      await tester.pump();
      expect(service.confirmations, 1);
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'yes', 'guest': 'yes'},
        }, isHost: false),
      );
      expect(find.text('Waiting for the host to confirm.'), findsOneWidget);
      expect(find.text('Confirm Restaurant'), findsNothing);
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'confirmed',
          'votes': {'host': 'yes', 'guest': 'yes'},
        }),
      );
      expect(find.text('Restaurant confirmed by the host.'), findsOneWidget);
      expect(find.text('Would you like to dine here?'), findsNothing);
      expect(find.text('2/2 voted'), findsOneWidget);
    },
  );
  testWidgets('retry keeps metadata and uses authoritative revision', (
    tester,
  ) async {
    final service = VotingService()..fail = true;
    await tester.pumpWidget(
      panel(service, {
        'selectionId': 's',
        'state': 'voting',
        'votes': {'host': 'no'},
        'voteRevisions': {'host': 4},
      }),
    );
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(
      find.text('Unable to save your vote. Refresh and try again.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(service.requests, hasLength(2));
    expect(service.requests.first.requestId, service.requests.last.requestId);
    expect(service.requests.last.expectedVoteRevision, 4);
  });
  testWidgets(
    'simulated host and member see updates and confirmation consistently',
    (tester) async {
      final host = VotingService();
      final guest = VotingService()..currentUid = 'guest';
      Widget clients(Map selection) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                GroupVotingPanel(
                  key: const ValueKey('host'),
                  service: host,
                  groupId: 'group',
                  selection: selection,
                  members: members,
                  isHost: true,
                ),
                GroupVotingPanel(
                  key: const ValueKey('guest'),
                  service: guest,
                  groupId: 'group',
                  selection: selection,
                  members: members,
                  isHost: false,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(
        clients({
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'yes', 'guest': 'no'},
        }),
      );
      expect(find.text('1 Yes  ·  1 No  ·  0 Pending'), findsNWidgets(2));
      await tester.pumpWidget(
        clients({
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'yes', 'guest': 'yes'},
        }),
      );
      expect(find.text('2 Yes  ·  0 No  ·  0 Pending'), findsNWidgets(2));
      await tester.pumpWidget(
        clients({
          'selectionId': 's',
          'state': 'confirmed',
          'votes': {'host': 'yes', 'guest': 'yes'},
        }),
      );
      expect(find.text('Restaurant confirmed by the host.'), findsNWidgets(2));
      await tester.pumpWidget(
        clients({'selectionId': 'new', 'state': 'voting', 'votes': {}}),
      );
      expect(find.text('0 Yes  ·  0 No  ·  2 Pending'), findsNWidgets(2));
    },
  );
  testWidgets('pending vote cannot show errors after session invalidation', (
    tester,
  ) async {
    final service = VotingService()..pending = Completer();
    var activeSession = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupVotingPanel(
            service: service,
            groupId: 'group',
            selection: const {
              'selectionId': 's',
              'state': 'voting',
              'votes': {},
            },
            members: members,
            isHost: true,
            sessionIsCurrent: () => activeSession,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Yes'));
    await tester.pump();
    activeSession = false;
    service.pending!.completeError(StateError('session ended'));
    await tester.pump();
    expect(
      find.text('Unable to save your vote. Refresh and try again.'),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'revision conflict allows a new vote after an authoritative update',
    (tester) async {
      final service = VotingService()..fail = true;
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'no'},
          'voteRevisions': {'host': 1},
        }),
      );
      await tester.tap(find.text('Yes'));
      await tester.pump();
      expect(
        find.text('Unable to save your vote. Refresh and try again.'),
        findsOneWidget,
      );
      service.fail = false;
      await tester.pumpWidget(
        panel(service, {
          'selectionId': 's',
          'state': 'voting',
          'votes': {'host': 'no'},
          'voteRevisions': {'host': 2},
        }),
      );
      await tester.tap(find.text('Yes'));
      await tester.pump();
      expect(service.requests.last.expectedVoteRevision, 2);
      expect(
        service.requests.last.requestId,
        isNot(service.requests.first.requestId),
      );
    },
  );
}
