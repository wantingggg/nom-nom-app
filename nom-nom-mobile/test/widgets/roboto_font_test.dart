import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/bottom_navigation_bar.dart';

void main() {
  const weights = {'Regular': 400, 'Bold': 700};

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Tests cannot use system fonts, so Roboto also stands in for iOS's.
    for (final family in ['Roboto', AppTheme.poppinsFont]) {
      final loader = FontLoader(family);
      for (final weight in weights.keys) {
        final bytes = File('assets/fonts/Roboto-$weight.ttf').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }
  });

  test('iOS uses the system font, which no bundled font replaces', () async {
    expect(AppTheme.poppinsFont, 'CupertinoSystemText');
    final manifest =
        json.decode(await rootBundle.loadString('FontManifest.json')) as List;
    expect(
      manifest.cast<Map>().map((entry) => entry['family']),
      isNot(contains(AppTheme.poppinsFont)),
    );
  });

  test('Roboto is registered in two weights with its licence', () async {
    final manifest =
        json.decode(await rootBundle.loadString('FontManifest.json')) as List;
    Map? family(String name) => manifest.cast<Map>().where((entry) {
      return entry['family'] == name;
    }).singleOrNull;
    expect(family('Roboto')!['fonts'], [
      for (final MapEntry(:key, :value) in weights.entries)
        {'asset': 'assets/fonts/Roboto-$key.ttf', 'weight': value},
    ]);
    expect(
      await rootBundle.loadString('assets/fonts/Roboto-LICENSE.txt'),
      contains('Apache License'),
    );
    expect(family('Poppins'), isNull);
    expect(family('DMSerifDisplay'), isNotNull);
    expect(family('PlusJakartaSans'), isNotNull);
    expect(family('Roboto_Condensed'), isNotNull);
    expect(AppTheme.light.textTheme.bodySmall!.fontFamily, 'PlusJakartaSans');
  });

  test('500 is drawn as Regular and 600 as Bold', () async {
    Future<Uint8List> draw(FontWeight weight) async {
      final painter = TextPainter(
        text: TextSpan(
          text: 'Group Dining',
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 40,
            fontWeight: weight,
            color: Colors.black,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), Offset.zero);
      painter.dispose();
      final image = await recorder.endRecording().toImage(300, 60);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    }

    final regular = await draw(FontWeight.w400);
    final bold = await draw(FontWeight.w700);
    expect(bold, isNot(regular));
    expect(await draw(FontWeight.w500), regular);
    expect(await draw(FontWeight.w600), bold);
  });

  for (final width in [320.0, 360.0, 393.0]) {
    testWidgets('every selected tab stays on one line at ${width.round()} px', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const labels = [
        'Directory',
        'Group Dining',
        'AI Assistant',
        'Favourites',
        'Profile',
      ];
      for (final (index, name) in labels.indexed) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              bottomNavigationBar: AppBottomNavigation(
                selectedIndex: index,
                onSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(name), matching: find.byType(RichText)),
        );
        expect(label.size.height, label.getMaxIntrinsicHeight(double.infinity));
      }
    });
  }
}
