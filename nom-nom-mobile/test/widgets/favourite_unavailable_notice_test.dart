import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/screens/favourites/favourites_screen.dart';
import 'package:nom_nom_mobile/services/user_profile_service.dart';

void main() {
  testWidgets('unavailable favourites stay saved and can be retried', (
    tester,
  ) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FavouriteUnavailableNotice(
            count: 2,
            onRetry: () => retried = true,
          ),
        ),
      ),
    );
    expect(
      find.text(
        '2 saved restaurants are unavailable. Your favourites are still saved.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
  });
  testWidgets(
    'Favourites renders unavailable saved items instead of empty state',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FavouritesScreen(
            loadProfile: () async => {},
            loadFavourites: () async => [const FavouriteLookup(id: 'saved-id')],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          '1 saved restaurant is unavailable. Your favourites are still saved.',
        ),
        findsOneWidget,
      );
      expect(find.text('No favourites yet'), findsNothing);
      expect(find.text('Unavailable restaurant'), findsOneWidget);
      expect(find.text('Remove'), findsNothing);
    },
  );
}
