class ProfileRecommendationPreferences {
  const ProfileRecommendationPreferences({
    this.cuisineIds,
    this.budgetPerPerson,
    this.preferredDistanceKm,
    this.halalRequired,
  });

  final List<String>? cuisineIds;
  final double? budgetPerPerson;
  final double? preferredDistanceKm;
  final bool? halalRequired;

  factory ProfileRecommendationPreferences.fromFirestore(
    Map<String, dynamic> data,
  ) {
    final rawCuisines = data['cuisinePreferences'];
    return ProfileRecommendationPreferences(
      cuisineIds: rawCuisines is List
          ? rawCuisines.whereType<String>().toList(growable: false)
          : null,
      budgetPerPerson: (data['budgetPerPerson'] as num?)?.toDouble(),
      preferredDistanceKm: (data['preferredDistanceKm'] as num?)?.toDouble(),
      halalRequired: data['halalRequired'] as bool?,
    );
  }
}
