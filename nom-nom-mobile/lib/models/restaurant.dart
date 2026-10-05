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
    this.photoName,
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
  final String? photoName;
  final String? primaryType;
  final List<String> types;

  factory Restaurant.fromMap(Map<String, dynamic> map) {
    return Restaurant(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Unnamed restaurant',
      address: map['address'] as String? ?? '',
      latitude: (map['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (map['longitude'] as num?)?.toDouble() ?? 0,
      rating: (map['rating'] as num?)?.toDouble(),
      userRatingCount: (map['userRatingCount'] as num?)?.toInt() ?? 0,
      priceLevel: map['priceLevel'] as String?,
      photoName: map['photoName'] as String?,
      primaryType: map['primaryType'] as String?,
      types: (map['types'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }

  String get priceLabel {
    switch (priceLevel) {
      case 'PRICE_LEVEL_FREE':
        return 'Free';
      case 'PRICE_LEVEL_INEXPENSIVE':
        return r'$';
      case 'PRICE_LEVEL_MODERATE':
        return r'$$';
      case 'PRICE_LEVEL_EXPENSIVE':
        return r'$$$';
      case 'PRICE_LEVEL_VERY_EXPENSIVE':
        return r'$$$$';
      default:
        return 'Price unavailable';
    }
  }
}
