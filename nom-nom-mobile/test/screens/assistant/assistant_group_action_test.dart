// ignore_for_file: subtype_of_sealed_class
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';
import 'package:nom_nom_mobile/screens/assistant/assistant_screen.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/services/assistant_group_selection_request.dart';

class _Meta implements SnapshotMetadata {
  @override
  bool get isFromCache => false;
  @override
  bool get hasPendingWrites => false;
}

class _Doc implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.value);
  final Map<String, dynamic>? value;
  @override
  Map<String, dynamic>? data() => value;
  @override
  SnapshotMetadata get metadata => _Meta();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Service extends GroupDiningService {
  _Service() : super(currentUserId: () => 'host');
  final groups =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final selections =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
        sync: true,
      );
  final accounts = StreamController<String?>.broadcast(sync: true);
  Map<String, dynamic> status = {'state': 'none'};
  bool enabled = true;
  bool unknown = false;
  bool host = true;
  bool failStatus = false;
  bool staleCard = false;
  bool confirmed = false;
  String? active = '12345678901234567890';
  Completer<Map<String, dynamic>>? pending;
  final requests = <AssistantGroupSelectionRequest>[];
  @override
  Stream<String?> get accountChanges => accounts.stream;
  @override
  Future<String?> activeGroup() async => active;
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String id) =>
      groups.stream;
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> selection(String id) =>
      selections.stream;
  @override
  Future<String> groupName(String id) async => 'Lunch Group';
  @override
  Future<Map<String, dynamic>> selectionStatus(String id) async {
    if (failStatus) {
      throw FirebaseFunctionsException(
        code: 'permission-denied',
        message: 'Denied',
      );
    }
    return status;
  }

  @override
  Future<Map<String, dynamic>> assistantSelectionContext({
    required String groupId,
    required String sessionId,
    required int sessionRevision,
    required String placeId,
  }) async {
    if (!enabled || !host || staleCard) {
      throw FirebaseFunctionsException(
        code: 'unavailable',
        message: 'Unavailable',
      );
    }
    return {
      'generationId': 'generation',
      'messageId': 'message',
      'groupVersion': 1,
      'hasUnknownDietaryRequirements': unknown,
      'confirmed': confirmed,
    };
  }

  @override
  Future<Map<String, dynamic>> selectAssistantRestaurant(
    AssistantGroupSelectionRequest request,
  ) {
    requests.add(request);
    return pending?.future ??
        Future.value({
          'selectionId': 'new',
          'source': 'assistant',
          'unchanged': false,
        });
  }

  Future<void> close() async {
    await groups.close();
    await selections.close();
    await accounts.close();
  }
}

final item = RecommendationResultItem.fromJson({
  'restaurant': {
    'placeId': 'place-alpha',
    'name': 'Fictional Cafe',
    'latitude': 3.0,
    'longitude': 101.0,
  },
  'cuisineEvidence': <Object>[],
  'priceAssessments': <Object>[],
  'explanations': <Object>[],
  'caveats': <Object>[],
});
Future<void> _mount(
  WidgetTester tester,
  _Service service, {
  VoidCallback? onOpen,
  ValueNotifier<int>? refresh,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AssistantGroupAction(
          service: service,
          sessionId: 'session',
          revision: 1,
          item: item,
          onOpenGroup: onOpen,
          refreshSignal: refresh,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  service.groups.add(
    _Doc({
      'status': 'open',
      'hostUid': 'host',
      'memberCount': 2,
      'name': 'Lunch Group',
    }),
  );
  await tester.pump();
  service.selections.add(_Doc(null));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'host menu opens confirmation with dietary warning and cancel preserves selection',
    (tester) async {
      final service = _Service()..unknown = true;
      await _mount(tester, service);
      expect(find.byTooltip('More actions'), findsOneWidget);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Some group dietary requirements are unknown'),
        findsOneWidget,
      );
      expect(find.textContaining('Lunch Group'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('disabled and non-host contexts remain hidden', (tester) async {
    for (final disabled in [true, false]) {
      final service = _Service()
        ..enabled = !disabled
        ..host = disabled;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    }
  });
  testWidgets(
    'stale listener denial uses status and successful selection opens group',
    (tester) async {
      final service = _Service()..status = {'state': 'stale'};
      var navigated = 0;
      await _mount(tester, service, onOpen: () => navigated++);
      service.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('More actions'), findsOneWidget);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group').last);
      await tester.pumpAndSettle();
      expect(service.requests.single.expectedSelectionId, isNull);
      expect(navigated, 1);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets(
    'previous authentication session cannot navigate after selection',
    (tester) async {
      final service = _Service()..pending = Completer<Map<String, dynamic>>();
      var navigated = 0;
      await _mount(tester, service, onOpen: () => navigated++);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group').last);
      await tester.pump();
      service.accounts.add(null);
      service.accounts.add('host');
      service.pending!.complete({
        'selectionId': 'new',
        'source': 'assistant',
        'unchanged': false,
      });
      await tester.pumpAndSettle();
      expect(navigated, 0);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('permission failure is not mistaken for a stale selection', (
    tester,
  ) async {
    final service = _Service()..failStatus = true;
    await _mount(tester, service);
    service.selections.addError(
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('returning to assistant refreshes disabled feature eligibility', (
    tester,
  ) async {
    final service = _Service();
    final refresh = ValueNotifier(0);
    await _mount(tester, service, refresh: refresh);
    expect(find.byTooltip('More actions'), findsOneWidget);
    service.enabled = false;
    refresh.value++;
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('More actions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    refresh.dispose();
    await service.close();
  });
  testWidgets('group closure hides the action', (tester) async {
    final service = _Service();
    await _mount(tester, service);
    service.groups.add(
      _Doc({'status': 'closed', 'hostUid': 'host', 'memberCount': 2}),
    );
    await tester.pump();
    expect(find.byTooltip('More actions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('group change during selection cannot navigate to another room', (
    tester,
  ) async {
    final service = _Service()..pending = Completer<Map<String, dynamic>>();
    var navigated = 0;
    await _mount(tester, service, onOpen: () => navigated++);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select for Group').last);
    await tester.pump();
    service.active = 'new-group';
    service.pending!.complete({
      'selectionId': 'new',
      'source': 'assistant',
      'unchanged': false,
    });
    await tester.pumpAndSettle();
    expect(navigated, 0);
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets('replacement warns and sends the current selection ID', (
    tester,
  ) async {
    final service = _Service()
      ..status = {
        'state': 'valid',
        'selection': {
          'selectionId': 'old',
          'placeId': 'place-other',
          'state': 'voting',
        },
      };
    await _mount(tester, service);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    expect(find.textContaining('reset the current votes'), findsOneWidget);
    await tester.tap(find.text('Select for Group').last);
    await tester.pumpAndSettle();
    expect(service.requests.single.expectedSelectionId, 'old');
    await tester.pumpWidget(const SizedBox());
    await service.close();
  });
  testWidgets(
    'same restaurant sends its existing selection ID without a reset warning',
    (tester) async {
      final service = _Service()
        ..status = {
          'state': 'valid',
          'selection': {
            'selectionId': 'old',
            'placeId': 'place-alpha',
            'state': 'voting',
          },
        };
      await _mount(tester, service);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      expect(find.textContaining('reset the current votes'), findsNothing);
      await tester.tap(find.text('Select for Group').last);
      await tester.pumpAndSettle();
      expect(service.requests.single.expectedSelectionId, 'old');
      await tester.pumpWidget(const SizedBox());
      await service.close();
    },
  );
  testWidgets('stale recommendation and confirmed selection hide the action', (
    tester,
  ) async {
    for (final stale in [true, false]) {
      final service = _Service()
        ..staleCard = stale
        ..confirmed = !stale;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More actions'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.close();
    }
  });
  testWidgets(
    'successful selection switches the persistent shell to Group Dining',
    (tester) async {
      final service = _Service();
      final destination = ValueNotifier<int?>(null);
      await tester.pumpWidget(
        MaterialApp(
          home: PersistentNavigationShell(
            selectionRequest: destination,
            directory: const Text('Directory state'),
            groupBuilder: (_) => const Text('Group room'),
            assistantBuilder: (_) => AssistantGroupAction(
              service: service,
              sessionId: 's',
              revision: 1,
              item: item,
              onOpenGroup: () => destination.value = 1,
            ),
            favouritesBuilder: (_) => const Text('Favourites'),
            profileBuilder: (_) => const Text('Profile'),
            onDestinationChanged: (_, _) {},
          ),
        ),
      );
      destination.value = 2;
      await tester.pump();
      await tester.pump();
      service.groups.add(
        _Doc({'status': 'open', 'hostUid': 'host', 'memberCount': 2}),
      );
      await tester.pump();
      service.selections.add(_Doc(null));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select for Group').last);
      await tester.pumpAndSettle();
      expect(find.text('Group room'), findsOneWidget);
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      destination.dispose();
      await service.close();
    },
  );
}
