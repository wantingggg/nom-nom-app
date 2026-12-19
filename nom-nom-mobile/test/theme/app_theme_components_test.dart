import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';

const _green = Color(0xFF367A50);

Future<void> _pump(WidgetTester tester, Widget child, {ThemeData? theme}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        home: Scaffold(body: Center(child: child)),
      ),
    );

TextStyle _painted(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.text(text)).text.style!;

Color? _iconColor(WidgetTester tester) =>
    IconTheme.of(tester.element(find.byType(Icon))).color;

BorderSide _border(WidgetTester tester) {
  final material = tester.widget<Material>(
    find.descendant(
      of: find.bySubtype<OutlinedButton>(),
      matching: find.byType(Material),
    ),
  );
  return (material.shape! as OutlinedBorder).side;
}

void main() {
  testWidgets('plain buttons are brown, in the main font, at the same size', (
    tester,
  ) async {
    final before = AppTheme.light.copyWith(
      textButtonTheme: const TextButtonThemeData(),
      outlinedButtonTheme: const OutlinedButtonThemeData(),
    );
    for (final button in [
      TextButton.icon(
        onPressed: () {},
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Try again'),
      ),
      OutlinedButton.icon(
        onPressed: () {},
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Try again'),
      ),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, button, theme: before);
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byWidget(button));
      await tester.pumpWidget(const SizedBox()); // No theme animation.
      await _pump(tester, button);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byWidget(button)), size);
      expect(_painted(tester, 'Try again').color, AppTheme.brown);
      expect(_painted(tester, 'Try again').fontFamily, AppTheme.poppinsFont);
      expect(_iconColor(tester), AppTheme.brown);
    }
    expect(_border(tester).color, AppTheme.brown);
  });

  testWidgets('a button with its own colours keeps them', (tester) async {
    await _pump(
      tester,
      OutlinedButton.icon(
        onPressed: () {},
        style: OutlinedButton.styleFrom(
          foregroundColor: _green,
          side: const BorderSide(color: _green),
          textStyle: const TextStyle(fontFamily: AppTheme.condensedFont),
        ),
        icon: const Icon(Icons.check),
        label: const Text('Yes'),
      ),
    );
    expect(_painted(tester, 'Yes').color, _green);
    expect(_painted(tester, 'Yes').fontFamily, AppTheme.condensedFont);
    expect(_iconColor(tester), _green);
    expect(_border(tester).color, _green);
  });

  testWidgets('a disabled button still looks disabled', (tester) async {
    await _pump(
      tester,
      OutlinedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.check),
        label: const Text('Off'),
      ),
    );
    expect(_painted(tester, 'Off').color, isNot(AppTheme.brown));
    expect(_iconColor(tester), isNot(AppTheme.brown));
    expect(_border(tester).color, isNot(AppTheme.brown));
  });

  testWidgets('snackbars are dark slate with white text in the main font', (
    tester,
  ) async {
    await _pump(tester, const SizedBox());
    ScaffoldMessenger.of(
      tester.element(find.byType(SizedBox).last),
    ).showSnackBar(const SnackBar(content: Text('Saved.')));
    await tester.pumpAndSettle();
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(material.color, AppTheme.darkText);
    final text = _painted(tester, 'Saved.');
    expect(text.color, Colors.white);
    expect(text.fontFamily, AppTheme.poppinsFont);
  });

  testWidgets('a field error is red in the main font', (tester) async {
    await _pump(
      tester,
      const TextField(decoration: InputDecoration(errorText: 'Required')),
    );
    await tester.pumpAndSettle();
    expect(_painted(tester, 'Required').color, AppTheme.error);
    expect(_painted(tester, 'Required').fontFamily, AppTheme.poppinsFont);
  });

  test('progress bars and pull to refresh use the app palette', () {
    final theme = AppTheme.light.progressIndicatorTheme;
    expect(theme.color, AppTheme.brown);
    expect(theme.linearTrackColor, AppTheme.progressTrack);
    expect(theme.refreshBackgroundColor, Colors.white);
  });
}
