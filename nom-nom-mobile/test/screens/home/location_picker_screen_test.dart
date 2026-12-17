import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';

LocationPickerSelection? _picked;

Future<void> _open(
  WidgetTester tester, {
  String selectedArea = 'Petaling Jaya',
  bool useCurrentLocation = false,
  String? exploring = 'Petaling Jaya',
  Size size = const Size(390, 844),
  double textScale = 1,
  double keyboard = 0,
}) async {
  _picked = null;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          viewInsets: EdgeInsets.only(bottom: keyboard),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => _picked = await Navigator.of(context).push(
            MaterialPageRoute<LocationPickerSelection>(
              builder: (_) => LocationPickerScreen(
                selectedArea: selectedArea,
                useCurrentLocation: useCurrentLocation,
                currentSearchArea: exploring,
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder _row(String area) =>
    find.ancestor(of: find.text(area), matching: find.byType(InkWell)).first;

void main() {
  testWidgets('shows the title, search area and grouped popular areas', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('Select Location'), findsOneWidget);
    final title = tester.widget<Text>(find.text('Select Location')).style!;
    expect(title.fontFamily, AppTheme.displayFont);
    expect(title.fontSize, 20);
    expect(title.fontWeight, FontWeight.w400);
    expect(find.text('Currently exploring Petaling Jaya'), findsOneWidget);
    final group = find.byKey(const Key('area-group'));
    Finder inGroup(IconData icon) =>
        find.descendant(of: group, matching: find.byIcon(icon));
    expect(inGroup(Icons.location_on_outlined), findsNothing);
    expect(inGroup(Icons.chevron_right_rounded), findsNothing);
    expect(find.byIcon(Icons.location_on_outlined), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Select Location')).dx,
      tester.getTopLeft(find.byIcon(Icons.location_on_outlined)).dx,
    );
    expect(tester.getSize(_row('Subang Jaya')).height, 48);
    expect(tester.getSize(_row('Use current location')).height, 48);
    expect(
      tester.widget<Text>(find.text('Petaling Jaya')).style?.color,
      AppTheme.brown,
    );
    expect(inGroup(Icons.check_rounded), findsOneWidget);
    expect(
      find.descendant(
        of: _row('Petaling Jaya'),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    // The card ends with its last row instead of filling the page.
    expect(tester.getSize(group).height, lessThan(260));
  });

  testWidgets('other screens show no search area', (tester) async {
    await _open(tester, selectedArea: '', exploring: null);
    expect(find.text('Select Location'), findsOneWidget);
    expect(find.textContaining('Currently exploring'), findsNothing);
  });

  testWidgets('all 47 areas can be scrolled to and chosen', (tester) async {
    expect(malaysianAreas, hasLength(47));
    await _open(tester);
    await tester.tap(find.text('All areas'));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byKey(const Key('area-group')),
      matching: find.byType(Scrollable),
    );
    for (final area in malaysianAreas) {
      await tester.scrollUntilVisible(
        find.text(area.name),
        60,
        scrollable: list,
      );
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text(malaysianAreas.last.name));
    await tester.pumpAndSettle();
    expect(_picked?.area?.name, malaysianAreas.last.name);
  });

  testWidgets('only the current location is ticked when it is in use', (
    tester,
  ) async {
    await _open(tester, useCurrentLocation: true);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('Use current location'));
    await tester.pumpAndSettle();
    expect(_picked?.useCurrentLocation, isTrue);
  });

  testWidgets('rows show warm feedback and a keyboard focus outline', (
    tester,
  ) async {
    await _open(tester);
    final row = tester.widget<InkWell>(_row('Subang Jaya'));
    final hover = row.overlayColor!.resolve({WidgetState.hovered})!;
    final pressed = row.overlayColor!.resolve({WidgetState.pressed})!;
    expect(hover.r, greaterThan(hover.b));
    expect(pressed.a, greaterThan(hover.a));

    Border? outline() {
      final container = tester.widget<Container>(
        find
            .descendant(
              of: _row('Subang Jaya'),
              matching: find.byType(Container),
            )
            .first,
      );
      return (container.foregroundDecoration as BoxDecoration?)?.border
          as Border?;
    }

    expect(outline(), isNull);
    for (var i = 0; i < 12 && outline() == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(outline()?.top.color, AppTheme.brown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_picked?.area?.name, 'Subang Jaya');
  });

  for (final c in [
    (size: const Size(320, 700), scale: 1.6, keyboard: 0.0),
    (size: const Size(375, 667), scale: 1.0, keyboard: 260.0),
  ]) {
    testWidgets('fits ${c.size} at ${c.scale} with keyboard ${c.keyboard}', (
      tester,
    ) async {
      await _open(
        tester,
        size: c.size,
        textScale: c.scale,
        keyboard: c.keyboard,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
