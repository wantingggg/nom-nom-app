import 'package:nom_nom_mobile/widgets/nom_nom_confirmation_dialog.dart';
import 'package:nom_nom_mobile/widgets/restaurant_photo_fallback.dart';
// Synthetic snapshot doubles exercise stream ordering without production data.
// ignore_for_file: subtype_of_sealed_class
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_matching_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/selected_restaurant_card.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/services/group_selection_request.dart';
import 'package:nom_nom_mobile/services/group_vote_request.dart';
import 'package:nom_nom_mobile/services/invite_sharing.dart';
import 'package:nom_nom_mobile/screens/home/home_screen.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';

const id = '12345678901234567890';

class RouteCapture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

class Meta implements SnapshotMetadata {
  Meta({this.fromCache = false});
  final bool fromCache;
  @override
  bool get isFromCache => fromCache;
  @override
  bool get hasPendingWrites => false;
}

class Doc implements QueryDocumentSnapshot<Map<String, dynamic>> {
  Doc(this.id, this.value);
  @override
  final String id;
  final Map<String, dynamic> value;
  @override
  Map<String, dynamic> data() => value;
  @override
  SnapshotMetadata get metadata => Meta();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class GroupDoc implements DocumentSnapshot<Map<String, dynamic>> {
  GroupDoc(this.value, {this.fromCache = false});
  final Map<String, dynamic> value;
  final bool fromCache;
  @override
  Map<String, dynamic> data() => value;
  @override
  SnapshotMetadata get metadata => Meta(fromCache: fromCache);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class Members implements QuerySnapshot<Map<String, dynamic>> {
  Members(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  @override
  SnapshotMetadata get metadata => Meta();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeService implements GroupDiningService {
  final accounts = StreamController<String?>.broadcast(sync: true);
  @override
  Stream<String?> get accountChanges => accounts.stream;
  Map<String, dynamic> selectionStatusResult = {'state': 'stale'};
  int selectionStatusCalls = 0;
  int assistantRevalidations = 0;
  final assistantPlaceRequests = <String>[];
  @override
  Future<Map<String, dynamic>> readAssistantPlace(
    String groupId,
    String selectionId,
    String expectedPlaceId,
  ) async {
    assistantPlaceRequests.add(expectedPlaceId);
    return {
      'selectionId': selectionId,
      'placeId': expectedPlaceId,
      'source': 'assistant',
      'detailsStatus': 'current',
      'details': {
        'placeId': expectedPlaceId,
        'name': 'Fictional Cafe',
        'address': '',
        'latitude': 3.0,
        'longitude': 101.0,
        'types': <String>[],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> revalidateAssistant(
    String groupId,
    String selectionId,
  ) async {
    assistantRevalidations++;
    return {'state': 'valid'};
  }

  @override
  Future<Map<String, dynamic>> selectionStatus(String id) async {
    selectionStatusCalls++;
    return selectionStatusResult;
  }

  final selections =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> selection(String id) =>
      selections.stream;
  Map<String, dynamic>? selectedRestaurant;
  Object? selectionFailure;
  final selectedRequests = <GroupSelectionRequest>[];
  Completer<Map<String, dynamic>>? selectionPending;
  Completer<Map<String, dynamic>>? votePending;
  final voteRequests = <GroupVoteRequest>[];
  @override
  Future<Map<String, dynamic>> vote(GroupVoteRequest request) {
    voteRequests.add(request);
    return votePending?.future ??
        Future.value({
          'selectionId': request.selectionId,
          'voteRevision': request.expectedVoteRevision + 1,
        });
  }

  @override
  Future<Map<String, dynamic>?> currentSelection(String id) async {
    if (selectionFailure != null) throw selectionFailure!;
    return selectedRestaurant;
  }

  @override
  Future<Map<String, dynamic>> selectRestaurant(
    GroupSelectionRequest request,
  ) async {
    selectedRequests.add(request);
    return selectionPending?.future ??
        {
          'selectionId': 'new',
          'generationId': request.generationId,
          'groupVersion': request.groupVersion,
        };
  }

  String currentUid = 'host';
  final groups =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();
  final people =
      StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
  final personal =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();
  final requests = <Map<String, dynamic>>[];
  final recommendationRequests = <String>[];
  Map<String, dynamic> recommendationStatus = {'state': 'idle'};
  Completer<Map<String, dynamic>>? pendingStatus;
  Map<String, dynamic> recommendationResults = {};
  final pendingReads = <Completer<Map<String, dynamic>>>[];
  Map<String, dynamic>? generationResult;
  Completer<void>? generation;
  bool failGeneration = false;
  Object? failure;
  String? remembered;
  String? activeId;
  Completer<String?>? activeLookup;
  Completer<String>? callResult;
  int activeCalls = 0;
  @override
  String get uid => currentUid;
  @override
  Future<String?> savedGroup() async => null;
  @override
  Future<String?> activeGroup() async {
    activeCalls++;
    return activeLookup == null ? activeId : activeLookup!.future;
  }

  @override
  Future<void> remember(String? group) async {
    remembered = group;
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> group(String groupId) =>
      groups.stream;
  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> members(String groupId) =>
      people.stream;
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> preferences(String groupId) =>
      personal.stream;
  @override
  Future<String> call(Map<String, dynamic> data) async {
    requests.add(data);
    if (failure != null) throw failure!;
    if (callResult != null) return callResult!.future;
    return id;
  }

  @override
  Future<Map<String, dynamic>> recommendations(String action, String id) async {
    recommendationRequests.add(action);
    if (action == 'status' && pendingStatus != null) {
      return pendingStatus!.future;
    }
    if (action == 'read' && pendingReads.isNotEmpty) {
      return pendingReads.removeAt(0).future;
    }
    if (failure != null) throw failure!;
    if (action == 'generate' && failGeneration) throw StateError('test');
    if (action == 'generate' && generation != null) await generation!.future;
    if (action == 'generate') recommendationStatus = {'state': 'ready'};
    return action == 'read'
        ? recommendationResults
        : action == 'generate' && generationResult != null
        ? generationResult!
        : recommendationStatus;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Map<String, dynamic> group({
  int count = 1,
  int ready = 0,
  bool all = false,
  String status = 'open',
}) => {
  'name': 'Dinner',
  'hostUid': 'host',
  'hostName': 'Aina',
  'code': 'A' * 32,
  'status': status,
  'memberCount': count,
  'readyCount': ready,
  'allReady': all,
  'version': 1,
};

Widget groupShell(FakeService service, {Key? key}) => MaterialApp(
  home: PersistentNavigationShell(
    key: key,
    directory: const Scaffold(body: Text('Directory test state')),
    groupBuilder: (_) => GroupDiningScreen(service: service, embedded: true),
    assistantBuilder: (_) => const Scaffold(body: Text('Assistant test state')),
    favouritesBuilder: (_) =>
        const Scaffold(body: Text('Favourites test state')),
    profileBuilder: (_) => const Scaffold(body: Text('Profile test state')),
    onDestinationChanged: (_, _) {},
  ),
);

/// Opens the leave confirmation and cancels it, which must send nothing, then
/// opens it again and confirms.
Future<void> confirmLeave(
  WidgetTester tester,
  String button,
  String confirm,
  FakeService service,
) async {
  Finder inDialog(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text));
  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final label in ['Cancel', confirm]) {
    await tester.tap(find.text(button));
    await settle();
    expect(find.byType(NomNomConfirmationDialog), findsOneWidget);
    expect(service.requests, isEmpty);
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    await tester.tap(inDialog(label));
    if (label == 'Cancel') {
      await settle();
      expect(find.byType(Dialog), findsNothing);
      expect(service.requests, isEmpty);
    }
  }
}

/// The Group Match icon only; the results page has another info icon.
final _groupMatchInfoIcon = find.byWidgetPredicate(
  (widget) =>
      widget is Icon &&
      widget.icon == Icons.info_outline_rounded &&
      widget.semanticLabel == 'Why this Group Match',
);

void main() {
  testWidgets(
    'group destination restores and retains its room, then host leaves to entry',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()..activeId = id;
      await tester.pumpWidget(groupShell(service));
      expect(find.text('Directory test state'), findsOneWidget);
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      service.groups.add(GroupDoc(group()));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': false}),
        ]),
      );
      await tester.pump();
      await tester.tap(find.text('AI Assistant'));
      await tester.pump();
      expect(find.text('Assistant test state'), findsOneWidget);
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      expect(service.activeCalls, 1);
      service.activeId = null;
      await confirmLeave(
        tester,
        'Close & Leave Group',
        'Close & Leave',
        service,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(service.requests.single, {'action': 'leave', 'groupId': id});
      expect(find.text('Host a Group'), findsOneWidget);
      expect(find.text('Directory'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets('group status polling pauses off-tab and resumes on return', (
    tester,
  ) async {
    final service = FakeService()..activeId = id;
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      service.recommendationRequests.where((value) => value == 'status').length,
      1,
    );
    await tester.tap(find.text('AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 12));
    expect(
      service.recommendationRequests.where((value) => value == 'status').length,
      1,
    );
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    expect(
      service.recommendationRequests.where((value) => value == 'status').length,
      2,
    );
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('group polling stops in background and after logout', (
    tester,
  ) async {
    final service = FakeService()..activeId = id;
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      service.recommendationRequests.where((v) => v == 'status').length,
      1,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 15));
    expect(
      service.recommendationRequests.where((v) => v == 'status').length,
      1,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(
      service.recommendationRequests.where((v) => v == 'status').length,
      2,
    );
    service.accounts.add(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(
      service.recommendationRequests.where((v) => v == 'status').length,
      2,
    );
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.accounts.close();
  });

  testWidgets(
    'in-flight group status does not overlap and refreshes on resume',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final service = FakeService()
        ..activeId = id
        ..pendingStatus = pending;
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      expect(
        service.recommendationRequests.where((v) => v == 'status').length,
        1,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(
        service.recommendationRequests.where((v) => v == 'status').length,
        1,
      );
      service.pendingStatus = null;
      pending.complete({'state': 'ready'});
      await tester.pump();
      await tester.pump();
      expect(
        service.recommendationRequests.where((v) => v == 'status').length,
        2,
      );
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
      await service.accounts.close();
    },
  );

  testWidgets(
    'joining from the embedded entry opens the room without replacing the shell',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService();
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pumpAndSettle();
      expect(find.text('Host a Group'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Enter 6-digit code'),
        '001234',
      );
      await tester.tap(find.text('Join Group'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(service.requests.single, {'action': 'join', 'code': '001234'});
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets('creating from the embedded entry opens the room', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter group name'),
      'Dinner',
    );
    await tester.tap(find.textContaining('Choose shared location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bandar Sunway').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single['action'], 'create');
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    expect(find.byType(PersistentNavigationShell), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('member leaves the embedded room and returns to entry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..currentUid = 'guest'
      ..activeId = id;
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group(count: 2)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
        Doc('guest', {'name': 'Mei', 'ready': false}),
      ]),
    );
    await tester.pump();
    service.activeId = null;
    await confirmLeave(tester, 'Leave Group', 'Leave Group', service);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {'action': 'leave', 'groupId': id});
    expect(find.text('Host a Group'), findsOneWidget);
    expect(find.byType(PersistentNavigationShell), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('a room closed by the host returns a member to the entry', (
    tester,
  ) async {
    final service = FakeService()
      ..currentUid = 'guest'
      ..activeId = id;
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group(count: 2)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
        Doc('guest', {'name': 'Mei', 'ready': false}),
      ]),
    );
    await tester.pump();
    service.groups.add(
      GroupDoc(group(count: 2, status: 'closed'), fromCache: true),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    expect(find.text('Checking group status...'), findsOneWidget);
    service.activeId = null;
    service.groups.add(GroupDoc(group(count: 2, status: 'closed')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Host a Group'), findsOneWidget);
    expect(service.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('new account starts with its own group entry state', (
    tester,
  ) async {
    final service = FakeService()..activeId = id;
    await tester.pumpWidget(
      groupShell(service, key: const ValueKey('account-a')),
    );
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    service.currentUid = 'other';
    service.activeId = null;
    await tester.pumpWidget(
      groupShell(service, key: const ValueKey('account-b')),
    );
    await tester.pump();
    await tester.tap(find.text('Group Dining'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupRoomScreen), findsNothing);
    expect(find.text('Host a Group'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets(
    'account switch during a join cannot open or remember the old room',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()..callResult = Completer<String>();
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Enter 6-digit code'),
        '001234',
      );
      await tester.tap(find.text('Join Group'));
      await tester.pump();
      service.currentUid = 'other';
      service.callResult!.complete(id);
      await tester.pumpAndSettle();
      expect(find.byType(GroupRoomScreen), findsNothing);
      expect(service.remembered, isNull);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets(
    'system back from group preferences returns to room and then Directory',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()..activeId = id;
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      service.groups.add(GroupDoc(group()));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': false}),
        ]),
      );
      await tester.pump();
      await tester.tap(find.text('Set Preferences'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      service.personal.add(GroupDoc(const {}));
      await tester.pump();
      expect(find.byType(GroupPreferencesScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Directory test state'), findsOneWidget);
      expect(service.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
      await service.personal.close();
    },
  );
  testWidgets(
    'group recommendations open within the destination and back returns to room',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()
        ..activeId = id
        ..recommendationStatus = {'state': 'ready'}
        ..recommendationResults = {
          'status': 'no_eligible_candidates',
          'mainResults': <dynamic>[],
          'alternatives': <dynamic>[],
        };
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pump();
      await tester.ensureVisible(find.text('View Recommendations'));
      await tester.pump();
      await tester.tap(find.text('View Recommendations'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GroupRecommendationsScreen), findsOneWidget);
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );
  testWidgets('members see outdated feedback but cannot regenerate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..currentUid = 'guest'
      ..recommendationStatus = {'state': 'stale', 'reason': 'preferences'};
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRoomScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    expect(find.text('Recommendations Outdated'), findsOneWidget);
    expect(
      find.text(
        'Group preferences or membership have changed. The host will need to generate new recommendations.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Waiting for the host to regenerate recommendations'),
      findsOneWidget,
    );
    expect(find.text('Generate Recommendations'), findsNothing);
    expect(find.text('Regenerate Recommendations'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets(
    'member readiness and matching status use host-specific guidance',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()..currentUid = 'guest';
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRoomScreen(service: service, groupId: id),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pump();
      expect(
        find.text('Waiting for the host to generate recommendations'),
        findsOneWidget,
      );
      expect(find.text('Generate Recommendations'), findsNothing);
      service.groups.add(GroupDoc(group(count: 2, ready: 1)));
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': false}),
        ]),
      );
      await tester.pump();
      expect(find.text('Waiting for all members to be ready'), findsOneWidget);
      service.recommendationStatus = {'state': 'ready'};
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('View Recommendations'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets(
    'one member cannot generate; stale reasons and recovery are visible',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()
        ..recommendationStatus = {'state': 'stale', 'reason': 'membership'};
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRoomScreen(service: service, groupId: id),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(ready: 1, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
        ]),
      );
      await tester.pump();
      expect(find.text('Recommendations Outdated'), findsNothing);
      expect(
        find.textContaining('Group preferences or membership have changed.'),
        findsNothing,
      );
      expect(
        find.text(
          'At least 2 members are required to generate group recommendations.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Regenerate Recommendations'),
            )
            .onPressed,
        isNull,
      );
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pump();
      expect(find.text('Recommendations Outdated'), findsOneWidget);
      expect(
        find.text(
          'Group preferences or membership have changed. Generate new recommendations for your group.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Regenerate Recommendations'),
            )
            .onPressed,
        isNotNull,
      );
      service.recommendationStatus = {
        'state': 'stale',
        'reason': 'preferences',
      };
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(
        find.text(
          'Group preferences or membership have changed. Generate new recommendations for your group.',
        ),
        findsOneWidget,
      );
      service.recommendationStatus = {'state': 'ready'};
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Recommendations Outdated'), findsNothing);
      expect(find.text('View Recommendations'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets(
    'confirmed single group result shows recommendation without percentage',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()..currentUid = 'guest';
      service.recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'historicalRankingAvailable': true,
        'mainResults': [
          {
            'placeId': 'place1',
            'historicalRank': 1,
            'matchPercent': null,
            'details': {
              'placeId': 'place1',
              'name': 'Only Cafe',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
        ],
        'alternatives': <dynamic>[],
      };
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRecommendationsScreen(
            service: service,
            groupId: id,
            favouriteLoader: () async => [],
          ),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(ready: 1, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recommended for your group'), findsOneWidget);
      expect(find.textContaining('Group Match:'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  test('single group label requires confirmed generation and ranking', () {
    final cards = [
      {'placeId': 'one', 'historicalRank': 1},
    ];
    final read = <String, dynamic>{
      'generationId': 'g',
      'groupVersion': 2,
      'historicalRankingAvailable': true,
    };
    expect(isConfirmedSingleGroupRecommendation(null, read, cards), isTrue);
    expect(
      isConfirmedSingleGroupRecommendation(null, {
        ...read,
        'historicalRankingAvailable': false,
      }, cards),
      isFalse,
    );
    expect(
      isConfirmedSingleGroupRecommendation(null, read, [
        ...cards,
        {'placeId': 'two'},
      ]),
      isFalse,
    );
    final generated = <String, dynamic>{
      'generationId': 'g',
      'groupVersion': 2,
      'mainResults': [
        {
          'restaurant': {'placeId': 'one'},
          'topsisRank': 1,
        },
      ],
      'alternatives': [],
    };
    expect(
      isConfirmedSingleGroupRecommendation(generated, {
        ...read,
        'historicalRankingAvailable': false,
      }, cards),
      isTrue,
    );
    expect(
      isConfirmedSingleGroupRecommendation(generated, {
        ...read,
        'generationId': 'other',
        'historicalRankingAvailable': false,
      }, cards),
      isFalse,
    );
    expect(
      isConfirmedSingleGroupRecommendation(generated, {
        ...read,
        'groupVersion': 3,
        'historicalRankingAvailable': false,
      }, cards),
      isFalse,
    );
  });

  testWidgets('host sees immediate score only for matching read generation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    String? favouriteId;
    bool? previouslyFavourite;
    service.recommendationResults = {
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        {
          'placeId': 'place1',
          'details': {
            'placeId': 'place1',
            'name': 'Cafe',
            'address': 'Road',
            'latitude': 3.0,
            'longitude': 101.0,
            'types': <String>[],
            'photos': <dynamic>[],
          },
        },
      ],
      'alternatives': <dynamic>[],
    };
    final generated = <String, dynamic>{
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        {
          'restaurant': {'placeId': 'place1'},
          'relativeCloseness': 0.83,
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          generated: generated,
          favouriteLoader: () async => [],
          favouriteUpdater: (restaurant, wasFavourite) async {
            favouriteId = restaurant.id;
            previouslyFavourite = wasFavourite;
          },
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Group Match: 83%'), findsOneWidget);
    expect(find.text('View Details'), findsNothing);
    final cardWidth = tester
        .getSize(find.byKey(const ValueKey('group-result-card-place1')))
        .width;
    final buttonWidth = tester
        .getSize(find.widgetWithText(FilledButton, 'Select for Group'))
        .width;
    expect(buttonWidth, closeTo(cardWidth - 28, 0.1));
    await tester.tap(find.byTooltip('Add favourite'));
    await tester.pumpAndSettle();
    expect(favouriteId, 'place1');
    expect(previouslyFavourite, false);
    expect(find.byTooltip('Remove favourite'), findsOneWidget);
    expect(find.byType(RestaurantDetailsScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });
  Future<void> openGroupResults(
    WidgetTester tester,
    FakeService service, {
    Map<String, dynamic>? generated,
  }) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          generated: generated,
          favouriteLoader: () async => [],
          favouriteUpdater: (_, _) async {},
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Ben', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> fitCard(Object? currentFit, {Object? matchPercent}) => {
    'placeId': 'place1',
    'matchPercent': matchPercent,
    'currentFit': currentFit,
    'details': {
      'placeId': 'place1',
      'name': 'Cafe',
      'address': 'Road',
      'latitude': 3.0,
      'longitude': 101.0,
      'types': <String>[],
      'photos': <dynamic>[],
    },
  };

  const fitSentence =
      "Based on current details, it matches your group's preferred cuisines "
      "and budget but is beyond your group's preferred distance.";
  const beyond = {
    'basis': 'current_details',
    'cuisine': 'matched',
    'budget': 'within',
    'distance': 'beyond',
  };

  testWidgets(
    'host sees the Group Match explanation right after generating, from the one read',
    (tester) async {
      final service = FakeService();
      service.recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [fitCard(beyond)],
        'alternatives': <dynamic>[],
      };
      await openGroupResults(
        tester,
        service,
        generated: {
          'generationId': 'g1',
          'groupVersion': 1,
          'mainResults': [
            {
              'restaurant': {'placeId': 'place1'},
              'relativeCloseness': 0.83,
            },
          ],
        },
      );
      expect(find.text('Group Match: 83%'), findsOneWidget);
      expect(find.text(fitSentence), findsNothing);
      await tester.tap(find.text('Group Match: 83%'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(fitSentence), findsOneWidget);
      expect(find.byType(RestaurantDetailsScreen), findsNothing);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      await tester.tap(_groupMatchInfoIcon);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(fitSentence), findsOneWidget);
      expect(find.byType(RestaurantDetailsScreen), findsNothing);
      // Rebuilds and the tooltip never request the results again.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(
        service.recommendationRequests.where((a) => a == 'read'),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets(
    'members and reopened results see the same explanation with the saved score',
    (tester) async {
      final service = FakeService()..currentUid = 'guest';
      service.recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'historicalRankingAvailable': true,
        'mainResults': [fitCard(beyond, matchPercent: 72)],
        'alternatives': <dynamic>[],
      };
      await openGroupResults(tester, service);
      expect(find.text('Group Match: 72%'), findsOneWidget);
      await tester.tap(_groupMatchInfoIcon);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(fitSentence), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );

  testWidgets('results without an assessment show no info icon', (
    tester,
  ) async {
    final service = FakeService();
    service.recommendationResults = {
      'generationId': 'g1',
      'groupVersion': 1,
      'historicalRankingAvailable': true,
      'mainResults': [fitCard(null, matchPercent: 72)],
      'alternatives': <dynamic>[],
    };
    await openGroupResults(tester, service);
    expect(find.text('Group Match: 72%'), findsOneWidget);
    expect(_groupMatchInfoIcon, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });
  test('scores require the exact committed generation, version and place', () {
    final generated = <String, dynamic>{
      'generationId': 'g1',
      'groupVersion': 7,
      'mainResults': [
        {
          'restaurant': {'placeId': 'place1'},
          'relativeCloseness': 0.834,
        },
        {
          'restaurant': {'placeId': 'place2'},
          'relativeCloseness': null,
        },
        {
          'restaurant': {'placeId': 'place3'},
          'relativeCloseness': 2.0,
        },
      ],
    };
    expect(
      matchingGenerationScores(generated, {
        'generationId': 'g1',
        'groupVersion': 7,
      }),
      {'place1': 83},
    );
    expect(
      matchingGenerationScores(generated, {
        'generationId': 'g2',
        'groupVersion': 7,
      }),
      isEmpty,
    );
    expect(
      matchingGenerationScores(generated, {
        'generationId': 'g1',
        'groupVersion': 8,
      }),
      isEmpty,
    );
    expect(
      matchingGenerationScores(null, {'generationId': 'g1', 'groupVersion': 7}),
      isEmpty,
    );
  });
  testWidgets('room generates directly once and opens recommendations', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..generation = Completer<void>()
      ..generationResult = {'status': 'ranked'};
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRoomScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Generate Recommendations'));
    await tester.pump();
    await tester.tap(find.text('Generate Recommendations'));
    await tester.pump();
    expect(
      service.recommendationRequests.where((a) => a == 'generate').length,
      1,
    );
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    service.generation!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Group Recommendations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('ready room gives members view without generate', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..currentUid = 'guest'
      ..recommendationStatus = {'state': 'ready'};
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRoomScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('guest', {'name': 'Mei', 'ready': true}),
        Doc('host', {'name': 'Aina', 'ready': true}),
      ]),
    );
    await tester.pump();
    expect(find.text('View Recommendations'), findsOneWidget);
    expect(find.text('Generate Recommendations'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });
  testWidgets('back from restored room returns home without leaving', (
    tester,
  ) async {
    final service = FakeService()..activeId = id;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => GroupDiningScreen(service: service),
                ),
              ),
              child: const Text('Home'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(service.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('account switch during lookup never opens the old room', (
    tester,
  ) async {
    final service = FakeService()..activeLookup = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(home: GroupDiningScreen(service: service)),
    );
    service.currentUid = 'other';
    service.activeLookup!.complete(id);
    await tester.pumpAndSettle();
    expect(find.byType(GroupRoomScreen), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });
  testWidgets(
    'server lookup shows loading then restores room without entry flash',
    (tester) async {
      final service = FakeService()..activeLookup = Completer<String?>();
      await tester.pumpWidget(
        MaterialApp(home: GroupDiningScreen(service: service)),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Host a Group'), findsNothing);
      service.activeLookup!.complete(id);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      expect(find.text('Host a Group'), findsNothing);
      expect(service.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );
  testWidgets('group card opens details for the exact place ID', (
    tester,
  ) async {
    final service = FakeService();
    final observer = RouteCapture();
    service.recommendationResults = {
      'groupVersion': 1,
      'mainResults': [
        {
          'placeId': 'place1',
          'matchPercent': null,
          'details': {
            'placeId': 'place1',
            'name': 'First Cafe',
            'address': 'Road',
            'latitude': 3.0,
            'longitude': 101.0,
            'types': <String>[],
            'photos': <dynamic>[],
          },
        },
        {'placeId': 'place2', 'details': null},
      ],
      'alternatives': <dynamic>[],
    };
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          location: const {'latitude': 3.0, 'longitude': 101.0},
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('View Details'), findsNothing);
    expect(find.text('Restaurant details unavailable'), findsOneWidget);
    expect(find.byType(RestaurantPhotoFallback), findsOneWidget);
    final card = find.byKey(const ValueKey('group-result-card-place1'));
    await tester.tap(find.text('First Cafe'));
    final route = observer.last as MaterialPageRoute<dynamic>;
    final widget =
        route.builder(tester.element(card)) as RestaurantDetailsScreen;
    expect(widget.restaurant.id, 'place1');
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('empty shared results and membership removal are handled', (
    tester,
  ) async {
    final service = FakeService()..currentUid = 'guest';
    service.recommendationResults = {
      'groupVersion': 1,
      'status': 'no_eligible_candidates',
      'mainResults': <dynamic>[],
      'alternatives': <dynamic>[],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('No eligible restaurants found.'), findsOneWidget);
    service.people.add(Members([]));
    await tester.pumpAndSettle();
    expect(
      find.text('You are no longer a member of this group.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    expect(service.groups.hasListener, isFalse);
    expect(service.people.hasListener, isFalse);
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('rapid generation taps send one request and show loading', (
    tester,
  ) async {
    final service = FakeService()..generation = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupMatchingScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.tap(find.text('Generate Recommendations'));
    await tester.pump();
    expect(find.text('Finding recommendations...'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Generate Recommendations'),
          )
          .onPressed,
      isNull,
    );
    expect(
      service.recommendationRequests
          .where((action) => action == 'generate')
          .length,
      1,
    );
    service.generation!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Recommendations are ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(service.groups.hasListener, isFalse);
    expect(service.people.hasListener, isFalse);
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('generation failure remains visible and can be retried', (
    tester,
  ) async {
    final service = FakeService()..failGeneration = true;
    await tester.pumpWidget(
      MaterialApp(
        home: GroupMatchingScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.tap(find.text('Generate Recommendations'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Matching could not be completed. Please try again.'),
      findsOneWidget,
    );
    service.failGeneration = false;
    await tester.tap(find.text('Generate Recommendations'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Recommendations are ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('member cannot generate and sees stale status and closure', (
    tester,
  ) async {
    final service = FakeService()
      ..currentUid = 'guest'
      ..recommendationStatus = {'state': 'stale'};
    await tester.pumpWidget(
      MaterialApp(
        home: GroupMatchingScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    expect(find.text('Generate Recommendations'), findsNothing);
    expect(
      find.text('Group preferences changed. New recommendations are needed.'),
      findsOneWidget,
    );
    service.groups.add(GroupDoc(group(status: 'closed')));
    await tester.pump();
    expect(find.text('This group is closed or unavailable.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('matching permits generation only for a ready host', (
    tester,
  ) async {
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupMatchingScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group()));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
      ]),
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Generate Recommendations'),
          )
          .onPressed,
      isNull,
    );
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Generate Recommendations'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Generate Recommendations'));
    await tester.pump();
    expect(
      service.recommendationRequests
          .where((action) => action == 'generate')
          .length,
      1,
    );
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  testWidgets('member sees current shared results without a fabricated match', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()..currentUid = 'guest';
    service.recommendationResults = {
      'groupVersion': 1,
      'generatedAt': '2026-01-02T03:04:00.000Z',
      'mainResults': [
        {
          'placeId': 'place1',
          'matchPercent': null,
          'details': {
            'placeId': 'place1',
            'name': 'Current Cafe',
            'address': 'Street',
            'rating': 4.5,
            'userRatingCount': 123,
            'priceRange': {
              'startPrice': {'currencyCode': 'MYR', 'units': '20'},
              'endPrice': {'currencyCode': 'MYR', 'units': '40'},
            },
            'latitude': 3.0,
            'longitude': 101.0,
            'types': <String>[],
            'photos': <dynamic>[],
            'halalStatus': 'google_listed_halal',
          },
        },
        {'placeId': 'place2', 'details': null},
        {
          'placeId': 'place3',
          'matchPercent': 83,
          'details': {
            'placeId': 'place3',
            'name': 'Second Cafe',
            'address': 'Road',
            'latitude': 3.0,
            'longitude': 101.0,
            'types': <String>[],
            'photos': <dynamic>[],
            'halalStatus': 'halal_unknown',
          },
        },
      ],
      'alternatives': <dynamic>[],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('guest', {'name': 'Mei', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Generated '), findsOneWidget);
    expect(find.text('Current Cafe'), findsOneWidget);
    expect(find.text('Rating: 4.5'), findsOneWidget);
    expect(find.text('(123 reviews)'), findsOneWidget);
    expect(find.text('RM 20–40'), findsOneWidget);
    expect(find.text('Price not provided'), findsNothing);
    final restaurantCard = tester.widget<Card>(
      find
          .ancestor(of: find.text('Current Cafe'), matching: find.byType(Card))
          .first,
    );
    expect(restaurantCard.color, Colors.white);
    expect(find.text('Restaurant details unavailable'), findsOneWidget);
    expect(find.text('Group Match: 83%'), findsOneWidget);
    expect(find.textContaining('Group Match:'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Current Cafe')).dy,
      lessThan(tester.getTopLeft(find.text('Second Cafe')).dy),
    );
    expect(
      find.text('Google-listed Halal; not official certification.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });
  testWidgets(
    'Profile recommendations keep their existing options without Group Dining',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ProfileRecommendationsMenu())),
      );
      expect(find.text('Food Preferences'), findsOneWidget);
      expect(find.text('Budget & Distance'), findsOneWidget);
      expect(find.text('Location Settings'), findsOneWidget);
      expect(find.text('Group Dining'), findsNothing);
    },
  );
  testWidgets('Home group icon opens the Group Dining screen', (tester) async {
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupDiningMapAction(
            destinationBuilder: (_) => GroupDiningScreen(service: service),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.people_alt_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Cozy Group Dining Room'), findsOneWidget);
    expect(find.text('Host a Group'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Enter group name'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Enter 6-digit code'),
      findsOneWidget,
    );
    expect(find.text('Initial Preference Card'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });
  testWidgets('edit opens only the current member private preferences stream', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRoomScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.tap(find.text('Edit Preferences'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.personal.hasListener, isTrue);
    service.personal.add(
      GroupDoc({
        'cuisineIds': ['japanese'],
        'budgetPerPerson': 40,
        'preferredDistanceKm': 5,
        'halalRequired': true,
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('My Dining Preferences'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(service.personal.hasListener, isFalse);
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });
  test('callable error codes are safely mapped', () {
    expect(
      groupError(
        FirebaseFunctionsException(code: 'not-found', message: 'private'),
      ),
      'This invitation is invalid or the group is closed.',
    );
    expect(
      groupError(
        FirebaseFunctionsException(
          code: 'permission-denied',
          message: 'private',
        ),
      ),
      'This group is closed or unavailable.',
    );
    expect(
      groupError(Exception('private')),
      'Could not connect. Please try again.',
    );
  });

  testWidgets('non-host leaves without closing the group', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..currentUid = 'guest'
      ..remembered = id;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GroupRoomScreen(service: service, groupId: id),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group(count: 2)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
        Doc('guest', {'name': 'Mei', 'ready': false}),
      ]),
    );
    await tester.pump();
    expect(find.text('Close & Leave Group'), findsNothing);
    await confirmLeave(tester, 'Leave Group', 'Leave Group', service);
    await tester.pumpAndSettle();
    expect(service.requests.single, {'action': 'leave', 'groupId': id});
    expect(service.remembered, isNull);
    expect(service.groups.hasListener, isFalse);
    expect(service.people.hasListener, isFalse);
    await service.groups.close();
    await service.people.close();
  });
  testWidgets('host creates a group using selected shared area', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(home: GroupDiningScreen(service: service)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter group name'),
      'Dinner',
    );
    await tester.tap(find.textContaining('Choose shared location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bandar Sunway').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {
      'action': 'create',
      'name': 'Dinner',
      'location': {
        'latitude': 3.0728,
        'longitude': 101.6067,
        'label': 'Bandar Sunway',
      },
    });
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('host leave invokes backend and clears remembered room', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()..remembered = id;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GroupRoomScreen(service: service, groupId: id),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group()));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
      ]),
    );
    await tester.pump();
    await confirmLeave(tester, 'Close & Leave Group', 'Close & Leave', service);
    await tester.pumpAndSettle();
    expect(service.requests.single, {'action': 'leave', 'groupId': id});
    expect(service.remembered, isNull);
    expect(service.groups.hasListener, isFalse);
    expect(service.people.hasListener, isFalse);
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('edit preferences preserves fields and displays backend errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..failure = FirebaseFunctionsException(
        code: 'permission-denied',
        message: 'test',
      );
    await tester.pumpWidget(
      MaterialApp(
        home: GroupPreferencesScreen(
          service: service,
          groupId: id,
          initial: const {
            'cuisineIds': ['japanese'],
            'budgetPerPerson': 40,
            'preferredDistanceKm': 5,
            'halalRequired': true,
          },
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter budget per person'),
      '50',
    );
    await tester.ensureVisible(find.text('Save & Mark Ready'));
    await tester.tap(find.text('Save & Mark Ready'));
    await tester.pumpAndSettle();
    expect(find.text('This group is closed or unavailable.'), findsOneWidget);
    expect(service.requests.single['preferences'], {
      'cuisineIds': ['japanese'],
      'budgetPerPerson': 50.0,
      'preferredDistanceKm': 5.0,
      'halalRequired': true,
    });
  });
  testWidgets(
    'invalid and expired codes show error without exposing raw details',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService();
      await tester.pumpWidget(
        MaterialApp(home: GroupDiningScreen(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Join Group'));
      await tester.tap(find.text('Join Group'));
      await tester.pump();
      expect(find.text('Enter the 6-digit invitation code.'), findsOneWidget);
      expect(service.requests, isEmpty);
      await tester.enterText(
        find.widgetWithText(TextField, 'Enter 6-digit code'),
        '038215',
      );
      service.failure = FirebaseFunctionsException(
        code: 'not-found',
        message: 'test',
      );
      await tester.tap(find.text('Join Group'));
      await tester.pumpAndSettle();
      expect(
        find.text('This invitation is invalid or the group is closed.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('join calls backend and opens room', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(home: GroupDiningScreen(service: service)),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Join Group'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Enter 6-digit code'),
      '038215',
    );
    await tester.tap(find.text('Join Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {'action': 'join', 'code': '038215'});
    expect(service.remembered, id);
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('join input permits only six digits and hides legacy option', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(home: GroupDiningScreen(service: service)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Use an older code'), findsNothing);
    final field = find.widgetWithText(TextField, 'Enter 6-digit code');
    expect(tester.widget<TextField>(field).keyboardType, TextInputType.number);
    await tester.enterText(field, '0A38B2159');
    expect(tester.widget<TextField>(field).controller!.text, '038215');
    await tester.tap(find.text('Join Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {'action': 'join', 'code': '038215'});
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('room displays and copies the six-digit code with leading zero', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRoomScreen(service: service, groupId: id),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc({...group(), 'code': '038215'}));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Aina', 'ready': false}),
      ]),
    );
    await tester.pump();
    expect(find.text('038215'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy group code'));
    await tester.pump();
    expect(copied, '038215');
    expect(find.text('Code copied'), findsOneWidget);
    expect(find.text('Share Invite'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.personal.close();
  });

  for (final result in ShareSheetResult.values) {
    testWidgets('sharing the invite ($result) leaves the group alone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2200);
      addTearDown(tester.view.resetPhysicalSize);
      final shared = <String>[];
      final copied = <String>[];
      final service = FakeService();
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRoomScreen(
            service: service,
            groupId: id,
            inviteSharing: InviteSharing(
              share: (text, origin) async {
                shared.add(text);
                return result;
              },
              copy: (text) async => copied.add(text),
            ),
          ),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc({...group(), 'code': '038215'}));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': false}),
        ]),
      );
      await tester.pump();
      final statusCalls = service.selectionStatusCalls;
      await tester.tap(find.text('Share Invite'));
      await tester.pump();
      expect(shared.single, contains('Group Code: 038215'));
      expect(
        copied,
        result == ShareSheetResult.unsupported ? [shared.single] : isEmpty,
      );
      expect(service.requests, isEmpty);
      expect(service.selectionStatusCalls, statusCalls);
      expect(find.byType(GroupRoomScreen), findsOneWidget);
      expect(find.text('038215'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
      await service.personal.close();
    });
  }

  testWidgets(
    'room waits for consistent readiness, handles closure, disposes streams',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService();
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRoomScreen(service: service, groupId: id),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
        ]),
      );
      await tester.pump();
      expect(find.text('Syncing group status...'), findsOneWidget);
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': true}),
        ]),
      );
      await tester.pump();
      expect(find.text('All members are ready for matching'), findsOneWidget);
      service.groups.add(GroupDoc(group(count: 2, ready: 1)));
      service.people.add(
        Members([
          Doc('host', {'name': 'Aina', 'ready': true}),
          Doc('guest', {'name': 'Mei', 'ready': false}),
        ]),
      );
      await tester.pump();
      expect(find.text('Waiting for all members to be ready'), findsOneWidget);
      service.groups.add(GroupDoc(group(count: 2, ready: 1, status: 'closed')));
      await tester.pump();
      await tester.pump();
      expect(find.text('This group is closed.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(service.groups.hasListener, isFalse);
      expect(service.people.hasListener, isFalse);
      await service.groups.close();
      await service.people.close();
    },
  );
  testWidgets(
    'host selection confirms replacement and cancel preserves votes',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()
        ..selectedRestaurant = {
          'selectionId': 'old',
          'placeId': 'old-place',
          'generationId': 'g1',
          'groupVersion': 1,
        }
        ..recommendationResults = {
          'generationId': 'g1',
          'groupVersion': 1,
          'mainResults': [
            {
              'placeId': 'place1',
              'details': {
                'placeId': 'place1',
                'name': 'Cafe',
                'address': 'Road',
                'latitude': 3.0,
                'longitude': 101.0,
                'types': <String>[],
                'photos': <dynamic>[],
              },
            },
          ],
          'alternatives': <dynamic>[],
        };
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRecommendationsScreen(
            service: service,
            groupId: id,
            favouriteLoader: () async => [],
          ),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(ready: 1, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'name': 'Host', 'ready': true}),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Select for Group'), findsOneWidget);
      await tester.ensureVisible(find.text('Select for Group'));
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      expect(find.text('Change Restaurant?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.selectedRequests, isEmpty);
      await tester.tap(find.text('Select for Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, 'Change'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.selectedRequests.single.expectedSelectionId, 'old');
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );
  testWidgets('group recommendation replacement respects an AI selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..selectedRestaurant = {
        'selectionId': 'old',
        'placeId': 'old-place',
        'source': 'assistant',
        'state': 'voting',
      }
      ..recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {
            'placeId': 'place1',
            'details': {
              'placeId': 'place1',
              'name': 'Cafe',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
        ],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          favouriteLoader: () async => [],
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'name': 'Host', 'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select for Group'), findsOneWidget);
    await tester.ensureVisible(find.text('Select for Group'));
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    expect(find.text('Change Restaurant?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.selectedRequests, isEmpty);
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithText(FilledButton, 'Change'),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.selectedRequests.single.expectedSelectionId, 'old');
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });
  testWidgets('member cannot select and same selection does not reset votes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {
            'placeId': 'place1',
            'details': {
              'placeId': 'place1',
              'name': 'Cafe',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
        ],
        'alternatives': <dynamic>[],
      };
    service.currentUid = 'guest';
    final observer = RouteCapture();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          favouriteLoader: () async => [],
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('guest', {'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Select for Group'), findsNothing);
    expect(find.text('View Details'), findsNothing);
    await tester.tap(find.text('Cafe'));
    final route = observer.last as MaterialPageRoute<dynamic>;
    expect(
      route.builder(
        tester.element(find.byKey(const ValueKey('group-result-card-place1'))),
      ),
      isA<RestaurantDetailsScreen>(),
    );
    await tester.pumpWidget(const SizedBox());
    service.currentUid = 'host';
    service.selectedRestaurant = {
      'selectionId': 'old',
      'placeId': 'place1',
      'generationId': 'g1',
      'groupVersion': 1,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          favouriteLoader: () async => [],
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select for Group'));
    await tester.tap(find.text('Select for Group'));
    await tester.pumpAndSettle();
    expect(service.selectedRequests, isEmpty);
    expect(find.text('Change Restaurant?'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });
  testWidgets(
    'pending selection prevents repeat submissions and ignores account change',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()
        ..selectionPending = Completer<Map<String, dynamic>>()
        ..recommendationResults = {
          'generationId': 'g1',
          'groupVersion': 1,
          'mainResults': [
            {
              'placeId': 'place1',
              'details': {
                'placeId': 'place1',
                'name': 'Cafe',
                'address': 'Road',
                'latitude': 3.0,
                'longitude': 101.0,
                'types': <String>[],
                'photos': <dynamic>[],
              },
            },
          ],
          'alternatives': <dynamic>[],
        };
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRecommendationsScreen(
            service: service,
            groupId: id,
            favouriteLoader: () async => [],
          ),
        ),
      );
      await tester.pump();
      service.groups.add(GroupDoc(group(ready: 1, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'ready': true}),
        ]),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Select for Group'));
      await tester.tap(find.text('Select for Group'));
      await tester.pump();
      expect(find.text('Selecting...'), findsOneWidget);
      expect(service.selectedRequests, hasLength(1));
      service.currentUid = 'guest';
      service.selectionPending!.complete({
        'selectionId': 'new',
        'generationId': 'g1',
        'groupVersion': 1,
      });
      await tester.pump();
      expect(find.byType(GroupRecommendationsScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
    },
  );
  testWidgets('selected restaurant follows selection and generation context', (
    tester,
  ) async {
    final service = FakeService()
      ..recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {'placeId': 'p1', 'details': null},
        ],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupSelectedRestaurant(
            service: service,
            groupId: id,
            groupVersion: 1,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Selected Restaurant'), findsNothing);
    service.selections.add(
      GroupDoc({
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 1,
        'placeId': 'p1',
        'state': 'voting',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Selected Restaurant'), findsOneWidget);
    expect(find.text('Restaurant details unavailable.'), findsOneWidget);
    service.selections.add(
      GroupDoc({
        'selectionId': 's2',
        'generationId': 'g2',
        'groupVersion': 1,
        'placeId': 'p2',
        'state': 'confirmed',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Selected Restaurant'), findsNothing);
    expect(find.text('Confirmed Restaurant'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(service.selections.hasListener, isFalse);
    await service.selections.close();
  });
  testWidgets('AI selection shows AI Suggested without a group percentage', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectedRestaurantCard(
            selection: const {
              'source': 'assistant',
              'selectionId': 's',
              'placeId': 'place-alpha',
              'state': 'voting',
            },
            card: const {
              'matchPercent': 90,
              'details': {
                'placeId': 'place-alpha',
                'name': 'Fictional Cafe',
                'address': '',
                'latitude': 3.0,
                'longitude': 101.0,
                'types': <String>[],
              },
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('AI Suggested'), findsOneWidget);
    expect(find.text('90% Match'), findsNothing);
  });

  testWidgets(
    'AI selection reads exact selected place after group version changes',
    (tester) async {
      final service = FakeService();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupSelectedRestaurant(
              service: service,
              groupId: id,
              groupVersion: 7,
            ),
          ),
        ),
      );
      await tester.pump();
      service.selections.add(
        GroupDoc({
          'source': 'assistant',
          'selectionId': 'selection-ai',
          'placeId': 'place-alpha',
          'groupVersion': 2,
          'state': 'voting',
        }),
      );
      await tester.pumpAndSettle();
      expect(service.assistantPlaceRequests, ['place-alpha']);
      expect(find.text('AI Suggested'), findsOneWidget);
      expect(find.textContaining('% Match'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await service.selections.close();
    },
  );

  testWidgets(
    'selection recovery uses bounded backoff and permits manual retry',
    (tester) async {
      final service = FakeService();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupSelectedRestaurant(
              service: service,
              groupId: id,
              groupVersion: 1,
            ),
          ),
        ),
      );
      await tester.pump();
      service.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await tester.pump();
      await tester.pump();
      for (final seconds in [5, 10, 20]) {
        await tester.pump(Duration(seconds: seconds));
        await tester.pump();
        await tester.pump();
      }
      expect(service.selectionStatusCalls, 3);
      await tester.pump(const Duration(minutes: 1));
      expect(service.selectionStatusCalls, 3);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(service.selectionStatusCalls, 4);
      await tester.pumpWidget(const SizedBox());
      await service.selections.close();
      await service.accounts.close();
    },
  );

  testWidgets('pending AI selection offers an enabled validation retry', (
    tester,
  ) async {
    final service = FakeService()
      ..selectionStatusResult = {
        'state': 'pending',
        'selectionId': 'ai-selection',
      };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupSelectedRestaurant(
            service: service,
            groupId: id,
            groupVersion: 1,
          ),
        ),
      ),
    );
    await tester.pump();
    service.selections.addError(
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump();
    expect(find.text('Retry validation'), findsOneWidget);
    await tester.tap(find.text('Retry validation'));
    await tester.pump();
    expect(service.assistantRevalidations, 1);
    await tester.pumpWidget(const SizedBox());
    await service.selections.close();
  });

  testWidgets(
    'selection listener hides denied data and reconnects after recovery',
    (tester) async {
      final service = FakeService()
        ..recommendationResults = {
          'generationId': 'g1',
          'groupVersion': 1,
          'mainResults': [
            {'placeId': 'p1', 'details': null},
          ],
          'alternatives': <dynamic>[],
        };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupSelectedRestaurant(
              service: service,
              groupId: id,
              groupVersion: 1,
            ),
          ),
        ),
      );
      await tester.pump();
      service.selections.addError(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      await tester.pump();
      expect(find.text('Selected Restaurant'), findsNothing);
      service.selectionStatusResult = {'state': 'valid'};
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      service.selections.add(
        GroupDoc({
          'selectionId': 's',
          'generationId': 'g1',
          'groupVersion': 1,
          'placeId': 'p1',
          'state': 'voting',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected Restaurant'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.selections.close();
    },
  );
  testWidgets('late restaurant read cannot overwrite a replacement selection', (
    tester,
  ) async {
    final service = FakeService();
    final first = Completer<Map<String, dynamic>>();
    final second = Completer<Map<String, dynamic>>();
    service.pendingReads.addAll([first, second]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupSelectedRestaurant(
            service: service,
            groupId: id,
            groupVersion: 1,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    service.selections.add(
      GroupDoc({
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 1,
        'placeId': 'p1',
        'state': 'voting',
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(service.pendingReads, hasLength(1));
    service.selections.add(
      GroupDoc({
        'selectionId': 's2',
        'generationId': 'g2',
        'groupVersion': 1,
        'placeId': 'p2',
        'state': 'confirmed',
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(service.pendingReads, isEmpty);
    second.complete({
      'generationId': 'g2',
      'groupVersion': 1,
      'mainResults': [
        {'placeId': 'p2', 'details': null},
      ],
      'alternatives': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('Confirmed Restaurant'), findsOneWidget);
    first.complete({
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        {'placeId': 'p1', 'details': null},
      ],
      'alternatives': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('Confirmed Restaurant'), findsOneWidget);
    expect(find.text('Selected Restaurant'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.selections.close();
  });
  testWidgets('late restaurant read remains hidden after invalidation', (
    tester,
  ) async {
    final service = FakeService();
    final pending = Completer<Map<String, dynamic>>();
    service.pendingReads.add(pending);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupSelectedRestaurant(
            service: service,
            groupId: id,
            groupVersion: 1,
          ),
        ),
      ),
    );
    await tester.pump();
    service.selections.add(
      GroupDoc({
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 1,
        'placeId': 'p1',
        'state': 'voting',
      }),
    );
    await tester.pump();
    await tester.pump();
    service.selections.add(
      GroupDoc({
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 2,
        'placeId': 'p1',
        'state': 'voting',
      }),
    );
    await tester.pump();
    await tester.pump();
    pending.complete({
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        {'placeId': 'p1', 'details': null},
      ],
      'alternatives': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('Selected Restaurant'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.selections.close();
  });
  for (final account in ['host', 'guest']) {
    testWidgets('$account restores active room with selected restaurant', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.resetPhysicalSize);
      final service = FakeService()
        ..currentUid = account
        ..activeId = id
        ..recommendationStatus = {'state': 'ready'}
        ..recommendationResults = {
          'generationId': 'g1',
          'groupVersion': 1,
          'mainResults': [
            {'placeId': 'p1', 'details': null},
          ],
          'alternatives': <dynamic>[],
        };
      await tester.pumpWidget(groupShell(service));
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      service.people.add(
        Members([
          Doc('host', {'ready': true}),
          Doc('guest', {'ready': true}),
        ]),
      );
      await tester.pump();
      await tester.pump();
      service.selections.add(
        GroupDoc({
          'selectionId': 's1',
          'generationId': 'g1',
          'groupVersion': 1,
          'placeId': 'p1',
          'state': 'voting',
        }),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.ensureVisible(find.text('Selected Restaurant'));
      expect(find.text('Selected Restaurant'), findsOneWidget);
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await service.groups.close();
      await service.people.close();
      await service.selections.close();
      await service.accounts.close();
    });
  }

  testWidgets('selection errors display feedback without navigating', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..selectionFailure = StateError('stale')
      ..recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {
            'placeId': 'p1',
            'details': {
              'placeId': 'p1',
              'name': 'Cafe',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
        ],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          favouriteLoader: () async => [],
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Select for Group'));
    await tester.tap(find.text('Select for Group'));
    await tester.pump();
    expect(
      find.text(
        'Unable to select this restaurant. Refresh the group and try again.',
      ),
      findsOneWidget,
    );
    expect(service.selectedRequests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.selections.close();
    await service.accounts.close();
  });
  testWidgets('same-account new shell ignores old pending selection details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final old = FakeService()
      ..activeId = id
      ..recommendationStatus = {'state': 'ready'};
    final pending = Completer<Map<String, dynamic>>();
    old.pendingReads.add(pending);
    await tester.pumpWidget(groupShell(old, key: const ValueKey('session1')));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    old.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    old.people.add(
      Members([
        Doc('host', {'ready': true}),
        Doc('guest', {'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.pump();
    old.selections.add(
      GroupDoc({
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 1,
        'placeId': 'p1',
        'state': 'voting',
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(old.pendingReads, isEmpty);
    old.accounts.add(null);
    final next = FakeService()
      ..activeId = id
      ..recommendationStatus = {'state': 'ready'}
      ..recommendationResults = {
        'generationId': 'g2',
        'groupVersion': 1,
        'mainResults': [
          {'placeId': 'p2', 'details': null},
        ],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(groupShell(next, key: const ValueKey('session2')));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    next.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    next.people.add(
      Members([
        Doc('host', {'ready': true}),
        Doc('guest', {'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.pump();
    next.selections.add(
      GroupDoc({
        'selectionId': 's2',
        'generationId': 'g2',
        'groupVersion': 1,
        'placeId': 'p2',
        'state': 'confirmed',
      }),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    pending.complete({
      'generationId': 'g1',
      'groupVersion': 1,
      'mainResults': [
        {'placeId': 'p1', 'details': null},
      ],
      'alternatives': [],
    });
    await tester.pump();
    await tester.ensureVisible(find.text('Confirmed Restaurant'));
    expect(find.text('Confirmed Restaurant'), findsOneWidget);
    expect(find.text('Selected Restaurant'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    for (final service in [old, next]) {
      await service.groups.close();
      await service.people.close();
      await service.selections.close();
      await service.accounts.close();
    }
  });
  testWidgets('selection returns to group room inside persistent shell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService()
      ..activeId = id
      ..recommendationStatus = {'state': 'ready'}
      ..recommendationResults = {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {
            'placeId': 'p1',
            'details': {
              'placeId': 'p1',
              'name': 'Cafe',
              'address': 'Road',
              'latitude': 3.0,
              'longitude': 101.0,
              'types': <String>[],
              'photos': <dynamic>[],
            },
          },
        ],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(groupShell(service));
    await tester.tap(find.text('Group Dining'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'ready': true}),
        Doc('guest', {'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('View Recommendations'));
    await tester.pump();
    await tester.tap(find.text('View Recommendations'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    service.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'ready': true}),
        Doc('guest', {'ready': true}),
      ]),
    );
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('Select for Group'));
    await tester.tap(find.text('Select for Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.selectedRequests, hasLength(1));
    expect(find.byType(GroupRoomScreen), findsOneWidget);
    expect(find.byType(PersistentNavigationShell), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.selections.close();
    await service.accounts.close();
  });
  testWidgets('outdated recommendation generation shows refresh feedback', (
    tester,
  ) async {
    final service = FakeService()
      ..recommendationResults = {
        'generationId': 'old',
        'groupVersion': 0,
        'mainResults': <dynamic>[],
        'alternatives': <dynamic>[],
      };
    await tester.pumpWidget(
      MaterialApp(
        home: GroupRecommendationsScreen(
          service: service,
          groupId: id,
          favouriteLoader: () async => [],
        ),
      ),
    );
    await tester.pump();
    service.groups.add(GroupDoc(group(ready: 1, all: true)));
    await tester.pump();
    service.people.add(
      Members([
        Doc('host', {'ready': true}),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Group preferences changed. New recommendations are needed.'),
      findsOneWidget,
    );
    expect(find.text('Select for Group'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
    await service.accounts.close();
  });
  testWidgets(
    'simulated host and member listeners show same votes and confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      addTearDown(tester.view.resetPhysicalSize);
      Map<String, dynamic> result() => {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {'placeId': 'p1', 'details': null},
        ],
        'alternatives': <dynamic>[],
      };
      final host = FakeService()..recommendationResults = result();
      final guest = FakeService()
        ..currentUid = 'guest'
        ..recommendationResults = result();
      const members = [
        {'id': 'host', 'name': 'Host'},
        {'id': 'guest', 'name': 'Guest'},
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  GroupSelectedRestaurant(
                    service: host,
                    groupId: id,
                    groupVersion: 1,
                    members: members,
                    isHost: true,
                  ),
                  GroupSelectedRestaurant(
                    service: guest,
                    groupId: id,
                    groupVersion: 1,
                    members: members,
                    isHost: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      Map<String, dynamic> snapshot(String state, Map<String, String> votes) =>
          {
            'selectionId': 's1',
            'generationId': 'g1',
            'groupVersion': 1,
            'placeId': 'p1',
            'state': state,
            'votes': votes,
          };
      for (final service in [host, guest]) {
        service.selections.add(
          GroupDoc(snapshot('voting', {'host': 'yes', 'guest': 'no'})),
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('1 Yes'), findsNWidgets(2));
      expect(find.text('1 No'), findsNWidgets(2));
      for (final service in [host, guest]) {
        service.selections.add(
          GroupDoc(snapshot('confirmed', {'host': 'yes', 'guest': 'yes'})),
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('Restaurant confirmed by the host.'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      for (final service in [host, guest]) {
        await service.selections.close();
        await service.accounts.close();
      }
    },
  );
  testWidgets(
    'same-account logout and re-login isolates a pending vote through the shell',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 3500);
      addTearDown(tester.view.resetPhysicalSize);
      Map<String, dynamic> response() => {
        'generationId': 'g1',
        'groupVersion': 1,
        'mainResults': [
          {'placeId': 'p1', 'details': null},
        ],
        'alternatives': <dynamic>[],
      };
      Map<String, dynamic> selection() => {
        'selectionId': 's1',
        'generationId': 'g1',
        'groupVersion': 1,
        'placeId': 'p1',
        'state': 'voting',
        'votes': <String, String>{},
      };
      final old = FakeService()
        ..activeId = id
        ..recommendationStatus = {'state': 'ready'}
        ..recommendationResults = response()
        ..votePending = Completer<Map<String, dynamic>>();
      await tester.pumpWidget(
        groupShell(old, key: const ValueKey('vote-session-old')),
      );
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      old.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      old.people.add(
        Members([
          Doc('host', {'name': 'Host', 'ready': true}),
          Doc('guest', {'name': 'Guest', 'ready': true}),
        ]),
      );
      await tester.pump();
      await tester.pump();
      old.selections.add(GroupDoc(selection()));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.ensureVisible(find.text('Yes'));
      await tester.pump();
      await tester.tap(find.text('Yes'));
      await tester.pump();
      expect(old.voteRequests, hasLength(1));
      old.accounts.add(null);
      await tester.pump();
      final next = FakeService()
        ..activeId = id
        ..recommendationStatus = {'state': 'ready'}
        ..recommendationResults = response();
      await tester.pumpWidget(
        groupShell(next, key: const ValueKey('vote-session-new')),
      );
      await tester.tap(find.text('Group Dining'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      next.groups.add(GroupDoc(group(count: 2, ready: 2, all: true)));
      await tester.pump();
      next.people.add(
        Members([
          Doc('host', {'name': 'Host', 'ready': true}),
          Doc('guest', {'name': 'Guest', 'ready': true}),
        ]),
      );
      await tester.pump();
      await tester.pump();
      next.selections.add(GroupDoc(selection()));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      old.votePending!.completeError(StateError('old session failure'));
      await tester.pump();
      await tester.ensureVisible(find.text('0/2 voted'));
      expect(find.text('0/2 voted'), findsOneWidget);
      expect(
        find.text('Unable to save your vote. Refresh and try again.'),
        findsNothing,
      );
      expect(find.byType(PersistentNavigationShell), findsOneWidget);
      expect(old.selections.hasListener, isFalse);
      await tester.pumpWidget(const SizedBox());
      for (final service in [old, next]) {
        await service.groups.close();
        await service.people.close();
        await service.selections.close();
        await service.accounts.close();
      }
    },
  );
}
