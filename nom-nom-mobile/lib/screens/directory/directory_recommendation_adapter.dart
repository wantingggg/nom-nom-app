import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';
import '../../models/restaurant.dart';

class DirectoryRecommendationAdapter {
  const DirectoryRecommendationAdapter._();

  /// Clears the quick-filter constraint when All Bites is selected. A
  /// separately saved Halal requirement is enforced by the profile flow.
  static bool quickFilterHalal({
    required bool allBitesSelected,
    required bool existingExplicitHalal,
    required bool halalChipSelected,
  }) => !allBitesSelected && (existingExplicitHalal || halalChipSelected);

  static RecommendationRequest request({
    required RecommendationOrigin origin,
    required String selectedCuisineId,
    required String halalFilterId,
    required double? budgetMyr,
    required double? maximumDistanceKm,
    required double? minimumRating,
    required bool halalRequired,
    required String searchQuery,
    List<String>? selectedCuisineIds,
    RecommendationBudgetMode budgetMode = RecommendationBudgetMode.flexible,
  }) {
    final normalizedSearchQuery = searchQuery.trim();
    final cuisineIds = selectedCuisineIds != null
        ? (selectedCuisineIds.isEmpty ? null : selectedCuisineIds)
        : (selectedCuisineId == 'all' || selectedCuisineId == halalFilterId
              ? null
              : [selectedCuisineId]);
    return RecommendationRequest(
      mode: RecommendationMode.directory,
      origin: origin,
      directory: RecommendationDirectoryFilters(
        cuisineIds: cuisineIds,
        budget: budgetMyr == null
            ? const RecommendationBudgetFilter.any()
            : RecommendationBudgetFilter.upTo(
                amountMyr: budgetMyr,
                mode: budgetMode,
              ),
        distance: maximumDistanceKm == null
            ? const RecommendationDistanceFilter.any()
            : RecommendationDistanceFilter.within(maximumDistanceKm),
        minimumRating: minimumRating,
        halalRequired: halalRequired || selectedCuisineId == halalFilterId,
      ),
      searchQuery: normalizedSearchQuery.isEmpty ? null : normalizedSearchQuery,
    );
  }

  static int? matchPercentage(double? relativeCloseness) {
    if (relativeCloseness == null || !relativeCloseness.isFinite) return null;
    return (relativeCloseness.clamp(0, 1) * 100).round();
  }

  static List<RecommendationResultItem> orderedItems(
    RecommendationResponse response,
  ) => [...response.mainResults, ...response.alternatives];

  static Restaurant restaurant(RecommendationResultItem item) {
    final source = item.restaurant;
    return Restaurant.fromMap({
      'id': source.placeId,
      'name': source.name,
      'address': source.formattedAddress,
      'latitude': source.latitude,
      'longitude': source.longitude,
      'rating': source.rating,
      'userRatingCount': source.userRatingCount,
      'priceLevel': source.priceLevel,
      'priceRange': _priceRange(source.priceRange),
      'photoName': source.photoName,
      'photoGoogleMapsUri': source.photoGoogleMapsUri,
      'photoAttributions': source.photoAttributions
          .map((value) => {'displayName': value.displayName, 'uri': value.uri})
          .toList(growable: false),
      'primaryType': source.primaryType,
      'types': source.types,
    });
  }

  static Map<String, dynamic>? _priceRange(RecommendationPriceRange? range) {
    if (range == null) return null;
    return {
      'startPrice': _money(range.startPrice),
      'endPrice': _money(range.endPrice),
    };
  }

  static Map<String, dynamic>? _money(RecommendationMoneyEvidence? money) {
    if (money == null) return null;
    return {
      'currencyCode': money.currencyCode,
      'units': money.units,
      'nanos': money.nanos,
    };
  }
}

DirectoryLoadResult directoryLoadResultFromResponse(
  RecommendationResponse response,
) {
  final items = DirectoryRecommendationAdapter.orderedItems(response);
  return DirectoryLoadResult(
    restaurants: items
        .map(DirectoryRecommendationAdapter.restaurant)
        .toList(growable: false),
    recommendations: {for (final item in items) item.restaurant.placeId: item},
    response: response,
  );
}

class DirectoryLoadResult {
  const DirectoryLoadResult({
    required this.restaurants,
    required this.recommendations,
    this.response,
  });

  final List<Restaurant> restaurants;
  final Map<String, RecommendationResultItem> recommendations;
  final RecommendationResponse? response;
}

Future<DirectoryLoadResult> loadDirectoryRestaurants({
  required bool recommendationEnabled,
  required Future<List<Restaurant>> Function() loadLegacy,
  required Future<RecommendationResponse> Function() loadRecommendations,
}) async {
  if (!recommendationEnabled) {
    return DirectoryLoadResult(
      restaurants: await loadLegacy(),
      recommendations: const {},
    );
  }

  return directoryLoadResultFromResponse(await loadRecommendations());
}
