import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoTheme;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';

const _selection = Color(0xFFFEF3C7);
const _brown = Color(0xFF92400E);

void main() {
  testWidgets(
    'fields and selectable text share the selection colours',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: Column(
              children: [
                TextField(),
                TextField(obscureText: true),
                SelectableText('038215'),
              ],
            ),
          ),
        ),
      );
      // Focused, because an unfocused SelectableText hides its selection.
      await tester.longPress(find.text('038215'));
      await tester.pumpAndSettle();
      final fields = tester.widgetList<EditableText>(find.byType(EditableText));
      expect(fields, hasLength(3));
      for (final field in fields) {
        expect(field.cursorColor, _brown);
      }
      expect(fields.last.selectionColor, _selection);

      await tester.enterText(find.byType(TextField).first, 'ramen');
      await tester.pumpAndSettle();
      final element = tester.element(find.byType(EditableText).first);
      expect((element.widget as EditableText).selectionColor, _selection);
      // iOS handles use the first of these, Android handles the second.
      expect(CupertinoTheme.of(element).selectionHandleColor, _brown);
      expect(TextSelectionTheme.of(element).selectionHandleColor, _brown);
    },
    variant: TargetPlatformVariant.all(),
  );

  testWidgets('a field with an error keeps the error-coloured cursor', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: TextField(decoration: InputDecoration(errorText: 'Required')),
        ),
      ),
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).cursorColor,
      AppTheme.light.colorScheme.error,
    );
  });

  test('only the handle colour is set for Cupertino widgets', () {
    final cupertino = AppTheme.light.cupertinoOverrideTheme!;
    expect(cupertino.selectionHandleColor, _brown);
    expect(cupertino.primaryColor, isNull);
    expect(cupertino.primaryContrastingColor, isNull);
    expect(cupertino.barBackgroundColor, isNull);
    expect(cupertino.scaffoldBackgroundColor, isNull);
    expect(cupertino.textTheme, isNull);
    expect(cupertino.brightness, isNull);
  });

  test('no screen sets its own cursor or selection colours', () {
    final overrides = RegExp(
      r'cursorColor|cursorErrorColor|selectionColor|selectionHandleColor|'
      r'selectionControls|TextSelectionTheme',
    );
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where((file) => !file.path.endsWith('theme/app_theme.dart'))
        .where((file) => overrides.hasMatch(file.readAsStringSync()))
        .map((file) => file.path);
    expect(files, isEmpty);
  });
}
