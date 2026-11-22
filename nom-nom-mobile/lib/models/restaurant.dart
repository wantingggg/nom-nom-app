class Restaurant {
  const Restaurant({
    required this.id,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.userRatingCount,
    required this.types,
    this.rating,
    this.priceLevel,
    this.priceRange,
    this.photoName,
    this.photoGoogleMapsUri,
    this.photoAttribution,
    this.photoAttributions = const [],
    this.primaryType,
  });

  final String id;
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final double? rating;
  final int userRatingCount;
  final String? priceLevel;
  final RestaurantPriceRange? priceRange;
  final String? photoName;
  final String? photoGoogleMapsUri;
  final String? photoAttribution;
  final List<RestaurantPhotoAttribution> photoAttributions;
  final String? primaryType;
  final List<String> types;

  factory Restaurant.fromMap(Map<String, dynamic> map) {
    final rawAttributions = map['photoAttributions'];
    final legacyAttribution = map['photoAttribution'] as String?;
    final attributions = rawAttributions is List
        ? rawAttributions
              .whereType<Map>()
              .map(
                (value) => RestaurantPhotoAttribution.fromMap(
                  Map<String, dynamic>.from(value),
                ),
              )
              .where((value) => value.displayName.isNotEmpty)
              .toList(growable: false)
        : <RestaurantPhotoAttribution>[];
    return Restaurant(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Unnamed restaurant',
      address: map['address'] as String? ?? '',
      latitude: (map['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (map['longitude'] as num?)?.toDouble() ?? 0,
      rating: (map['rating'] as num?)?.toDouble(),
      userRatingCount: (map['userRatingCount'] as num?)?.toInt() ?? 0,
      priceLevel: map['priceLevel'] as String?,
      priceRange: RestaurantPriceRange.fromMap(map['priceRange']),
      photoName: map['photoName'] as String?,
      photoGoogleMapsUri: map['photoGoogleMapsUri'] as String?,
      photoAttribution: legacyAttribution,
      photoAttributions: attributions.isNotEmpty
          ? attributions
          : legacyAttribution == null || legacyAttribution.isEmpty
          ? const []
          : [RestaurantPhotoAttribution(displayName: legacyAttribution)],
      primaryType: map['primaryType'] as String?,
      types: (map['types'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'rating': rating,
      'userRatingCount': userRatingCount,
      'priceLevel': priceLevel,
      'priceRange': priceRange?.toMap(),
      'photoName': photoName,
      'photoGoogleMapsUri': photoGoogleMapsUri,
      'photoAttribution': photoAttribution,
      'photoAttributions': photoAttributions
          .map((value) => value.toMap())
          .toList(growable: false),
      'primaryType': primaryType,
      'types': types,
    };
  }

  Map<String, dynamic> toFavouriteMap() {
    final map = toMap();
    map.remove('photoName');
    map.remove('photoGoogleMapsUri');
    map.remove('photoAttribution');
    map.remove('photoAttributions');
    return map;
  }

  String get priceLabel {
    final rangeLabel = priceRange?.label;
    if (rangeLabel != null) return rangeLabel;

    switch (priceLevel) {
      case 'PRICE_LEVEL_FREE':
        return 'Free';
      case 'PRICE_LEVEL_INEXPENSIVE':
        return 'RM · Budget';
      case 'PRICE_LEVEL_MODERATE':
        return 'RM RM · Moderate';
      case 'PRICE_LEVEL_EXPENSIVE':
        return 'RM RM RM · Expensive';
      case 'PRICE_LEVEL_VERY_EXPENSIVE':
        return 'RM RM RM RM · Premium';
      default:
        return 'Price not provided';
    }
  }
}

class RestaurantPhotoAttribution {
  const RestaurantPhotoAttribution({required this.displayName, this.uri});

  final String displayName;
  final String? uri;

  factory RestaurantPhotoAttribution.fromMap(Map<String, dynamic> map) {
    return RestaurantPhotoAttribution(
      displayName: map['displayName'] as String? ?? '',
      uri: map['uri'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {'displayName': displayName, 'uri': uri};
}

class RestaurantDetails {
  const RestaurantDetails({
    required this.restaurant,
    required this.photos,
    required this.reviews,
    required this.weekdayDescriptions,
    this.phoneNumber,
    this.websiteUri,
    this.googleMapsUri,
    this.openNow,
  });

  final Restaurant restaurant;
  final List<RestaurantPhotoReference> photos;
  final List<RestaurantReview> reviews;
  final List<String> weekdayDescriptions;
  final String? phoneNumber;
  final String? websiteUri;
  final String? googleMapsUri;
  final bool? openNow;

  factory RestaurantDetails.fromMap(Map<String, dynamic> map) {
    final rawPhotos = map['photos'];
    final rawReviews = map['reviews'];
    return RestaurantDetails(
      restaurant: Restaurant.fromMap(map),
      photos: rawPhotos is List
          ? rawPhotos
                .whereType<Map>()
                .map(
                  (photo) => RestaurantPhotoReference.fromMap(
                    Map<String, dynamic>.from(photo),
                  ),
                )
                .where((photo) => photo.name.isNotEmpty)
                .toList(growable: false)
          : const [],
      reviews: rawReviews is List
          ? rawReviews
                .whereType<Map>()
                .map(
                  (review) => RestaurantReview.fromMap(
                    Map<String, dynamic>.from(review),
                  ),
                )
                .toList(growable: false)
          : const [],
      weekdayDescriptions:
          (map['weekdayDescriptions'] as List?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const [],
      phoneNumber: map['phoneNumber'] as String?,
      websiteUri: map['websiteUri'] as String?,
      googleMapsUri: map['googleMapsUri'] as String?,
      openNow: map['openNow'] as bool?,
    );
  }
}

class RestaurantReview {
  const RestaurantReview({
    required this.id,
    required this.authorName,
    required this.relativeTime,
    required this.text,
    this.rating,
    this.authorUri,
    this.authorPhotoUri,
    this.googleMapsUri,
  });

  final String id;
  final String authorName;
  final String relativeTime;
  final String text;
  final double? rating;
  final String? authorUri;
  final String? authorPhotoUri;
  final String? googleMapsUri;

  factory RestaurantReview.fromMap(Map<String, dynamic> map) {
    return RestaurantReview(
      id: map['id'] as String? ?? '',
      authorName: map['authorName'] as String? ?? 'Google user',
      relativeTime: map['relativeTime'] as String? ?? '',
      text: map['text'] as String? ?? '',
      rating: (map['rating'] as num?)?.toDouble(),
      authorUri: map['authorUri'] as String?,
      authorPhotoUri: map['authorPhotoUri'] as String?,
      googleMapsUri: map['googleMapsUri'] as String?,
    );
  }
}

class RestaurantPhotoReference {
  const RestaurantPhotoReference({
    required this.name,
    this.attributionName,
    this.attributionUri,
    this.googleMapsUri,
    this.attributions = const [],
  });

  final String name;
  final String? attributionName;
  final String? attributionUri;
  final String? googleMapsUri;
  final List<RestaurantPhotoAttribution> attributions;

  factory RestaurantPhotoReference.fromMap(Map<String, dynamic> map) {
    return RestaurantPhotoReference(
      name: map['name'] as String? ?? '',
      attributionName: map['attributionName'] as String?,
      attributionUri: map['attributionUri'] as String?,
      googleMapsUri: map['googleMapsUri'] as String?,
      attributions: (map['attributions'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (value) => RestaurantPhotoAttribution.fromMap(
              Map<String, dynamic>.from(value),
            ),
          )
          .toList(),
    );
  }
}

class RestaurantPriceRange {
  const RestaurantPriceRange({
    required this.currencyCode,
    this.start,
    this.end,
  });

  final String currencyCode;
  final double? start;
  final double? end;

  static RestaurantPriceRange? fromMap(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final startMoney = _moneyFromMap(map['startPrice']);
    final endMoney = _moneyFromMap(map['endPrice']);
    if (startMoney == null && endMoney == null) return null;

    return RestaurantPriceRange(
      currencyCode: startMoney?.currencyCode ?? endMoney?.currencyCode ?? 'MYR',
      start: startMoney?.amount,
      end: endMoney?.amount,
    );
  }

  String? get label {
    if (start == null && end == null) return null;
    final currency = currencyCode == 'MYR' ? 'RM' : currencyCode;

    if (start != null && end != null) {
      return '$currency ${_formatAmount(start!)}–${_formatAmount(end!)}';
    }
    if (start != null) return 'From $currency ${_formatAmount(start!)}';
    return 'Below $currency ${_formatAmount(end!)}';
  }

  Map<String, dynamic> toMap() {
    Map<String, dynamic>? money(double? amount) {
      if (amount == null) return null;
      final units = amount.truncate();
      return {
        'currencyCode': currencyCode,
        'units': units,
        'nanos': ((amount - units) * 1000000000).round(),
      };
    }

    return {'startPrice': money(start), 'endPrice': money(end)};
  }

  static _RestaurantMoney? _moneyFromMap(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final rawUnits = map['units'];
    final units = rawUnits is num
        ? rawUnits.toDouble()
        : double.tryParse(rawUnits?.toString() ?? '');
    if (units == null) return null;

    final nanos = (map['nanos'] as num?)?.toDouble() ?? 0;
    return _RestaurantMoney(
      currencyCode: map['currencyCode'] as String? ?? 'MYR',
      amount: units + nanos / 1000000000,
    );
  }

  static String _formatAmount(double amount) {
    return amount == amount.roundToDouble()
        ? amount.toStringAsFixed(0)
        : amount.toStringAsFixed(2);
  }
}

class _RestaurantMoney {
  const _RestaurantMoney({required this.currencyCode, required this.amount});

  final String currencyCode;
  final double amount;
}
