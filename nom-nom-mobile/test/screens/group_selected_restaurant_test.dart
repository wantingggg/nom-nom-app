import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/group_dining/selected_restaurant_card.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/theme/app_theme.dart';
import 'package:nom_nom_mobile/widgets/restaurant_photo_fallback.dart';

class RouteCapture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

void main() {
  testWidgets('details navigation preserves exact place ID with no distance', (
    tester,
  ) async {
    final observer = RouteCapture();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: const Scaffold(
          body: SelectedRestaurantCard(
            selection: {'state': 'voting', 'placeId': 'exact-id'},
            card: {
              'placeId': 'exact-id',
              'details': {
                'placeId': 'exact-id',
                'name': 'Cafe',
                'address': 'Road',
                'latitude': 3.0,
                'longitude': 101.0,
                'types': <String>[],
                'photos': <dynamic>[],
              },
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Cafe'));
    final route = observer.last as MaterialPageRoute<dynamic>;
    final screen =
        route.builder(tester.element(find.text('Cafe')))
            as RestaurantDetailsScreen;
    expect(screen.restaurant.id, 'exact-id');
    expect(screen.distanceKm, isNull);
  });
  test('only exact generation, version and unique place ID match', () {
    final selection = {
      'selectionId': 's',
      'placeId': 'p1',
      'generationId': 'g1',
      'groupVersion': 3,
    };
    final read = {
      'generationId': 'g1',
      'groupVersion': 3,
      'mainResults': [
        {'placeId': 'p1'},
      ],
      'alternatives': [],
    };
    expect(selectedRecommendationCard(selection, read, 3)?['placeId'], 'p1');
    expect(
      selectedRecommendationCard(selection, {...read, 'generationId': 'g2'}, 3),
      isNull,
    );
    expect(selectedRecommendationCard(selection, read, 4), isNull);
    expect(
      selectedRecommendationCard(selection, {
        ...read,
        'alternatives': [
          {'placeId': 'p1'},
        ],
      }, 3),
      isNull,
    );
  });
  testWidgets(
    'unavailable confirmed selection does not substitute a restaurant',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SelectedRestaurantCard(
              selection: {'state': 'confirmed', 'placeId': 'p1'},
              card: {'placeId': 'p1', 'details': null},
            ),
          ),
        ),
      );
      expect(find.text('Confirmed Restaurant'), findsOneWidget);
      expect(find.text('Restaurant details unavailable.'), findsOneWidget);
      expect(find.text('View Details'), findsNothing);
    },
  );
  testWidgets('confirmed card shows verified percentage and current name', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SelectedRestaurantCard(
            selection: {'state': 'confirmed', 'placeId': 'p1'},
            card: {
              'placeId': 'p1',
              'matchPercent': 76,
              'details': {
                'placeId': 'p1',
                'name': 'Test Cafe',
                'address': 'Road',
                'latitude': 3.0,
                'longitude': 101.0,
                'types': <String>[],
                'photos': <dynamic>[],
              },
            },
          ),
        ),
      ),
    );
    expect(find.text('Confirmed Restaurant'), findsOneWidget);
    expect(find.text('Test Cafe'), findsOneWidget);
    expect(find.text('76% Match'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  group('photo placeholder', () {
    Future<void> pumpCard(WidgetTester tester, List<dynamic> photos) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SelectedRestaurantCard(
                selection: const {'state': 'voting', 'placeId': 'p'},
                card: {
                  'placeId': 'p',
                  'details': {
                    'placeId': 'p',
                    'name': 'Cafe',
                    'address': 'Road',
                    'latitude': 3.0,
                    'longitude': 101.0,
                    'types': <String>[],
                    'photos': photos,
                  },
                },
              ),
            ),
          ),
        );

    void expectFallback(WidgetTester tester) {
      expect(find.byType(RestaurantPhotoFallback), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == const Color(0xFFF1F5F9),
        ),
        findsNothing,
      );
      final box = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byType(RestaurantPhotoFallback),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(box.color, const Color(0xFFFFF3D6));
      final icon = tester.widget<Icon>(find.byIcon(Icons.restaurant_rounded));
      expect(icon.color, AppTheme.brown);
    }

    testWidgets('no photo shows the Nom Nom placeholder', (tester) async {
      await pumpCard(tester, const []);
      expectFallback(tester);
    });

    testWidgets('an unsafe or unattributed photo link shows the placeholder', (
      tester,
    ) async {
      await pumpCard(tester, const [
        {
          'name': 'places/p/photos/x',
          'googleMapsUri': 'javascript:alert(1)',
          'attributions': [
            {'displayName': 'A'},
          ],
        },
      ]);
      expectFallback(tester);
      await pumpCard(tester, const [
        {
          'name': 'places/p/photos/x',
          'googleMapsUri': 'https://maps.google.com/?cid=1',
          'attributions': <dynamic>[],
        },
      ]);
      expectFallback(tester);
    });
  });
}
