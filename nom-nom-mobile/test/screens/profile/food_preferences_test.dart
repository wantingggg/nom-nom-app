import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/profile/food_preferences_screen.dart';

const _errorTitle = 'Could not load your preferences';
const _saved = <String, dynamic>{
  'halalRequired': true,
  'cuisinePreferences': ['japanese'],
  'dietaryPreferences': ['vegetarian'],
};

class _Backend {
  String? uid = 'first';
  final loads = <Completer<Map<String, dynamic>>>[];
  final saves =
      <({String? uid, bool halal, List<String> cuisines, List<String> diet})>[];

  Future<Map<String, dynamic>> load() {
    loads.add(Completer());
    return loads.last.future;
  }

  Future<void> save({
    required bool halalRequired,
    required List<String> cuisinePreferences,
    required List<String> dietaryPreferences,
  }) async => saves.add((
    uid: uid,
    halal: halalRequired,
    cuisines: cuisinePreferences,
    diet: dietaryPreferences,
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
                builder: (_) => FoodPreferencesScreen(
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

void _expectBlocked(_Backend backend) {
  expect(find.text(_errorTitle), findsOneWidget);
  expect(find.text('Try again'), findsOneWidget);
  expect(_saveButton, findsNothing);
  expect(find.byType(Switch), findsNothing);
  expect(backend.saves, isEmpty);
}

void main() {
  testWidgets('nothing can be edited or saved while loading', (tester) async {
    final backend = await _open(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_saveButton, findsNothing);
    expect(find.byType(Switch), findsNothing);
    backend.loads.single.complete(_saved);
    await tester.pumpAndSettle();
    expect(_saveButton, findsOneWidget);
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
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.textContaining('Korean'));
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();
    final save = backend.saves.single;
    expect(save.uid, 'first');
    expect(save.halal, isTrue);
    expect(save.cuisines, ['japanese', 'korean']);
    // Hidden, but kept.
    expect(save.diet, ['vegetarian']);
    expect(find.text('Profile'), findsOneWidget);
  });

  for (final (label, profile) in <(String, Map<String, dynamic>)>[
    ('missing', {}),
    ('malformed cuisines', {..._saved, 'cuisinePreferences': 'japanese'}),
    ('malformed Halal', {..._saved, 'halalRequired': 'yes'}),
  ]) {
    testWidgets('$label profile data blocks saving', (tester) async {
      final backend = await _open(tester);
      backend.loads.single.complete(profile);
      await tester.pumpAndSettle();
      _expectBlocked(backend);
    });
  }

  testWidgets('a profile without food preferences can still be edited', (
    tester,
  ) async {
    final backend = await _open(tester);
    backend.loads.single.complete({'onboardingCompleted': true});
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Korean'));
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();
    expect(backend.saves.single.cuisines, ['korean']);
    expect(backend.saves.single.halal, isFalse);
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
      'halalRequired': false,
      'cuisinePreferences': ['thai'],
    });
    await tester.pumpAndSettle();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();
    expect(backend.saves.single.uid, 'second');
    expect(backend.saves.single.cuisines, ['thai']);
    expect(backend.saves.single.diet, isEmpty);
  });

  for (final next in ['second', null]) {
    testWidgets('an account change while editing blocks saving (now $next)', (
      tester,
    ) async {
      final backend = await _open(tester);
      backend.loads.single.complete(_saved);
      await tester.pumpAndSettle();
      backend.uid = next;
      await tester.tap(_saveButton);
      await tester.pumpAndSettle();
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
