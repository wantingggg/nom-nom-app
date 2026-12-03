import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
