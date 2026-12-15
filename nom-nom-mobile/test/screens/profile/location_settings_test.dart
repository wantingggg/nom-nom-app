import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/screens/profile/location_settings_screen.dart';

class _Save {
  final calls = <({bool useCurrentLocation, String? baseArea})>[];

  Future<void> call({
    required bool useCurrentLocation,
    String? baseArea,
  }) async {
    calls.add((useCurrentLocation: useCurrentLocation, baseArea: baseArea));
  }
}

/// A placeholder Profile page that opens Location Settings, so Back and Save
/// can be checked against a real route.
Future<_Save> _open(
  WidgetTester tester,
  Map<String, dynamic> profile, {
  Future<LocationPickerSelection?> Function(BuildContext, String)? pickArea,
  double width = 390,
  double textScale = 1,
}) async {
  tester.view.physicalSize = Size(width * 3, 2532);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final save = _Save();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => LocationSettingsScreen(
                  loadProfile: () async => profile,
                  saveLocation: save.call,
                  pickArea: pickArea,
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
  await tester.pumpAndSettle();
  return save;
}

Text _fieldText(WidgetTester tester) => tester.widget<Text>(
  find.descendant(
    of: find.byKey(const Key('base-area-field')),
    matching: find.byType(Text),
  ),
);

Future<void> _save(WidgetTester tester) async {
  final button = find.byKey(const Key('save-location'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _toggleCurrentLocation(WidgetTester tester) async {
  await tester.tap(find.byType(Switch));
  await tester.pumpAndSettle();
}

Future<LocationPickerSelection?> Function(BuildContext, String) _picks(
  String name,
  List<String> opened,
) => (context, selected) async {
  opened.add(selected);
  return LocationPickerSelection.area(findMalaysianArea(name)!);
};

void main() {
  test('saved names resolve as in Home, Bite Directory and Favourites', () {
    expect(resolveSavedArea('Sunway')!.name, 'Bandar Sunway');
    expect(resolveSavedArea('Bandar Sunway')!.name, 'Bandar Sunway');
    expect(resolveSavedArea('Ipoh')!.name, 'Ipoh');
    expect(resolveSavedArea('Somewhere Else'), isNull);
    expect(resolveSavedArea(null), isNull);
    expect(malaysianAreas, hasLength(47));
  });

  group('loading and saving without changes keeps the stored value', () {
    for (final (stored, shown) in [
      ('Sunway', 'Bandar Sunway'),
      ('Bandar Sunway', 'Bandar Sunway'),
      ('Ipoh', 'Ipoh'),
      ('KLCC', 'KLCC'),
    ]) {
      testWidgets('$stored shows as $shown and saves as $stored', (
        tester,
      ) async {
        final save = await _open(tester, {
          'useCurrentLocation': false,
          'baseArea': stored,
        });
        expect(_fieldText(tester).data, shown);
        expect(find.byKey(const Key('unrecognised-area-note')), findsNothing);
        await _save(tester);
        expect(save.calls.single, (
          useCurrentLocation: false,
          baseArea: stored,
        ));
        expect(find.byType(LocationSettingsScreen), findsNothing);
      });
    }
  });

  testWidgets('choosing another area opens the 47-area picker and saves it', (
    tester,
  ) async {
    final opened = <String>[];
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Sunway',
    }, pickArea: _picks('Ipoh', opened));
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    expect(opened, ['Bandar Sunway']);
    expect(_fieldText(tester).data, 'Ipoh');
    await _save(tester);
    expect(save.calls.single, (useCurrentLocation: false, baseArea: 'Ipoh'));
  });

  testWidgets('the real picker lists all 47 areas and returns a choice', (
    tester,
  ) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Bandar Sunway',
    });
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    expect(find.byType(LocationPickerScreen), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Ipoh');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ipoh').last);
    await tester.pumpAndSettle();
    expect(find.byType(LocationPickerScreen), findsNothing);
    expect(_fieldText(tester).data, 'Ipoh');
    await _save(tester);
    expect(save.calls.single.baseArea, 'Ipoh');
  });

  testWidgets('an unrecognised saved value is kept until replaced', (
    tester,
  ) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Somewhere Else',
    });
    expect(_fieldText(tester).data, 'Somewhere Else');
    expect(find.byKey(const Key('unrecognised-area-note')), findsOneWidget);
    expect(find.text('Bandar Sunway'), findsNothing);
    await _save(tester);
    expect(save.calls.single, (
      useCurrentLocation: false,
      baseArea: 'Somewhere Else',
    ));
  });

  testWidgets('an unrecognised value is replaced only by a choice', (
    tester,
  ) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Somewhere Else',
    }, pickArea: _picks('KLCC', []));
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unrecognised-area-note')), findsNothing);
    await _save(tester);
    expect(save.calls.single.baseArea, 'KLCC');
  });

  testWidgets('no saved area: nothing is chosen for the user', (tester) async {
    final save = await _open(tester, {'useCurrentLocation': true});
    expect(_fieldText(tester).data, 'Choose an area');
    expect(find.text('Sunway'), findsNothing);
    expect(find.text('Bandar Sunway'), findsNothing);

    // Turning current location off requires an explicit choice.
    await _toggleCurrentLocation(tester);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('save-location')),
    );
    expect(button.onPressed, isNull);
    await _save(tester);
    expect(save.calls, isEmpty);
  });

  testWidgets('current location on saves without a base area', (tester) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Ipoh',
    });
    await _toggleCurrentLocation(tester);
    final field = tester.widget<InkWell>(
      find.byKey(const Key('base-area-field')),
    );
    expect(field.onTap, isNull, reason: 'greyed out while GPS is on');
    await _save(tester);
    expect(save.calls.single, (useCurrentLocation: true, baseArea: null));
  });

  testWidgets('turning current location on and off keeps the chosen area', (
    tester,
  ) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Bandar Sunway',
    }, pickArea: _picks('Petaling Jaya', []));
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    await _toggleCurrentLocation(tester);
    await _toggleCurrentLocation(tester);
    expect(_fieldText(tester).data, 'Petaling Jaya');
    await _save(tester);
    expect(save.calls.single, (
      useCurrentLocation: false,
      baseArea: 'Petaling Jaya',
    ));
  });

  testWidgets('choosing current location in the picker turns the switch on', (
    tester,
  ) async {
    final save = await _open(
      tester,
      {'useCurrentLocation': false, 'baseArea': 'Ipoh'},
      pickArea: (context, selected) async =>
          const LocationPickerSelection.current(),
    );
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(save.calls, isEmpty, reason: 'nothing saved until Save');
    // Switching back off restores Ipoh.
    await _toggleCurrentLocation(tester);
    expect(_fieldText(tester).data, 'Ipoh');
  });

  testWidgets('Back and a dismissed picker save nothing', (tester) async {
    final save = await _open(tester, {
      'useCurrentLocation': false,
      'baseArea': 'Ipoh',
    }, pickArea: (context, selected) async => null);
    await tester.tap(find.byKey(const Key('base-area-field')));
    await tester.pumpAndSettle();
    expect(_fieldText(tester).data, 'Ipoh');
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(LocationSettingsScreen), findsNothing);
    expect(save.calls, isEmpty);
  });

  for (final (width, scale) in [(320.0, 1.0), (320.0, 1.6)]) {
    testWidgets('fits $width px at text x$scale and scrolls to Save', (
      tester,
    ) async {
      final save = await _open(
        tester,
        {
          'useCurrentLocation': false,
          'baseArea': 'A very long saved area name outside the shared list',
        },
        width: width,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      await _save(tester);
      expect(save.calls, hasLength(1));
    });
  }
}
