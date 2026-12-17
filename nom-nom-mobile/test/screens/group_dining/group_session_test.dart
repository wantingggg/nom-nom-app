import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_matching_screen.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_session.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_voting_panel.dart';
import 'package:nom_nom_mobile/widgets/persistent_navigation_shell.dart';

import '../../group_dining_flow_test.dart'
    show Doc, FakeService, GroupDoc, Members, id;

/// Behaves like FirebaseAuth: reading the user throws once signed out, which
/// can happen before the account event is delivered.
class _Service extends FakeService {
  bool signedOut = false;

  @override
  String get uid =>
      signedOut ? (throw StateError('Please sign in first.')) : currentUid;

  @override
  Stream<String?> get accountChanges async* {
    yield signedOut ? null : currentUid;
    yield* accounts.stream;
  }
}

final _people = Members([
  Doc('host', {'name': 'Aina', 'ready': true}),
  Doc('guest', {'name': 'Mei', 'ready': true}),
]);

final _group = GroupDoc({
  'name': 'Dinner',
  'code': '123456',
  'hostUid': 'host',
  'status': 'open',
  'memberCount': 2,
  'readyCount': 2,
  'allReady': true,
  'version': 1,
  'location': {'label': 'Sunway', 'latitude': 3.0, 'longitude': 101.0},
});

const _card = {
  'placeId': 'p1',
  'details': {
    'placeId': 'p1',
    'name': 'Fictional Cafe',
    'address': 'Road',
    'latitude': 3.0,
    'longitude': 101.0,
    'types': <String>[],
  },
};

enum _Change { signedOut, otherAccount }

void _apply(_Service service, _Change change) => change == _Change.signedOut
    ? service.signedOut = true
    : service.currentUid = 'other';

// The square test font needs more width than a phone.
void _useWideView(WidgetTester tester) {
  tester.view
    ..physicalSize = const Size(1200, 3000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<_Service> _openRoom(WidgetTester tester, {bool vote = false}) async {
  _useWideView(tester);
  final service = _Service()
    ..activeId = id
    ..recommendationResults = {
      'generationId': 'g',
      'groupVersion': 1,
      'state': 'ready',
      'mainResults': [_card],
      'alternatives': <dynamic>[],
    };
  await tester.pumpWidget(
    MaterialApp(
      home: PersistentNavigationShell(
        directory: const Text('Directory test state'),
        groupBuilder: (_) =>
            GroupDiningScreen(service: service, embedded: true),
        assistantBuilder: (_) => const SizedBox(),
        favouritesBuilder: (_) => const SizedBox(),
        profileBuilder: (_) => const Text('Profile test state'),
        onDestinationChanged: (_, _) {},
      ),
    ),
  );
  await tester.tap(find.text('Group Dining'));
  await _settle(tester);
  service.groups.add(_group);
  await tester.pump();
  service.people.add(_people);
  await tester.pump();
  if (vote) {
    service.selections.add(
      GroupDoc({
        'selectionId': 's',
        'placeId': 'p1',
        'generationId': 'g',
        'groupVersion': 1,
        'state': 'voting',
        'votes': <String, String>{},
      }),
    );
    await _settle(tester);
    expect(find.byType(GroupVotingPanel), findsOneWidget);
  }
  expect(find.textContaining('Aina (You)'), findsWidgets);
  return service;
}

Future<void> _close(WidgetTester tester, _Service service) async {
  await tester.pumpWidget(const SizedBox());
  await service.groups.close();
  await service.people.close();
}

void main() {
  test('a session is current only for the same, uninterrupted account', () {
    final service = _Service();
    final session = GroupSession(service);
    expect((session.uid, session.isCurrent), ('host', true));
    service.signedOut = true;
    expect((session.uid, session.isCurrent), ('host', false));
    service
      ..signedOut = false
      ..currentUid = 'other';
    expect(session.isCurrent, isFalse);
    service.currentUid = 'host';
    expect(session.isCurrent, isTrue);
    session.end();
    expect(session.isCurrent, isFalse);
    final none = GroupSession(_Service()..signedOut = true);
    expect((none.uid, none.isCurrent), (null, false));
  });

  for (final change in _Change.values) {
    for (final announced in [false, true]) {
      final label =
          '${change.name}, auth event ${announced ? 'delivered' : 'pending'}';

      testWidgets('hidden room updates draw nothing: $label', (tester) async {
        final service = await _openRoom(tester, vote: true);
        await tester.tap(find.text('Profile'));
        await tester.pump();
        _apply(service, change);
        if (announced) {
          service.accounts.add(service.signedOut ? null : 'other');
        }
        service.groups.add(_group);
        service.people.add(_people);
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Dinner', skipOffstage: false), findsNothing);
        expect(find.textContaining('Aina', skipOffstage: false), findsNothing);

        await tester.tap(find.text('Group Dining'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Aina'), findsNothing);
        await _close(tester, service);
      });
    }

    testWidgets('room buttons send nothing: ${change.name}', (tester) async {
      final service = await _openRoom(tester);
      final polls = service.recommendationRequests.length;
      // Still drawn: nothing has rebuilt the room since the account changed.
      _apply(service, change);
      for (final label in [
        'Close & Leave Group',
        'Change to Not Ready',
        'Edit Preferences',
        'Generate Recommendations',
      ]) {
        await tester.tap(find.text(label));
      }
      await tester.pump(const Duration(seconds: 11));
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
      expect(service.requests, isEmpty);
      expect(service.recommendationRequests, hasLength(polls));
      expect(find.byType(GroupPreferencesScreen), findsNothing);
      await _close(tester, service);
    });

    testWidgets('open preferences cannot be saved: ${change.name}', (
      tester,
    ) async {
      final service = await _openRoom(tester);
      await tester.tap(find.text('Edit Preferences'));
      await _settle(tester);
      service.personal.add(
        GroupDoc({
          'cuisineIds': ['japanese'],
          'budgetPerPerson': 30,
          'preferredDistanceKm': 5,
        }),
      );
      await _settle(tester);
      expect(find.byType(GroupPreferencesScreen), findsOneWidget);
      _apply(service, change);
      final save = find.descendant(
        of: find.byType(GroupPreferencesScreen),
        matching: find.byType(FilledButton),
      );
      await tester.ensureVisible(save.last);
      await tester.tap(save.last);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(service.requests, isEmpty);
      await _close(tester, service);
    });

    testWidgets('votes are not sent: ${change.name}', (tester) async {
      final service = await _openRoom(tester, vote: true);
      _apply(service, change);
      await tester.tap(find.text('Yes'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(service.voteRequests, isEmpty);
      await _close(tester, service);
    });

    testWidgets('recommendations hide and send nothing: ${change.name}', (
      tester,
    ) async {
      _useWideView(tester);
      final service = _Service()
        ..recommendationResults = {
          'generationId': 'g',
          'groupVersion': 1,
          'status': 'ranked',
          'mainResults': [_card],
          'alternatives': <dynamic>[],
        };
      final favourites = <Restaurant>[];
      await tester.pumpWidget(
        MaterialApp(
          home: GroupRecommendationsScreen(
            service: service,
            groupId: id,
            favouriteLoader: () async => [],
            favouriteUpdater: (restaurant, _) async =>
                favourites.add(restaurant),
          ),
        ),
      );
      service.groups.add(_group);
      await tester.pump();
      service.people.add(_people);
      await _settle(tester);
      expect(find.text('Fictional Cafe'), findsOneWidget);
      _apply(service, change);
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.tap(find.textContaining('Select').last);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(favourites, isEmpty);
      expect(service.selectedRequests, isEmpty);
      service.people.add(_people);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Fictional Cafe'), findsNothing);
      await _close(tester, service);
    });
  }

  testWidgets('the same account signing back in does not revive the room', (
    tester,
  ) async {
    final service = await _openRoom(tester);
    service.signedOut = true;
    service.accounts.add(null);
    await _settle(tester);
    service.signedOut = false;
    service.accounts.add('host');
    service.groups.add(_group);
    service.people.add(_people);
    await _settle(tester);
    expect(find.textContaining('Aina'), findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester, service);
  });
}
