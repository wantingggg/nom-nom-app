import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/malaysian_area.dart';
import 'package:nom_nom_mobile/screens/home/location_picker_screen.dart';
import 'package:nom_nom_mobile/services/location_search_service.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/google_photo_attribution.dart';

LocationSearchResult _place(String name, {String? town, double at = 3.07}) =>
    LocationSearchResult(
      area: MalaysianArea(name: name, latitude: at, longitude: 101.59),
      town: town,
    );

final _queries = <String>[];
LocationPickerSelection? _picked;

const _searching = Key('location-searching');
const _wait = Duration(milliseconds: 800);
const _message = Key('location-search-message');
const _results = Key('location-search-results');

Future<void> _open(
  WidgetTester tester, {
  Future<List<LocationSearchResult>> Function(String query)? search,
  bool searchable = true,
  Size size = const Size(390, 844),
  double textScale = 1,
  double keyboard = 0,
}) async {
  _picked = null;
  _queries.clear();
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
                selectedArea: 'Ipoh',
                useCurrentLocation: false,
                currentSearchArea: 'Ipoh',
                searchLocations: !searchable
                    ? null
                    : (query) {
                        _queries.add(query);
                        return search?.call(query) ?? Future.value(const []);
                      },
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

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
}

/// Types [text], then pauses long enough for the automatic search.
Future<void> _search(WidgetTester tester, String text) async {
  await _type(tester, text);
  await tester.pump(_wait);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('searches once, after typing stops', (tester) async {
    final reply = Completer<List<LocationSearchResult>>();
    await _open(tester, search: (_) => reply.future);
    for (final text in ['S', 'SS', 'SS1', 'SS15']) {
      await _type(tester, text);
      await tester.pump(const Duration(milliseconds: 700));
    }
    expect(_queries, isEmpty);
    expect(find.text('Searching Malaysia…'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_queries, ['SS15']);
    expect(
      tester.testTextInput.isVisible,
      isTrue,
      reason: 'the keyboard stays open while the user may still be typing',
    );

    // Spaces around the same text, and waiting longer, do not search again.
    await _type(tester, ' SS15 ');
    await tester.pump(const Duration(seconds: 5));
    expect(_queries, ['SS15']);

    reply.complete([_place('SS 15', town: 'Subang Jaya, Selangor')]);
    await tester.pumpAndSettle();
    expect(find.text('Subang Jaya, Selangor'), findsOneWidget);
    expect(find.byKey(_searching), findsNothing);
    expect(_picked, isNull, reason: 'the user still has to choose');
    expect(find.byType(LocationPickerScreen), findsOneWidget);
    await tester.tap(find.text('SS 15'));
    await tester.pumpAndSettle();
    expect(_picked?.area?.name, 'SS 15');
    expect(_picked?.isSearchResult, isTrue);
    expect(_queries, ['SS15']);
  });

  for (final (text, searched) in [
    ('s', false),
    ('su', false),
    ('Ipoh', false),
    ('ipoh ', false),
    ('SS2', true),
    ('1U', true),
    ('KL', true),
    ('Bentong', true),
    ('Subang', true),
  ]) {
    testWidgets('"$text" ${searched ? 'is' : 'is not'} searched', (
      tester,
    ) async {
      await _open(tester);
      await _search(tester, text);
      expect(_queries, searched ? [text] : isEmpty);
      expect(find.byKey(_message), searched ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('clearing the text brings back the list and stops the search', (
    tester,
  ) async {
    await _open(tester, search: (_) async => [_place('SS 15')]);
    await tester.tap(find.text('All areas'));
    await tester.pumpAndSettle();
    await _type(tester, 'SS15');
    expect(find.text('Sungai Buloh'), findsNothing);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pump(const Duration(seconds: 2));
    expect(_queries, isEmpty);
    expect(find.text('Sungai Buloh'), findsOneWidget);

    await _search(tester, 'SS15');
    expect(find.byKey(_results), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(find.byKey(_results), findsNothing);
    expect(find.text('Sungai Buloh'), findsOneWidget);
    await tester.tap(find.text('Popular'));
    await tester.pumpAndSettle();
    expect(find.text('Sungai Buloh'), findsNothing);
    expect(find.text('Bandar Sunway'), findsOneWidget);
  });

  testWidgets('results look like the area list, with Google credited inside', (
    tester,
  ) async {
    await _open(
      tester,
      search: (_) async => [
        _place('Bukit Contoh', town: 'Ipoh, Perak'),
        _place('Bukit Lain', town: 'Kuantan, Pahang'),
      ],
    );
    await _search(tester, 'Bukit');
    Material card(Key key) => tester.widget(
      find
          .descendant(of: find.byKey(key), matching: find.byType(Material))
          .first,
    );
    expect(card(_results).shape, card(const Key('area-group')).shape);
    expect(card(_results).color, card(const Key('area-group')).color);
    TextStyle style(String text) => tester.widget<Text>(find.text(text)).style!;
    expect(style('Bukit Contoh'), style('Bukit Bintang'));
    expect(
      tester.getTopLeft(find.text('Bukit Contoh')).dx,
      tester.getTopLeft(find.text('Bukit Bintang')).dx,
    );

    // Google's rules for text attribution, as painted.
    final credit = find.descendant(
      of: find.byKey(_results),
      matching: find.text('Google Maps'),
    );
    expect(credit, findsOneWidget);
    expect(find.byType(GoogleMapsAttribution), findsNothing);
    final painted = tester
        .renderObject<RenderParagraph>(
          find.descendant(of: credit, matching: find.byType(RichText)),
        )
        .text
        .style!;
    expect(painted.fontFamily, AppTheme.poppinsFont);
    expect(painted.fontSize, inInclusiveRange(12, 16));
    expect(painted.fontWeight, FontWeight.w400);
    expect(painted.letterSpacing, 0);
    expect(painted.color, const Color(0xFF5E5E5E));
  });

  testWidgets('places with the same name are told apart by town', (
    tester,
  ) async {
    await _open(
      tester,
      search: (_) async => [
        _place('Taman Contoh', town: 'Kuala Lumpur'),
        _place('Taman Contoh', town: 'Johor Bahru, Johor', at: 1.5),
      ],
    );
    await _search(tester, 'Taman Contoh');
    await tester.tap(find.text('Johor Bahru, Johor'));
    await tester.pumpAndSettle();
    expect(_picked?.area?.latitude, 1.5);
  });

  testWidgets('listed areas show at once, free and above the search', (
    tester,
  ) async {
    await _open(tester);
    await _type(tester, 'Bukit');
    expect(find.text('Bukit Bintang'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(_searching)).dy,
      greaterThan(tester.getBottomLeft(find.byKey(const Key('area-group'))).dy),
    );
    await tester.tap(find.text('Bukit Bintang'));
    await tester.pumpAndSettle();
    expect(_picked?.area, findMalaysianArea('Bukit Bintang'));
    expect(_picked?.isSearchResult, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(_queries, isEmpty, reason: 'choosing an area cancels the search');
  });

  testWidgets('a late reply to an earlier search is ignored', (tester) async {
    final replies = <String, Completer<List<LocationSearchResult>>>{};
    await _open(
      tester,
      search: (query) => (replies[query] = Completer()).future,
    );
    await _type(tester, 'SS15');
    await tester.pump(_wait);
    await _type(tester, 'Bentong');
    await tester.pump(_wait);
    expect(_queries, ['SS15', 'Bentong']);
    replies['SS15']!.complete([_place('Ss 15')]);
    await tester.pump();
    expect(find.text('Ss 15'), findsNothing);
    expect(find.text('Searching Malaysia…'), findsOneWidget);
    replies['Bentong']!.complete([_place('Bentong', town: 'Pahang')]);
    await tester.pumpAndSettle();
    expect(find.text('Pahang'), findsOneWidget);

    // Changing the text also removes results that no longer belong to it.
    await _type(tester, 'SS2');
    expect(find.byKey(_results), findsNothing);
    expect(find.text('Google Maps'), findsNothing);
  });

  testWidgets('a reply after closing the page does nothing', (tester) async {
    final reply = Completer<List<LocationSearchResult>>();
    await _open(tester, search: (_) => reply.future);
    await _type(tester, 'SS15');
    await tester.pump(_wait);
    expect(_queries, ['SS15']);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();
    reply.completeError(StateError('late'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_picked, isNull);
  });

  testWidgets('no result and errors explain what to do, then allow a retry', (
    tester,
  ) async {
    Object? failure = const LocationSearchException(
      'The search took too long.',
    );
    await _open(
      tester,
      search: (_) async => failure == null ? const [] : throw failure,
    );
    Future<void> retry() async {
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
    }

    await _search(tester, 'SS15');
    expect(find.text('The search took too long.'), findsOneWidget);
    final label = tester.renderObject<RenderParagraph>(find.text('Try again'));
    expect(label.text.style?.color, AppTheme.brown);
    failure = StateError('secret detail');
    await retry();
    expect(find.textContaining('Check your connection'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    failure = null;
    await retry();
    expect(
      find.textContaining('We couldn’t find “SS15” in Malaysia'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Google Maps'), findsNothing);
    expect(_queries, ['SS15', 'SS15', 'SS15']);
    await _type(tester, 'SS2');
    expect(find.byKey(_message), findsNothing);
    await tester.pumpAndSettle(_wait);

    // Never claims that Malaysia has no such place above a matching area.
    await _search(tester, 'Subang');
    expect(find.text('Subang Jaya'), findsOneWidget);
    expect(find.text('No other places found for “Subang”.'), findsOneWidget);
  });

  testWidgets('screens that save the area have no search option', (
    tester,
  ) async {
    await _open(tester, searchable: false);
    await _type(tester, 'SS15');
    expect(find.byKey(_searching), findsNothing);
    expect(find.text('No areas found'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(_queries, isEmpty);
  });

  for (final c in [
    (size: const Size(320, 568), scale: 1.6, keyboard: 0.0),
    (size: const Size(375, 667), scale: 1.0, keyboard: 260.0),
  ]) {
    testWidgets('results fit ${c.size} at ${c.scale}', (tester) async {
      await _open(
        tester,
        size: c.size,
        textScale: c.scale,
        keyboard: c.keyboard,
        search: (_) async => [
          for (var i = 0; i < 5; i++)
            _place(
              'Taman Contoh Yang Sangat Panjang Namanya $i',
              town: 'Bandar Contoh Panjang, Negeri Sembilan',
            ),
        ],
      );
      await _search(tester, 'Bukit');
      await tester.scrollUntilVisible(
        find.text('Google Maps'),
        80,
        scrollable: find
            .ancestor(
              of: find.byKey(const Key('area-group')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.takeException(), isNull);
    });
  }

  test('replies without a usable name or position are dropped', () {
    final results = LocationSearchService.parseResults({
      'locations': [
        {'name': ' Ss 15 ', 'town': '', 'latitude': 3, 'longitude': 101.5},
        {'name': '', 'latitude': 3, 'longitude': 101},
        {'name': 'A', 'latitude': 91, 'longitude': 101},
        {'name': 'B', 'latitude': 3},
        'nonsense',
      ],
    });
    expect(results.single.area.name, 'SS 15');
    expect(results.single.town, isNull);
    expect(LocationSearchService.parseResults({}), isEmpty);
  });

  test('only area codes before a number are put in capitals', () {
    String shown(String name) => LocationSearchResult.fromMap({
      'name': name,
      'latitude': 3,
      'longitude': 101,
    })!.area.name;
    for (final (name, expected) in [
      ('Ss 15', 'SS 15'),
      ('Ss2', 'SS2'),
      ('Pjs 7', 'PJS 7'),
      ('Jalan Ss 15/4', 'Jalan SS 15/4'),
      ('Lot 10', 'Lot 10'),
      ('Taman Sri 2', 'Taman Sri 2'),
      ('Bentong', 'Bentong'),
      ('1 Utama', '1 Utama'),
    ]) {
      expect(shown(name), expected);
    }
  });
}
