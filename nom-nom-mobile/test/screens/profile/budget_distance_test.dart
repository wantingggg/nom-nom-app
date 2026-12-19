import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/profile/budget_distance_screen.dart';

const _errorTitle = 'Could not load your preferences';
const _saved = <String, dynamic>{
  'budgetPerPerson': 60,
  'preferredDistanceKm': 8,
};

class _Backend {
  String? uid = 'first';
  final loads = <Completer<Map<String, dynamic>>>[];
  final saves = <({String? uid, double budget, double distance})>[];

  Future<Map<String, dynamic>> load() {
    loads.add(Completer());
    return loads.last.future;
  }

  Future<void> save({
    required double budgetPerPerson,
    required double preferredDistanceKm,
  }) async => saves.add((
    uid: uid,
    budget: budgetPerPerson,
    distance: preferredDistanceKm,
  ));
}

Future<_Backend> _open(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1000, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final backend = _Backend();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => BudgetDistanceScreen(
                  currentUid: () => backend.uid,
                  loadProfile: backend.load,
                  savePreferences: backend.save,
                ),
              ),
            ),
            child: const Text('Profile'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Profile'));
  // Not pumpAndSettle: the loading indicator never settles.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return backend;
}

final _saveButton = find.text('Save Preferences');

Future<void> _save(WidgetTester tester) async {
  await tester.tap(_saveButton);
  await tester.pumpAndSettle();
}

void _expectBlocked(_Backend backend) {
  expect(find.text(_errorTitle), findsOneWidget);
  expect(find.text('Try again'), findsOneWidget);
  expect(_saveButton, findsNothing);
  expect(find.byType(Slider), findsNothing);
  expect(backend.saves, isEmpty);
}

/// The value shown above a slider.
Finder _value(String text) => find.text(text, findRichText: true);

void main() {
  testWidgets('nothing can be edited or saved while loading', (tester) async {
    final backend = await _open(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_saveButton, findsNothing);
    expect(find.byType(Slider), findsNothing);
    backend.loads.single.complete(_saved);
    await tester.pumpAndSettle();
    expect(_value('RM 60'), findsOneWidget);
    expect(_value('8 km'), findsOneWidget);
  });

  testWidgets('a failed load blocks saving; Try again restores saved values', (
    tester,
  ) async {
    final backend = await _open(tester);
    backend.loads.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    _expectBlocked(backend);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(backend.loads, hasLength(2));
    backend.loads.last.complete(_saved);
    await tester.pumpAndSettle();

    // Change only the budget; the saved distance is kept.
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(45);
    await tester.pump();
    expect(_value('RM 45'), findsOneWidget);
    await _save(tester);
    expect(backend.saves, [(uid: 'first', budget: 45.0, distance: 8.0)]);
    expect(find.text('Profile'), findsOneWidget);
  });

  for (final (label, profile) in <(String, Map<String, dynamic>)>[
    ('missing', {}),
    ('malformed budget', {..._saved, 'budgetPerPerson': '60'}),
    ('malformed distance', {..._saved, 'preferredDistanceKm': 'far'}),
  ]) {
    testWidgets('$label profile data blocks saving', (tester) async {
      final backend = await _open(tester);
      backend.loads.single.complete(profile);
      await tester.pumpAndSettle();
      _expectBlocked(backend);
    });
  }

  testWidgets('a profile without budget or distance can still be edited', (
    tester,
  ) async {
    final backend = await _open(tester);
    backend.loads.single.complete({'onboardingCompleted': true});
    await tester.pumpAndSettle();
    expect(_value('Not set'), findsNWidgets(2));
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(40);
    tester.widget<Slider>(find.byType(Slider).last).onChanged!(5);
    await tester.pump();
    await _save(tester);
    expect(backend.saves, [(uid: 'first', budget: 40.0, distance: 5.0)]);
  });

  testWidgets('a reply for the previous account is not used', (tester) async {
    final backend = await _open(tester);
    backend.uid = 'second';
    backend.loads.single.complete(_saved);
    await tester.pumpAndSettle();
    _expectBlocked(backend);

    // Try again loads the account that is signed in now.
    await tester.tap(find.text('Try again'));
    await tester.pump();
    backend.loads.last.complete({
      'budgetPerPerson': 30,
      'preferredDistanceKm': 2,
    });
    await tester.pumpAndSettle();
    await _save(tester);
    expect(backend.saves, [(uid: 'second', budget: 30.0, distance: 2.0)]);
  });

  for (final next in ['second', null]) {
    testWidgets('an account change while editing blocks saving (now $next)', (
      tester,
    ) async {
      final backend = await _open(tester);
      backend.loads.single.complete(_saved);
      await tester.pumpAndSettle();
      backend.uid = next;
      await _save(tester);
      _expectBlocked(backend);
    });
  }

  testWidgets('a reply after leaving the screen is ignored', (tester) async {
    final backend = await _open(tester);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    backend.loads.single.complete(_saved);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(backend.saves, isEmpty);
  });
}
