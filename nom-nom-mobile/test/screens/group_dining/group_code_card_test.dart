import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/group_code_card.dart';
import 'package:nom_nom_mobile/services/invite_sharing.dart';

class _Calls {
  final shared = <String>[];
  final origins = <Rect?>[];
  final copied = <String>[];
}

InviteSharing _sharing(
  _Calls calls, {
  ShareSheetResult result = ShareSheetResult.shared,
  Object? shareError,
  bool copyFails = false,
  bool canShare = true,
}) => InviteSharing(
  canShare: canShare,
  share: (text, origin) async {
    calls.shared.add(text);
    calls.origins.add(origin);
    if (shareError != null) throw shareError;
    return result;
  },
  copy: (text) async {
    if (copyFails) throw Exception('clipboard unavailable');
    calls.copied.add(text);
  },
);

Future<void> _show(
  WidgetTester tester,
  InviteSharing sharing, {
  String code = '038215',
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: GroupCodeCard(code: code, sharing: sharing),
          ),
        ),
      ),
    ),
  );
}

const _sharedMessage =
    '🍚 Let’s dine together!\n\n'
    'Join my dining group on Nom Nom and find our next favourite restaurant '
    'together.\n\n'
    'Group Code: 038215\n\n'
    'Open Nom Nom, go to Group Dining and enter the group code to join!';

void main() {
  test('the invitation carries the current code', () {
    expect(groupInviteMessage('038215'), _sharedMessage);
    expect(groupInviteMessage('123456'), contains('Group Code: 123456'));
  });

  test('only complete six-digit codes can be shared', () {
    expect(isShareableGroupCode('038215'), isTrue);
    for (final code in [null, '', '03821', '0382155', '03821a', 38215]) {
      expect(isShareableGroupCode(code), isFalse, reason: '$code');
    }
  });

  testWidgets('keeps the card style', (tester) async {
    await _show(tester, _sharing(_Calls()));
    final box = tester.widget<Container>(
      find
          .ancestor(of: find.text('038215'), matching: find.byType(Container))
          .last,
    );
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.color, const Color(0xFFFFFAE8));
    expect(decoration.border, Border.all(color: const Color(0xFFFFD66B)));
    expect(decoration.borderRadius, BorderRadius.circular(8));
    expect(box.padding, const EdgeInsets.all(12));
  });

  testWidgets('the copy icon copies only the code', (tester) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls));
    await tester.tap(find.byTooltip('Copy group code'));
    await tester.pump();
    expect(calls.copied, ['038215']);
    expect(calls.shared, isEmpty);
    expect(find.text('Code copied'), findsOneWidget);
  });

  testWidgets('a failed copy says so and never claims success', (tester) async {
    await _show(tester, _sharing(_Calls(), copyFails: true));
    await tester.tap(find.byTooltip('Copy group code'));
    await tester.pump();
    expect(find.text('Code copied'), findsNothing);
    expect(
      find.text('The code couldn’t be copied. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('Share Invite opens the share sheet from the button', (
    tester,
  ) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls));
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(calls.shared, [_sharedMessage]);
    final origin = calls.origins.single!;
    expect(origin, tester.getRect(find.byType(FilledButton)));
    expect(calls.copied, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('closing the share sheet does nothing else', (tester) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls, result: ShareSheetResult.dismissed));
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(calls.shared, hasLength(1));
    expect(calls.copied, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    // The button can be used again.
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(calls.shared, hasLength(2));
  });

  testWidgets('a failed share copies the invitation instead', (tester) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls, shareError: Exception('no sheet')));
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(calls.copied, [_sharedMessage]);
    expect(
      find.text('Sharing isn’t available, so the invitation was copied.'),
      findsOneWidget,
    );
  });

  testWidgets('an unsupported share copies the invitation instead', (
    tester,
  ) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls, result: ShareSheetResult.unsupported));
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(calls.copied, [_sharedMessage]);
  });

  testWidgets('without sharing the button copies the invitation', (
    tester,
  ) async {
    final calls = _Calls();
    await _show(tester, _sharing(calls, canShare: false));
    expect(find.text('Share Invite'), findsNothing);
    await tester.tap(find.text('Copy Invitation'));
    await tester.pump();
    expect(calls.shared, isEmpty);
    expect(calls.copied, [_sharedMessage]);
    expect(find.text('Invitation copied'), findsOneWidget);
    expect(find.bySemanticsLabel('Copy group invitation'), findsOneWidget);
  });

  testWidgets('when sharing and copying both fail it says so', (tester) async {
    final calls = _Calls();
    await _show(
      tester,
      _sharing(calls, shareError: Exception('no sheet'), copyFails: true),
    );
    await tester.tap(find.text('Share Invite'));
    await tester.pump();
    expect(find.text('Invitation copied'), findsNothing);
    expect(
      find.text('Sharing isn’t available, so the invitation was copied.'),
      findsNothing,
    );
    expect(
      find.text(
        'The invitation couldn’t be shared or copied. Please try again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a code that is not ready shows no controls', (tester) async {
    await _show(tester, _sharing(_Calls()), code: '');
    expect(find.byTooltip('Copy group code'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('DINING GROUP CODE'), findsOneWidget);
  });

  testWidgets('an unexpected long code wraps inside the card', (tester) async {
    await _show(tester, _sharing(_Calls()), code: 'A' * 32);
    expect(tester.takeException(), isNull);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('controls have labels and 44 px targets', (tester) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, _sharing(_Calls()));
    expect(find.bySemanticsLabel('Share group invitation'), findsOneWidget);
    // The tooltip is what screen readers announce for the icon.
    expect(
      tester.getSemantics(find.byType(IconButton)),
      matchesSemantics(
        tooltip: 'Copy group code',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );
    final copy = tester.getSize(find.byType(IconButton));
    expect(copy.width, greaterThanOrEqualTo(44));
    expect(copy.height, greaterThanOrEqualTo(44));
    expect(
      tester.getSize(find.byType(FilledButton)).height,
      greaterThanOrEqualTo(44),
    );
    semantics.dispose();
  });

  for (final (width, scale) in [(320.0, 1.0), (320.0, 1.35), (390.0, 1.35)]) {
    testWidgets('fits at $width px with text at $scale×', (tester) async {
      await _show(
        tester,
        _sharing(_Calls()),
        size: Size(width, 700),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(
        find
            .ancestor(of: find.text('038215'), matching: find.byType(Container))
            .last,
      );
      for (final part in [
        find.text('038215'),
        find.byType(IconButton),
        find.byType(FilledButton),
      ]) {
        final rect = tester.getRect(part);
        expect(card.contains(rect.topLeft), isTrue);
        expect(rect.right, lessThanOrEqualTo(card.right + 0.01));
      }
    });
  }
}
