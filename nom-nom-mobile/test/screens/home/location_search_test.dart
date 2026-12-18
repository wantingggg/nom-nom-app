import 'dart:async';

import 'package:flutter/material.dart';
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

const _row = Key('search-malaysia');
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

Future<void> _tapSearch(WidgetTester tester) async {
  await tester.tap(find.byKey(_row));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('typing never searches; only the row does, once', (tester) async {
    final reply = Completer<List<LocationSearchResult>>();
    await _open(tester, search: (_) => reply.future);
    expect(find.byKey(_row), findsNothing);
    for (final text in ['S', 'SS', 'SS1', 'SS15']) {
      await _type(tester, text);
      expect(find.byKey(_row), text.length < 2 ? findsNothing : findsOneWidget);
    }
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Search Malaysia for “SS15”'), findsOneWidget);
    expect(_queries, isEmpty);

    await tester.tap(find.byKey(_row));
    await tester.pump();
    expect(find.text('Searching Malaysia…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byKey(_row));
    await tester.pump();
    expect(_queries, ['SS15']);

    reply.complete([_place('Ss 15', town: 'Subang Jaya, Selangor')]);
    await tester.pumpAndSettle();
    expect(find.text('Subang Jaya, Selangor'), findsOneWidget);
    expect(find.byType(GoogleMapsAttribution), findsOneWidget);
    expect(find.byKey(_row), findsNothing);
    expect(_picked, isNull, reason: 'the user still has to choose');
    await tester.tap(find.text('Ss 15'));
    await tester.pumpAndSettle();
    expect(_picked?.area?.name, 'Ss 15');
    expect(_picked?.isSearchResult, isTrue);
    expect(_queries, ['SS15']);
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
    await _type(tester, 'Taman Contoh');
    await _tapSearch(tester);
    await tester.tap(find.text('Johor Bahru, Johor'));
    await tester.pumpAndSettle();
    expect(_picked?.area?.latitude, 1.5);
  });

  testWidgets('listed areas stay free and above the search', (tester) async {
    await _open(tester);
    await _type(tester, 'Bukit');
    expect(find.text('Bukit Bintang'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(_row)).dy,
      greaterThan(tester.getBottomLeft(find.byKey(const Key('area-group'))).dy),
    );
    await tester.tap(find.text('Bukit Bintang'));
    await tester.pumpAndSettle();
    expect(_picked?.area, findMalaysianArea('Bukit Bintang'));
    expect(_picked?.isSearchResult, isFalse);
    expect(_queries, isEmpty);
  });

  testWidgets('a late reply to an earlier search is ignored', (tester) async {
    final replies = <String, Completer<List<LocationSearchResult>>>{};
    await _open(
      tester,
      search: (query) => (replies[query] = Completer()).future,
    );
    await _type(tester, 'SS15');
    await tester.tap(find.byKey(_row));
    await tester.pump();
    await _type(tester, 'Bentong');
    expect(find.text('Search Malaysia for “Bentong”'), findsOneWidget);
    await tester.tap(find.byKey(_row));
    await tester.pump();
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
    expect(find.byType(GoogleMapsAttribution), findsNothing);
  });

  testWidgets('a reply after closing the page does nothing', (tester) async {
    final reply = Completer<List<LocationSearchResult>>();
    await _open(tester, search: (_) => reply.future);
    await _type(tester, 'SS15');
    await tester.tap(find.byKey(_row));
    await tester.pump();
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
    await _type(tester, 'SS15');
    await _tapSearch(tester);
    expect(find.text('The search took too long.'), findsOneWidget);
    failure = StateError('secret detail');
    await _tapSearch(tester);
    expect(find.textContaining('Check your connection'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    failure = null;
    await _tapSearch(tester);
    expect(
      find.textContaining('We couldn’t find “SS15” in Malaysia'),
      findsOneWidget,
    );
    expect(find.byType(GoogleMapsAttribution), findsNothing);
    expect(_queries, ['SS15', 'SS15', 'SS15']);
    await _type(tester, 'SS2');
    expect(find.byKey(_message), findsNothing);
  });

  testWidgets('screens that save the area have no search option', (
    tester,
  ) async {
    await _open(tester, searchable: false);
    await _type(tester, 'SS15');
    expect(find.byKey(_row), findsNothing);
    expect(find.text('No areas found'), findsOneWidget);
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
      await _type(tester, 'an');
      await tester.scrollUntilVisible(
        find.byKey(_row),
        80,
        scrollable: find
            .ancestor(
              of: find.byKey(const Key('area-group')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await _tapSearch(tester);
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
    expect(results.single.area.name, 'Ss 15');
    expect(results.single.town, isNull);
    expect(LocationSearchService.parseResults({}), isEmpty);
  });
}
