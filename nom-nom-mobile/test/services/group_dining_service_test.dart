import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:nom_nom_mobile/services/group_selection_request.dart';
import 'package:nom_nom_mobile/services/assistant_group_selection_request.dart';
import 'package:nom_nom_mobile/services/group_vote_request.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'assistant selection reuses request metadata and rejects wrong place details',
    () async {
      final calls = <Map<String, dynamic>>[];
      final service = GroupDiningService(
        currentUserId: () => 'host',
        votingTransport: (_, _, data) async {
          calls.add(Map.of(data));
          if (data['action'] == 'selectAssistant') {
            return {
              'selectionId': 'selected',
              'source': 'assistant',
              'unchanged': false,
            };
          }
          if (data['action'] == 'revalidateAssistant') {
            return {'state': 'valid'};
          }
          return {
            'selectionId': 'selected',
            'placeId': 'wrong',
            'source': 'assistant',
            'detailsStatus': 'unavailable',
            'details': null,
          };
        },
      );
      final request = AssistantGroupSelectionRequest(
        groupId: 'group',
        sessionId: 'session',
        generationId: 'generation',
        messageId: 'message',
        placeId: 'place',
        groupVersion: 3,
        expectedSelectionId: null,
      );
      await service.selectAssistantRestaurant(request);
      await service.selectAssistantRestaurant(request);
      expect(calls[0], calls[1]);
      expect(calls[0]['requestId'], hasLength(32));
      expect(
        (await service.revalidateAssistant('group', 'selected'))['state'],
        'valid',
      );
      await expectLater(
        service.readAssistantPlace('group', 'selected', 'place'),
        throwsStateError,
      );
    },
  );

  test('pending selection is not treated as absent', () async {
    final service = GroupDiningService(
      currentUserId: () => 'host',
      votingTransport: (_, _, _) async => {'state': 'pending'},
    );
    expect((await service.selectionStatus('group'))['state'], 'pending');
    await expectLater(service.currentSelection('group'), throwsStateError);
  });

  test(
    'assistant context sends the card session revision and exact place',
    () async {
      final service = GroupDiningService(
        currentUserId: () => 'host',
        votingTransport: (_, _, data) async {
          expect(data, {
            'action': 'assistantContext',
            'groupId': 'group',
            'sessionId': 'session',
            'sessionRevision': 7,
            'placeId': 'place',
          });
          return {
            'generationId': 'generation',
            'messageId': 'message',
            'groupVersion': 2,
            'hasUnknownDietaryRequirements': true,
            'confirmed': false,
          };
        },
      );
      final context = await service.assistantSelectionContext(
        groupId: 'group',
        sessionId: 'session',
        sessionRevision: 7,
        placeId: 'place',
      );
      expect(context['hasUnknownDietaryRequirements'], isTrue);
    },
  );

  test(
    'selection sends stable request metadata and validates response',
    () async {
      final calls = <Map<String, dynamic>>[];
      final service = GroupDiningService(
        currentUserId: () => 'member',
        votingTransport: (region, name, data) async {
          expect(region, 'asia-southeast1');
          expect(name, 'groupVotingV1');
          calls.add(Map.of(data));
          return {
            'selectionId': 'selected',
            'generationId': 'gen',
            'groupVersion': 2,
          };
        },
      );
      final request = GroupSelectionRequest(
        groupId: 'group',
        placeId: 'place',
        generationId: 'gen',
        groupVersion: 2,
        expectedSelectionId: null,
      );
      await service.selectRestaurant(request);
      await service.selectRestaurant(request);
      expect(calls[0], calls[1]);
      expect(calls[0]['requestId'], hasLength(32));
      expect(calls[0]['expectedSelectionId'], isNull);
    },
  );

  test('selection rejects a response after an account switch', () async {
    var uid = 'a';
    final pending = Completer<Object?>();
    final service = GroupDiningService(
      currentUserId: () => uid,
      votingTransport: (_, _, _) => pending.future,
    );
    final request = GroupSelectionRequest(
      groupId: 'group',
      placeId: 'place',
      generationId: 'gen',
      groupVersion: 2,
      expectedSelectionId: null,
    );
    final response = service.selectRestaurant(request);
    uid = 'b';
    pending.complete({
      'selectionId': 'selected',
      'generationId': 'gen',
      'groupVersion': 2,
    });
    await expectLater(response, throwsStateError);
  });

  test(
    'selection status distinguishes valid, stale, absent and errors',
    () async {
      var status = <String, dynamic>{'state': 'stale'};
      final service = GroupDiningService(
        currentUserId: () => 'member',
        votingTransport: (region, name, data) async {
          expect(name, 'groupVotingV1');
          expect(data, {'action': 'status', 'groupId': 'group'});
          return status;
        },
      );
      expect(await service.currentSelection('group'), isNull);
      status = {'state': 'none'};
      expect(await service.currentSelection('group'), isNull);
      status = {
        'state': 'valid',
        'selection': {'selectionId': 's'},
      };
      expect((await service.currentSelection('group'))?['selectionId'], 's');
      status = {'state': 'unknown'};
      await expectLater(service.currentSelection('group'), throwsStateError);
    },
  );

  test(
    'same account logout and login invalidates pending status and selection',
    () async {
      var uid = 'a';
      final events = StreamController<String?>.broadcast(sync: true);
      final pending = <Completer<Object?>>[];
      final service = GroupDiningService(
        currentUserId: () => uid,
        accountChangesStream: events.stream,
        votingTransport: (_, _, _) {
          final completer = Completer<Object?>();
          pending.add(completer);
          return completer.future;
        },
      );
      final request = GroupSelectionRequest(
        groupId: 'group',
        placeId: 'place',
        generationId: 'gen',
        groupVersion: 2,
        expectedSelectionId: null,
      );
      final selection = service.selectRestaurant(request);
      final status = service.selectionStatus('group');
      uid = '';
      events.add(null);
      uid = 'a';
      events.add('a');
      pending[0].complete({
        'selectionId': 's',
        'generationId': 'gen',
        'groupVersion': 2,
      });
      pending[1].complete({'state': 'none'});
      await expectLater(selection, throwsStateError);
      await expectLater(status, throwsStateError);
      await events.close();
    },
  );

  test(
    'voting adapter sends the exact revision and confirmation contracts',
    () async {
      final calls = <Map<String, dynamic>>[];
      final service = GroupDiningService(
        currentUserId: () => 'member',
        votingTransport: (region, name, data) async {
          expect(region, 'asia-southeast1');
          expect(name, 'groupVotingV1');
          calls.add(Map.of(data));
          return data['action'] == 'vote'
              ? {'selectionId': 's', 'voteRevision': 3}
              : {'selectionId': 's', 'state': 'confirmed'};
        },
      );
      final request = GroupVoteRequest(
        groupId: 'group',
        selectionId: 's',
        vote: 'yes',
        expectedVoteRevision: 2,
        requestId: 'request-000000001',
      );
      await service.vote(request);
      await service.vote(request);
      await service.confirmRestaurant('group', 's');
      expect(calls[0], calls[1]);
      expect(calls[0], {
        'action': 'vote',
        'groupId': 'group',
        'selectionId': 's',
        'vote': 'yes',
        'expectedVoteRevision': 2,
        'expectedVotingRound': 0,
        'requestId': 'request-000000001',
      });
      expect(calls[2], {
        'action': 'confirm',
        'groupId': 'group',
        'selectionId': 's',
      });
    },
  );

  test(
    'vote and confirmation responses from a previous same-account session are rejected',
    () async {
      final events = StreamController<String?>.broadcast(sync: true);
      var uid = 'a';
      final pending = <Completer<Object?>>[];
      final service = GroupDiningService(
        currentUserId: () => uid,
        accountChangesStream: events.stream,
        votingTransport: (_, _, _) {
          final c = Completer<Object?>();
          pending.add(c);
          return c.future;
        },
      );
      final vote = service.vote(
        GroupVoteRequest(
          groupId: 'group',
          selectionId: 's',
          vote: 'yes',
          expectedVoteRevision: 0,
        ),
      );
      final confirm = service.confirmRestaurant('group', 's');
      uid = '';
      events.add(null);
      uid = 'a';
      events.add('a');
      pending[0].complete({'selectionId': 's', 'voteRevision': 1});
      pending[1].complete({'selectionId': 's', 'state': 'confirmed'});
      await expectLater(vote, throwsStateError);
      await expectLater(confirm, throwsStateError);
      await events.close();
    },
  );

  test('reopen and confirmation include the current voting round', () async {
    final calls = <Map<String, dynamic>>[];
    final service = GroupDiningService(
      currentUserId: () => 'host',
      votingTransport: (_, _, data) async {
        calls.add(Map.of(data));
        return data['action'] == 'reopen'
            ? {'selectionId': 's', 'state': 'voting', 'votingRound': 4}
            : {'selectionId': 's', 'state': 'confirmed'};
      },
    );
    await service.reopenVoting('group', 's', 3, 'reopen-request-123');
    await service.confirmVotingRound('group', 's', 4);
    expect(calls.first, {
      'action': 'reopen',
      'groupId': 'group',
      'selectionId': 's',
      'expectedVotingRound': 3,
      'requestId': 'reopen-request-123',
    });
    expect(calls.last, {
      'action': 'confirm',
      'groupId': 'group',
      'selectionId': 's',
      'expectedVotingRound': 4,
    });
  });

  test('remembered group operations keep the initiating account key', () async {
    SharedPreferences.setMockInitialValues({
      'group_dining_active_a': 'old-a',
      'group_dining_active_b': 'keep-b',
    });
    var uid = 'a';
    final service = GroupDiningService(currentUserId: () => uid);
    final removal = service.remember(null);
    uid = 'b';
    await removal;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('group_dining_active_a'), isNull);
    expect(prefs.getString('group_dining_active_b'), 'keep-b');

    uid = 'a';
    await service.remember('new-a');
    final read = service.savedGroup();
    uid = 'b';
    expect(await read, 'new-a');
  });
  test(
    'adapter sends exact action payloads to the regional callable',
    () async {
      final calls = <Map<String, dynamic>>[];
      final service = GroupDiningService(
        currentUserId: () => 'member',
        recommendationTransport: (region, name, data) async {
          calls.add({'region': region, 'name': name, 'data': data});
          return data['action'] == 'read'
              ? {
                  'status': 'no_eligible_candidates',
                  'mainResults': [
                    {'matchPercent': null},
                  ],
                }
              : {'state': data['action'] == 'status' ? 'stale' : 'ready'};
        },
      );
      for (final action in ['generate', 'status', 'read']) {
        final result = await service.recommendations(action, 'group-id');
        if (action == 'status') expect(result['state'], 'stale');
        if (action == 'read') {
          expect(result['status'], 'no_eligible_candidates');
          expect((result['mainResults'] as List).first['matchPercent'], isNull);
          expect(result['alternatives'], isNull);
        }
      }
      expect(calls, [
        for (final action in ['generate', 'status', 'read'])
          {
            'region': 'asia-southeast1',
            'name': 'groupRecommendationsV1',
            'data': {'action': action, 'groupId': 'group-id'},
          },
      ]);
    },
  );

  test(
    'adapter propagates callable errors and rejects invalid responses',
    () async {
      final service = GroupDiningService(
        currentUserId: () => 'member',
        recommendationTransport: (_, _, _) async =>
            throw FirebaseFunctionsException(
              code: 'permission-denied',
              message: 'test',
            ),
      );
      await expectLater(
        service.recommendations('read', 'group-id'),
        throwsA(
          isA<FirebaseFunctionsException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
      final invalid = GroupDiningService(
        currentUserId: () => 'member',
        recommendationTransport: (_, _, _) async => null,
      );
      await expectLater(
        invalid.recommendations('read', 'group-id'),
        throwsStateError,
      );
    },
  );
}
