// Synthetic snapshot doubles exercise stream ordering without production data.
// ignore_for_file: subtype_of_sealed_class
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';
import 'package:nom_nom_mobile/screens/home/home_screen.dart';
import 'package:nom_nom_mobile/screens/profile/profile_preferences_screen.dart';

const id = '12345678901234567890';

class Meta implements SnapshotMetadata {
  @override
  bool get isFromCache => false;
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
  GroupDoc(this.value);
  final Map<String, dynamic> value;
  @override
  Map<String, dynamic> data() => value;
  @override
  SnapshotMetadata get metadata => Meta();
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
  String currentUid = 'host';
  final groups =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();
  final people =
      StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
  final personal =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();
  final requests = <Map<String, dynamic>>[];
  Object? failure;
  String? remembered;
  @override
  String get uid => currentUid;
  @override
  Future<String?> savedGroup() async => null;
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
    return id;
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
};

void main() {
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
    await tester.tap(find.text('Leave Group'));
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
    await tester.enterText(
      find.widgetWithText(TextField, 'Group name'),
      'Dinner',
    );
    await tester.tap(find.text('Choose shared location'));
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
    await tester.tap(find.text('Close & Leave Group'));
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
      find.widgetWithText(TextField, 'Budget per person (RM)'),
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
      await tester.ensureVisible(find.text('Join Group'));
      await tester.tap(find.text('Join Group'));
      await tester.pump();
      expect(find.text('Enter the 6-digit invitation code.'), findsOneWidget);
      expect(service.requests, isEmpty);
      await tester.enterText(
        find.widgetWithText(TextField, 'Invitation code'),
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
    await tester.ensureVisible(find.text('Join Group'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Invitation code'),
      '038215',
    );
    await tester.tap(find.text('Join Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {'action': 'join', 'code': '038215'});
    expect(service.remembered, id);
    expect(find.text('Group Room'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

  testWidgets('older invitation codes remain joinable', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
    final service = FakeService();
    await tester.pumpWidget(
      MaterialApp(home: GroupDiningScreen(service: service)),
    );
    await tester.ensureVisible(find.text('Use an older code'));
    await tester.tap(find.text('Use an older code'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'Invitation code'),
      'A' * 32,
    );
    await tester.tap(find.text('Join Group'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(service.requests.single, {'action': 'join', 'code': 'A' * 32});
    await tester.pumpWidget(const SizedBox());
    await service.groups.close();
    await service.people.close();
  });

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
}
