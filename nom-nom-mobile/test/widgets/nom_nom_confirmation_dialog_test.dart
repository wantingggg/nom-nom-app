import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/nom_nom_confirmation_dialog.dart';

bool? _result;

Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  String confirmLabel = 'New Chat',
  bool destructive = false,
  Widget? content,
}) async {
  _result = null;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => _result = await showNomNomConfirmationDialog(
            context,
            title: 'Start a new chat?',
            description: 'Your current chat will remain in History.',
            confirmLabel: confirmLabel,
            destructive: destructive,
            content: content,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

ButtonStyle _confirmStyle(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton)).style!;
ButtonStyle _cancelStyle(WidgetTester tester) =>
    tester.widget<TextButton>(find.widgetWithText(TextButton, 'Cancel')).style!;

void main() {
  testWidgets('uses the approved type, colours and sizes', (tester) async {
    await _open(tester);
    final title = tester.widget<Text>(find.text('Start a new chat?')).style!;
    expect(title.fontFamily, AppTheme.displayFont);
    expect(title.fontSize, 25);
    expect(title.fontWeight, FontWeight.w400);
    final description = tester
        .widget<Text>(find.textContaining('Your current chat'))
        .style!;
    expect(description.fontFamily, AppTheme.poppinsFont);
    expect(description.fontSize, 13);
    expect(description.fontWeight, FontWeight.w400);
    expect(description.height, 1.5);
    final label = _confirmStyle(tester).textStyle!.resolve({})!;
    expect(label.fontFamily, AppTheme.poppinsFont);
    expect(label.fontSize, 13);
    expect(label.fontWeight, FontWeight.w500);
    expect(_confirmStyle(tester).backgroundColor!.resolve({}), AppTheme.brown);
    expect(
      _cancelStyle(tester).backgroundColor!.resolve({}),
      const Color(0xFFF3F0EB),
    );
    expect(
      _cancelStyle(tester).foregroundColor!.resolve({}),
      AppTheme.darkText,
    );
    expect(
      tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last.color,
      Colors.black54,
    );
  });

  testWidgets('a destructive action is deep brick red', (tester) async {
    await _open(tester, destructive: true);
    expect(
      _confirmStyle(tester).backgroundColor!.resolve({}),
      const Color(0xFFA63D32),
    );
  });

  testWidgets(
    'buttons stay 48 px high and the dialog at most 400 px wide',
    (tester) async {
      await _open(tester, size: const Size(1200, 800));
      for (final button in [
        find.byType(FilledButton),
        find.widgetWithText(TextButton, 'Cancel'),
      ]) {
        expect(tester.getSize(button).height, 48);
      }
      final surface = find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first;
      expect(tester.getSize(surface).width, 400);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('only confirming returns true', (tester) async {
    await _open(tester);
    await tester.tap(find.text('New Chat'));
    await tester.pumpAndSettle();
    expect(_result, isTrue);

    await _open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_result, isFalse);

    await _open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(_result, isFalse);
  });

  testWidgets('hover and focus use brand colours', (tester) async {
    await _open(tester);
    final cancelHover = _cancelStyle(
      tester,
    ).overlayColor!.resolve({WidgetState.hovered})!;
    expect(cancelHover.withValues(alpha: 1), AppTheme.brown);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      _cancelStyle(tester).side!.resolve({WidgetState.focused})!.color,
      AppTheme.darkText,
    );
    // Cancel comes first, so Enter after one Tab cannot confirm.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_result, isFalse);
  });

  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 568), 1.0),
    (const Size(320, 568), 2.0),
    (const Size(844, 390), 1.6),
  ]) {
    testWidgets('long labels fit $size at $scale', (tester) async {
      await _open(
        tester,
        size: size,
        textScale: scale,
        confirmLabel: 'Close & Leave Group',
        content: const Text('Extra content'),
      );
      expect(tester.takeException(), isNull);
      final button = find.byType(FilledButton);
      await tester.ensureVisible(button);
      final label = tester.getRect(find.text('Close & Leave Group'));
      final bounds = tester.getRect(button);
      expect(label.left >= bounds.left && label.right <= bounds.right, isTrue);
      expect(label.top >= bounds.top && label.bottom <= bounds.bottom, isTrue);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(_result, isTrue);
    });
  }
}
