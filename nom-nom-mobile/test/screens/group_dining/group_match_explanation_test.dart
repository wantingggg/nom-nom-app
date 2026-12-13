import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_matching_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/utils/group_match_explanation.dart';

Map<String, Object?> fit({
  String cuisine = 'matched',
  String budget = 'within',
  String distance = 'within',
}) => {
  'basis': 'current_details',
  'cuisine': cuisine,
  'budget': budget,
  'distance': distance,
};

void main() {
  group('sentence', () {
    test('everything that fits is named in one sentence', () {
      expect(
        groupMatchExplanation(fit()),
        "Based on current details, it matches your group's preferred "
        'cuisines, budget and distance.',
      );
    });

    test('unmet preferences follow "but"', () {
      expect(
        groupMatchExplanation(fit(distance: 'beyond')),
        "Based on current details, it matches your group's preferred "
        "cuisines and budget but is beyond your group's preferred distance.",
      );
      expect(
        groupMatchExplanation(fit(budget: 'over', distance: 'unknown')),
        "Based on current details, it matches your group's preferred "
        "cuisines but may exceed your group's budget.",
      );
      expect(
        groupMatchExplanation(
          fit(cuisine: 'unconfirmed', budget: 'over', distance: 'beyond'),
        ),
        "Based on current details, it has no confirmed match with your "
        "group's preferred cuisines, may exceed your group's budget and is "
        "beyond your group's preferred distance.",
      );
    });

    test('inferred cuisine and uncertain budget are qualified', () {
      expect(
        groupMatchExplanation(fit(cuisine: 'likely', budget: 'possible')),
        "Based on current details, it matches your group's preferred "
        "distance, likely matches your group's preferred cuisines and may "
        "fit your group's budget.",
      );
    });

    test('unknown evidence is left out, never guessed', () {
      expect(
        groupMatchExplanation(
          fit(cuisine: 'none', budget: 'unknown', distance: 'within'),
        ),
        "Based on current details, it matches your group's preferred "
        'distance.',
      );
      expect(
        groupMatchExplanation(
          fit(cuisine: 'none', budget: 'unknown', distance: 'unknown'),
        ),
        "Based on current details, its fit with your group's preferences "
        "can't be confirmed.",
      );
    });

    test('every combination is prefixed, group-level and free of amounts', () {
      for (final cuisine in ['matched', 'likely', 'unconfirmed', 'none']) {
        for (final budget in ['within', 'possible', 'over', 'unknown']) {
          for (final distance in ['within', 'beyond', 'unknown']) {
            final text = groupMatchExplanation(
              fit(cuisine: cuisine, budget: budget, distance: distance),
            )!;
            expect(text, startsWith('Based on current details'));
            expect(text, endsWith('.'));
            expect(text, isNot(matches(RegExp(r'\d|RM|km|%'))));
            expect(
              text.toLowerCase(),
              isNot(matches(RegExp(r'every|all members|everyone|each'))),
            );
            expect(text, isNot(contains('Match')));
          }
        }
      }
    });

    test('absent or malformed input shows no explanation', () {
      expect(groupMatchExplanation(null), isNull);
      expect(groupMatchExplanation('matched'), isNull);
      expect(groupMatchExplanation({...fit(), 'basis': 'original'}), isNull);
      expect(groupMatchExplanation({...fit(), 'cuisine': 'perfect'}), isNull);
      expect(groupMatchExplanation({...fit()}..remove('distance')), isNull);
    });
  });

  testWidgets('tapping the info icon reveals the one sentence', (tester) async {
    const sentence =
        "Based on current details, it matches your group's preferred "
        'cuisines, budget and distance.';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: GroupMatchInfo(explanation: sentence)),
        ),
      ),
    );
    expect(find.text(sentence), findsNothing);
    await tester.tap(find.byIcon(Icons.info_outline_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(sentence), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text(sentence), findsNothing);
  });

  group('compact tooltip', () {
    const long =
        "Based on current details, it likely matches your group's preferred "
        "cuisines and may fit your group's budget but is beyond your group's "
        'preferred distance.';

    Future<void> show(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment(0.6, -0.5),
              child: GroupMatchInfo(explanation: long),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.info_outline_rounded));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('solid dark-slate, rounded, white Poppins, max 260 wide', (
      tester,
    ) async {
      await show(tester, 400);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      final decoration = tooltip.decoration! as BoxDecoration;
      expect(decoration.color, AppTheme.darkText);
      expect(decoration.color!.a, 1.0);
      expect(decoration.borderRadius, BorderRadius.circular(10));
      expect(tooltip.textStyle!.color, Colors.white);
      expect(tooltip.textStyle!.fontFamily, AppTheme.poppinsFont);
      expect(tooltip.constraints!.maxWidth, 260);
      expect(tooltip.triggerMode, TooltipTriggerMode.tap);
      expect(tooltip.preferBelow, isTrue);

      final text = find.text(long);
      expect(text, findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(text).width, lessThanOrEqualTo(260 - 24));
      // Shown just below the icon, not across the screen.
      final icon = tester.getRect(find.byIcon(Icons.info_outline_rounded));
      final box = tester.getRect(text);
      expect(box.top, greaterThan(icon.bottom));
      expect(box.top - icon.bottom, lessThan(40));
      expect(box.left, greaterThanOrEqualTo(16));
      expect(box.right, lessThanOrEqualTo(400 - 16));
    });

    testWidgets('narrow screens shrink the tooltip without clipping', (
      tester,
    ) async {
      await show(tester, 240);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.constraints!.maxWidth, 240 - 32);
      final text = find.text(long);
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(text);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(240));
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
    });
  });
}
