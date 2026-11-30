import '../../models/recommendation_request.dart';

/// Only user-applied filters belong here. Saved profile preferences are read
/// by the recommendation backend independently of this request.
class HomeExplicitFilters {
  const HomeExplicitFilters({
    this.cuisineIds = const [],
    this.budgetMyr,
    this.maximumDistanceKm,
    this.minimumRating,
    this.halalRequired = false,
  });

  factory HomeExplicitFilters.fromDisplayed({
    required String cuisineOption,
    required List<String> savedCuisines,
    required List<String> activeCuisines,
    required double? budgetMyr,
    required double? maximumDistanceKm,
    required double? minimumRating,
    required bool halalRequired,
  }) => HomeExplicitFilters(
    cuisineIds: switch (cuisineOption) {
      'all' => const [],
      'saved_cuisines' => List.unmodifiable(savedCuisines),
      'active_cuisines' => List.unmodifiable(activeCuisines),
      _ => [cuisineOption],
    },
    budgetMyr: budgetMyr,
    maximumDistanceKm: maximumDistanceKm,
    minimumRating: minimumRating,
    halalRequired: halalRequired,
  );

  final List<String> cuisineIds;
  final double? budgetMyr;
  final double? maximumDistanceKm;
  final double? minimumRating;
  final bool halalRequired;

  RecommendationRequest request({
    required RecommendationOrigin origin,
    required String searchQuery,
  }) => RecommendationRequest(
    mode: RecommendationMode.directory,
    origin: origin,
    directory: RecommendationDirectoryFilters(
      cuisineIds: cuisineIds.isEmpty ? null : cuisineIds,
      budget: budgetMyr == null
          ? const RecommendationBudgetFilter.any()
          : RecommendationBudgetFilter.upTo(
              amountMyr: budgetMyr!,
              mode: RecommendationBudgetMode.strict,
            ),
      distance: maximumDistanceKm == null
          ? const RecommendationDistanceFilter.any()
          : RecommendationDistanceFilter.within(maximumDistanceKm!),
      minimumRating: minimumRating,
      halalRequired: halalRequired,
    ),
    searchQuery: searchQuery.trim().isEmpty ? null : searchQuery.trim(),
  );

  bool effectiveLegacyHalal(bool profileHalalRequired) =>
      profileHalalRequired || halalRequired;
}

/// Display-only profile values; these never become request constraints.
class HomeSavedPreferenceValues {
  HomeSavedPreferenceValues.fromProfile(
    Map<String, dynamic> profile, {
    required Set<String> supportedCuisines,
  }) : cuisines = profile['cuisinePreferences'] is List
           ? (profile['cuisinePreferences'] as List)
                 .whereType<String>()
                 .where(supportedCuisines.contains)
                 .toSet()
                 .toList()
           : const [],
       budget = _option(profile['budgetPerPerson'], 'budget'),
       distance = _option(profile['preferredDistanceKm'], 'distance'),
       halalRequired = profile['halalRequired'] == true;

  final List<String> cuisines;
  final String budget;
  final String distance;
  final bool halalRequired;

  String get cuisineOption => cuisines.isEmpty
      ? 'all'
      : cuisines.length == 1
      ? cuisines.first
      : 'saved_cuisines';

  static String _option(Object? value, String prefix) =>
      value is num && value.isFinite && value > 0
      ? '$prefix:${value.toDouble()}'
      : 'any';
}
