import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_dining_screen.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/services/group_dining_service.dart';

/// No active group; records backend calls. A call can be held open.
class _Service implements GroupDiningService {
  final calls = <Map<String, dynamic>>[];
  Completer<String>? pending;

  @override
  String get uid => 'user-a';

  @override
  Future<String?> activeGroup() async => null;

  @override
  Future<String> call(Map<String, dynamic> data) {
    calls.add(data);
    return pending?.future ?? Future.error(StateError('stop here'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  _Service service, {
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width * 3, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(home: GroupDiningScreen(service: service)),
  );
  await tester.pumpAndSettle();
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

void main() {
  testWidgets('Host and Join cards share the warm neutral style', (
    tester,
  ) async {
    await _pump(tester, _Service());

    expect(find.text('Cozy Group Dining Room'), findsOneWidget);
    expect(find.text('Host a Group'), findsOneWidget);
    expect(find.text('Join a Table'), findsOneWidget);

    // Solid brown Create Group, outlined brown Join Group, both 48 px.
    final create = tester.widget(_button('Create Group'));
    final join = tester.widget(_button('Join Group'));
    expect(create, isA<FilledButton>());
    expect(join, isA<OutlinedButton>());
    expect(
      (create as FilledButton).style!.backgroundColor!.resolve({}),
      const Color(0xFF92400E),
    );
    expect(
      (join as OutlinedButton).style!.foregroundColor!.resolve({}),
      const Color(0xFF92400E),
    );
    expect(tester.getSize(_button('Create Group')).height, 48);
    expect(tester.getSize(_button('Join Group')).height, 48);
    expect(
      tester.getSize(find.byKey(const Key('group-name-field'))).height,
      tester.getSize(find.byKey(const Key('group-code-field'))).height,
    );

    // No green left anywhere on the entry screen.
    final greens = [
      const Color(0xFF008059),
      const Color(0xFF9CEBC9),
      const Color(0xFFE6FAEF),
    ];
    for (final box in tester.widgetList<Container>(find.byType(Container))) {
      final decoration = box.decoration;
      if (decoration is BoxDecoration) {
        expect(greens.contains(decoration.color), isFalse);
        final border = decoration.border;
        if (border is Border) {
          expect(greens.contains(border.top.color), isFalse);
        }
      }
    }

    // The location control replaces the 📍 emoji.
    expect(find.textContaining('📍'), findsNothing);
    expect(find.text('Choose shared location'), findsOneWidget);
    expect(find.byIcon(Icons.location_on_outlined), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
  });

  testWidgets('choosing a location shows it and keeps the existing flow', (
    tester,
  ) async {
    await _pump(tester, _Service());

    await tester.tap(find.byKey(const Key('choose-shared-location')));
    await tester.pumpAndSettle();
    expect(find.byType(LocationPickerScreen), findsOneWidget);
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .pop(
          const LocationPickerSelection.area(
            MalaysianArea(
              name: 'Bandar Sunway',
              latitude: 3.07,
              longitude: 101.6,
            ),
          ),
        );
    await tester.pumpAndSettle();

    expect(find.text('Bandar Sunway'), findsOneWidget);
    expect(find.text('Choose shared location'), findsNothing);

    // Current location is not allowed for a group, as before.
    await tester.tap(find.byKey(const Key('choose-shared-location')));
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .pop(const LocationPickerSelection.current());
    await tester.pumpAndSettle();
    expect(
      find.text('Please choose an area for the shared location.'),
      findsOneWidget,
    );
  });

  testWidgets('validation runs before any backend call', (tester) async {
    final service = _Service();
    await _pump(tester, service);

    await tester.ensureVisible(_button('Create Group'));
    await tester.tap(_button('Create Group'));
    await tester.pump();
    expect(
      find.text('Enter a group name and choose a location.'),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const Key('group-code-field')), '12a45');
    expect(find.text('1245'), findsOneWidget, reason: 'digits only');
    await tester.ensureVisible(_button('Join Group'));
    await tester.tap(_button('Join Group'));
    await tester.pump();
    expect(find.text('Enter the 6-digit invitation code.'), findsOneWidget);
    expect(service.calls, isEmpty);
  });

  testWidgets('joining shows the busy state and blocks a second submit', (
    tester,
  ) async {
    final service = _Service()..pending = Completer<String>();
    await _pump(tester, service);

    await tester.enterText(find.byKey(const Key('group-code-field')), '123456');
    await tester.ensureVisible(_button('Join Group'));
    await tester.tap(_button('Join Group'));
    await tester.pump();
    expect(service.calls.single, {'action': 'join', 'code': '123456'});
    expect(find.text('Please wait...'), findsNWidgets(2));
    final join = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Please wait...'),
    );
    expect(join.onPressed, isNull);
    final location = tester.widget<InkWell>(
      find.byKey(const Key('choose-shared-location')),
    );
    expect(location.onTap, isNull);

    service.pending!.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Join Group'), findsOneWidget);
    expect(service.calls, hasLength(1));
  });

  testWidgets('fits a 320 px phone with a long area name', (tester) async {
    await _pump(tester, _Service(), width: 320);
    await tester.tap(find.byKey(const Key('choose-shared-location')));
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .pop(
          const LocationPickerSelection.area(
            MalaysianArea(
              name: 'Taman Tun Dr Ismail and the surrounding neighbourhoods',
              latitude: 3.15,
              longitude: 101.63,
            ),
          ),
        );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
