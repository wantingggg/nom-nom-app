enum RecommendationMode {
  directory('directory'),
  ai('ai');

  const RecommendationMode(this.wireValue);
  final String wireValue;
}

enum RecommendationOriginSource {
  gps('gps'),
  selectedArea('selected_area'),
  mapPosition('map_position');

  const RecommendationOriginSource(this.wireValue);
  final String wireValue;
}

class RecommendationOrigin {
  const RecommendationOrigin({
    required this.source,
    required this.latitude,
    required this.longitude,
    this.label,
  });

  final RecommendationOriginSource source;
  final double latitude;
  final double longitude;
  final String? label;

  Map<String, dynamic> toJson() => {
    'source': source.wireValue,
    'latitude': latitude,
    'longitude': longitude,
    if (label != null) 'label': label,
  };
}

enum RecommendationBudgetMode {
  flexible('flexible'),
  strict('strict');

  const RecommendationBudgetMode(this.wireValue);
  final String wireValue;
}

sealed class RecommendationBudgetFilter {
  const RecommendationBudgetFilter();

  const factory RecommendationBudgetFilter.any() = AnyRecommendationBudget;

  const factory RecommendationBudgetFilter.upTo({
    required double amountMyr,
    RecommendationBudgetMode mode,
  }) = UpToRecommendationBudget;

  Map<String, dynamic> toJson();
}

class AnyRecommendationBudget extends RecommendationBudgetFilter {
  const AnyRecommendationBudget();

  @override
  Map<String, dynamic> toJson() => {'kind': 'any'};
}

class UpToRecommendationBudget extends RecommendationBudgetFilter {
  const UpToRecommendationBudget({
    required this.amountMyr,
    this.mode = RecommendationBudgetMode.flexible,
  });

  final double amountMyr;
  final RecommendationBudgetMode mode;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'up_to',
    'amountMyr': amountMyr,
    'mode': mode.wireValue,
  };
}

sealed class RecommendationDistanceFilter {
  const RecommendationDistanceFilter();

  const factory RecommendationDistanceFilter.any() = AnyRecommendationDistance;

  const factory RecommendationDistanceFilter.within(double maxKm) =
      WithinRecommendationDistance;

  Map<String, dynamic> toJson();
}

class AnyRecommendationDistance extends RecommendationDistanceFilter {
  const AnyRecommendationDistance();

  @override
  Map<String, dynamic> toJson() => {'kind': 'any'};
}

class WithinRecommendationDistance extends RecommendationDistanceFilter {
  const WithinRecommendationDistance(this.maxKm);

  final double maxKm;

  @override
  Map<String, dynamic> toJson() => {'kind': 'within', 'maxKm': maxKm};
}

class RecommendationDirectoryFilters {
  const RecommendationDirectoryFilters({
    this.cuisineIds,
    this.budget,
    this.distance,
    this.minimumRating,
    this.halalRequired,
    this.openNowRequired,
  });

  final List<String>? cuisineIds;
  final RecommendationBudgetFilter? budget;
  final RecommendationDistanceFilter? distance;
  final double? minimumRating;
  final bool? halalRequired;
  final bool? openNowRequired;

  Map<String, dynamic> toJson() => {
    if (cuisineIds != null) 'cuisineIds': cuisineIds,
    if (budget != null) 'budget': budget!.toJson(),
    if (distance != null) 'distance': distance!.toJson(),
    if (minimumRating != null) 'minimumRating': minimumRating,
    if (halalRequired != null) 'halalRequired': halalRequired,
    if (openNowRequired != null) 'openNowRequired': openNowRequired,
  };
}

class RecommendationChatbotSoftPreferences {
  const RecommendationChatbotSoftPreferences({
    this.cuisineIds,
    this.budgetMyr,
    this.preferredDistanceKm,
  });

  final List<String>? cuisineIds;
  final double? budgetMyr;
  final double? preferredDistanceKm;

  Map<String, dynamic> toJson() => {
    if (cuisineIds != null) 'cuisineIds': cuisineIds,
    if (budgetMyr != null) 'budgetMyr': budgetMyr,
    if (preferredDistanceKm != null) 'preferredDistanceKm': preferredDistanceKm,
  };
}

class RecommendationCuisineRequirement {
  const RecommendationCuisineRequirement({
    required this.cuisineIds,
    this.matchAll = false,
  });

  final List<String> cuisineIds;
  final bool matchAll;

  Map<String, dynamic> toJson() => {
    'cuisineIds': cuisineIds,
    'matchMode': matchAll ? 'all' : 'any',
  };
}

class RecommendationBudgetRequirement {
  const RecommendationBudgetRequirement({
    required this.amountMyr,
    required this.mode,
  });

  final double amountMyr;
  final RecommendationBudgetMode mode;

  Map<String, dynamic> toJson() => {
    'amountMyr': amountMyr,
    'mode': mode.wireValue,
  };
}

class RecommendationChatbotHardRequirements {
  const RecommendationChatbotHardRequirements({
    this.cuisine,
    this.budget,
    this.maxDistanceKm,
    this.minimumRating,
    this.halalRequired,
    this.openNowRequired,
  });

  final RecommendationCuisineRequirement? cuisine;
  final RecommendationBudgetRequirement? budget;
  final double? maxDistanceKm;
  final double? minimumRating;
  final bool? halalRequired;
  final bool? openNowRequired;

  Map<String, dynamic> toJson() => {
    if (cuisine != null) 'cuisine': cuisine!.toJson(),
    if (budget != null) 'budget': budget!.toJson(),
    if (maxDistanceKm != null) 'maxDistanceKm': maxDistanceKm,
    if (minimumRating != null) 'minimumRating': minimumRating,
    if (halalRequired != null) 'halalRequired': halalRequired,
    if (openNowRequired != null) 'openNowRequired': openNowRequired,
  };
}

enum RecommendationCriterion {
  cuisine('cuisine_match'),
  distance('distance'),
  price('price'),
  rating('rating'),
  popularity('popularity');

  const RecommendationCriterion(this.wireValue);
  final String wireValue;
}

class RecommendationPriorityStatement {
  const RecommendationPriorityStatement._({
    required this.kind,
    this.criteria,
    this.criterion,
    this.otherCriterion,
    this.ratio,
  });

  const RecommendationPriorityStatement.mostImportant(
    List<RecommendationCriterion> criteria,
  ) : this._(kind: 'most_important', criteria: criteria);

  const RecommendationPriorityStatement.equallyImportant(
    List<RecommendationCriterion> criteria,
  ) : this._(kind: 'equally_important', criteria: criteria);

  const RecommendationPriorityStatement.moreImportantThan({
    required RecommendationCriterion criterion,
    required RecommendationCriterion otherCriterion,
    double? ratio,
  }) : this._(
         kind: 'more_important_than',
         criterion: criterion,
         otherCriterion: otherCriterion,
         ratio: ratio,
       );

  const RecommendationPriorityStatement.muchMoreImportantThan({
    required RecommendationCriterion criterion,
    required RecommendationCriterion otherCriterion,
  }) : this._(
         kind: 'much_more_important_than',
         criterion: criterion,
         otherCriterion: otherCriterion,
       );

  const RecommendationPriorityStatement.timesAsImportant({
    required RecommendationCriterion criterion,
    required RecommendationCriterion otherCriterion,
    required double ratio,
  }) : this._(
         kind: 'times_as_important',
         criterion: criterion,
         otherCriterion: otherCriterion,
         ratio: ratio,
       );

  final String kind;
  final List<RecommendationCriterion>? criteria;
  final RecommendationCriterion? criterion;
  final RecommendationCriterion? otherCriterion;
  final double? ratio;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    if (criteria != null)
      'criteria': criteria!.map((value) => value.wireValue).toList(),
    if (criterion != null) 'criterion': criterion!.wireValue,
    if (otherCriterion != null) 'otherCriterion': otherCriterion!.wireValue,
    if (ratio != null) 'ratio': ratio,
  };
}

class RecommendationChatbotPreferences {
  const RecommendationChatbotPreferences({
    this.soft,
    this.hard,
    this.ahpPriorities,
  });

  final RecommendationChatbotSoftPreferences? soft;
  final RecommendationChatbotHardRequirements? hard;
  final List<RecommendationPriorityStatement>? ahpPriorities;

  Map<String, dynamic> toJson() => {
    if (soft != null) 'soft': soft!.toJson(),
    if (hard != null) 'hard': hard!.toJson(),
    if (ahpPriorities != null)
      'ahpPriorities': ahpPriorities!.map((value) => value.toJson()).toList(),
  };
}

class RecommendationRequest {
  const RecommendationRequest({
    required this.mode,
    required this.origin,
    this.directory,
    this.chatbot,
    this.searchQuery,
  });

  final RecommendationMode mode;
  final RecommendationOrigin origin;
  final RecommendationDirectoryFilters? directory;
  final RecommendationChatbotPreferences? chatbot;
  final String? searchQuery;

  Map<String, dynamic> toJson() => {
    'mode': mode.wireValue,
    'origin': origin.toJson(),
    if (directory != null) 'directory': directory!.toJson(),
    if (chatbot != null) 'chatbot': chatbot!.toJson(),
    if (searchQuery != null) 'searchQuery': searchQuery,
  };
}
