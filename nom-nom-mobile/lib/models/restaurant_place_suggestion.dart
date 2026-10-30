class RestaurantPlaceSuggestion {
  const RestaurantPlaceSuggestion({
    required this.placeId,
    required this.displayText,
    required this.mainText,
    this.secondaryText,
  });

  final String placeId;
  final String displayText;
  final String mainText;
  final String? secondaryText;

  factory RestaurantPlaceSuggestion.fromMap(Map<String, dynamic> map) {
    return RestaurantPlaceSuggestion(
      placeId: map['placeId'] as String? ?? '',
      displayText: map['displayText'] as String? ?? '',
      mainText: map['mainText'] as String? ?? '',
      secondaryText: map['secondaryText'] as String?,
    );
  }
}
