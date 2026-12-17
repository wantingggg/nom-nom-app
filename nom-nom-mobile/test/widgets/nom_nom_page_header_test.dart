import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_page_header.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget header, {
  double width = 390,
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: header),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'settings and list pages differ only in spacing',
    (tester) async {
      for (final (header, gap, left) in [
        (const NomNomPageHeader(title: 'Title', subtitle: 'Sub'), 32.0, 0.0),
        (
          const NomNomPageHeader.list(title: 'Title', subtitle: 'Sub'),
          16.0,
          24.0,
        ),
      ]) {
        await _pump(tester, header);
        final back = tester.getRect(find.byType(IconButton));
        final title = tester.getRect(find.text('Title'));
        expect(back.size, const Size(48, 48));
        expect(title.top - back.bottom, gap);
        expect(title.left, left);
        expect(back.left, left);
        expect(tester.getRect(find.text('Sub')).left, left);
        final style = tester.widget<Text>(find.text('Title')).style!;
        expect(style.fontFamily, AppTheme.displayFont);
        expect(style.fontSize, 20);
        expect(style.fontWeight, FontWeight.w400);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('wraps on a narrow screen with large text', (tester) async {
    await _pump(
      tester,
      const NomNomPageHeader.list(
        title: 'Group Recommendations',
        subtitle: 'Stay updated on your group dining activities.',
      ),
      width: 320,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back closes the page', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  const Scaffold(body: NomNomPageHeader.list(title: 'Second')),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
  });
}
