import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/restaurant.dart';

void main() {
  test('creates a restaurant from callable response data', () {
    final restaurant = Restaurant.fromMap({
      'id': 'place-1',
      'name': 'Nom Nom Cafe',
      'address': 'Sungai Buloh',
      'latitude': 3.2,
      'longitude': 101.5,
      'rating': 4.6,
      'userRatingCount': 120,
      'priceLevel': 'PRICE_LEVEL_MODERATE',
      'priceRange': {
        'startPrice': {'currencyCode': 'MYR', 'units': '10'},
        'endPrice': {'currencyCode': 'MYR', 'units': '25'},
      },
      'photoName': 'places/place-1/photos/photo-1',
      'photoAttribution': 'Nom Nom Photographer',
      'types': ['restaurant', 'cafe'],
    });

    expect(restaurant.id, 'place-1');
    expect(restaurant.rating, 4.6);
    expect(restaurant.priceLabel, 'RM 10–25');
    expect(restaurant.photoAttribution, 'Nom Nom Photographer');
    expect(
      restaurant.photoAttributions.single.displayName,
      'Nom Nom Photographer',
    );
    expect(restaurant.types, contains('cafe'));
  });

  test('favourite persistence excludes expiring Google photo references', () {
    final restaurant = Restaurant.fromMap({
      'id': 'place-photo',
      'name': 'Photo Place',
      'address': 'Bandar Sunway',
      'latitude': 3.07,
      'longitude': 101.6,
      'userRatingCount': 5,
      'photoName': 'places/place-photo/photos/old-reference',
      'photoAttributions': [
        {
          'displayName': 'Photographer',
          'uri': 'https://example.com/photographer',
        },
      ],
      'types': ['restaurant'],
    });

    final saved = restaurant.toFavouriteMap();
    expect(saved['id'], 'place-photo');
    expect(saved.containsKey('photoName'), isFalse);
    expect(saved.containsKey('photoAttribution'), isFalse);
    expect(saved.containsKey('photoAttributions'), isFalse);
  });

  test('old favourites containing a photo name remain readable', () {
    final restaurant = Restaurant.fromMap({
      'id': 'legacy-favourite',
      'name': 'Legacy Favourite',
      'address': 'Subang Jaya',
      'latitude': 3.08,
      'longitude': 101.59,
      'userRatingCount': 12,
      'photoName': 'places/legacy-favourite/photos/old-reference',
      'photoAttribution': 'Legacy Photographer',
      'types': ['restaurant'],
    });

    expect(
      restaurant.photoName,
      'places/legacy-favourite/photos/old-reference',
    );
    expect(
      restaurant.photoAttributions.single.displayName,
      'Legacy Photographer',
    );
  });

  test('falls back to a readable Malaysian price level', () {
    final restaurant = Restaurant.fromMap({
      'id': 'place-2',
      'name': 'Budget Bites',
      'address': 'Sungai Buloh',
      'latitude': 3.2,
      'longitude': 101.5,
      'userRatingCount': 10,
      'priceLevel': 'PRICE_LEVEL_INEXPENSIVE',
      'types': ['restaurant'],
    });

    expect(restaurant.priceLabel, 'RM · Budget');
  });

  test('creates restaurant details from the Place Details response', () {
    final details = RestaurantDetails.fromMap({
      'id': 'place-3',
      'name': 'Sakura Dining',
      'address': 'Bandar Sunway',
      'latitude': 3.0738,
      'longitude': 101.6067,
      'rating': 4.8,
      'userRatingCount': 1240,
      'types': ['restaurant', 'japanese_restaurant'],
      'phoneNumber': '03-1234 5678',
      'websiteUri': 'https://example.com',
      'googleMapsUri': 'https://maps.google.com/?cid=123',
      'openNow': true,
      'weekdayDescriptions': ['Monday: 11:00 AM–10:00 PM'],
      'photos': [
        {
          'name': 'places/place-3/photos/photo-1',
          'attributionName': 'Sakura Dining',
          'attributionUri': 'https://example.com/photo-credit',
        },
      ],
      'reviews': [
        {
          'id': 'places/place-3/reviews/review-1',
          'authorName': 'Aisha',
          'relativeTime': '2 weeks ago',
          'text': 'Fresh sushi and friendly service.',
          'rating': 5,
          'googleMapsUri': 'https://maps.google.com/review/1',
        },
      ],
    });

    expect(details.restaurant.name, 'Sakura Dining');
    expect(details.phoneNumber, '03-1234 5678');
    expect(details.openNow, isTrue);
    expect(details.weekdayDescriptions, hasLength(1));
    expect(details.photos.single.attributionName, 'Sakura Dining');
    expect(details.reviews.single.authorName, 'Aisha');
    expect(details.reviews.single.rating, 5);
    expect(
      details.photos.single.attributionUri,
      'https://example.com/photo-credit',
    );
  });
}
