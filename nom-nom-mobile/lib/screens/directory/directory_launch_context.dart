import '../../models/recommendation_request.dart';
import '../../models/recommendation_response.dart';

class DirectoryLaunchContext {
  const DirectoryLaunchContext({
    required this.origin,
    required this.selectedCuisineId,
    required this.budgetMyr,
    required this.maximumDistanceKm,
    required this.minimumRating,
    required this.halalRequired,
    required this.searchQuery,
    required this.response,
  });

  final RecommendationOrigin origin;
  final String selectedCuisineId;
  final double? budgetMyr;
  final double? maximumDistanceKm;
  final double? minimumRating;
  final bool halalRequired;
  final String searchQuery;
  final RecommendationResponse response;

  factory DirectoryLaunchContext.fromRequest({
    required RecommendationRequest request,
    required RecommendationResponse response,
  }) {
    final directory = request.directory;
    if (directory == null) {
      throw ArgumentError('A Directory request is required.');
    }
    final budget = directory.budget;
    final distance = directory.distance;
    return DirectoryLaunchContext(
      origin: request.origin,
      selectedCuisineId:
          directory.cuisineIds == null || directory.cuisineIds!.isEmpty
          ? 'all'
          : directory.cuisineIds!.first,
      budgetMyr: budget is UpToRecommendationBudget ? budget.amountMyr : null,
      maximumDistanceKm: distance is WithinRecommendationDistance
          ? distance.maxKm
          : null,
      minimumRating: directory.minimumRating,
      halalRequired: directory.halalRequired ?? false,
      searchQuery: request.searchQuery ?? '',
      response: response,
    );
  }
}
