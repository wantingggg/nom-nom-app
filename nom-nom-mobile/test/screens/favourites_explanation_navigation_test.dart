import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';
import 'package:nom_nom_mobile/screens/favourites/favourites_screen.dart';
import 'package:nom_nom_mobile/screens/home/restaurant_details_screen.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';

class Capture extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });
  testWidgets(
    'ordinary details without recommendation context have no personalised reason',
    (tester) async {
      const restaurant = Restaurant(
        id: 'ordinary-id',
        name: 'Ordinary Cafe',
        address: 'Street',
        latitude: 3,
        longitude: 101,
        userRatingCount: 1,
        types: ['restaurant'],
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: RestaurantDetailsScreen(
            restaurant: restaurant,
            distanceKm: null,
            preferredCuisineId: 'japanese',
            maxBudget: 30,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Nom Nom Recommendation Reason'), findsNothing);
    },
  );

  testWidgets('favourites details carry no recommendation evidence', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const restaurant = Restaurant(
      id: 'saved-id',
      name: 'Saved Cafe',
      address: 'Street',
      latitude: 3,
      longitude: 101,
      userRatingCount: 1,
      types: ['restaurant'],
    );
    final observer = Capture();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: FavouritesScreen(
          embedded: true,
          loadProfile: () async => {
            'cuisinePreferences': ['japanese'],
            'budgetPerPerson': 30,
          },
          loadFavourites: () async => const [
            FavouriteLookup(id: 'saved-id', restaurant: restaurant),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Saved Cafe'));
    final route = observer.last as ModalBottomSheetRoute<dynamic>;
    final root =
        route.builder(tester.element(find.text('Saved Cafe')))
            as FractionallySizedBox;
    final clip = root.child as ClipRRect;
    final media = clip.child as MediaQuery;
    final details = media.child as RestaurantDetailsScreen;
    expect(details.restaurant.id, 'saved-id');
    expect(details.recommendationContext, isNull);
  });
}
