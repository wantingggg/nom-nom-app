import 'recommendation_request.dart';

Map<String, dynamic> _map(Object? value, String field) {
  if (value is! Map) throw FormatException('$field must be an object.');
  return Map<String, dynamic>.from(value);
}

List<Map<String, dynamic>> _mapList(Object? value, String field) {
  if (value is! List) throw FormatException('$field must be a list.');
  return value.map((item) => _map(item, field)).toList(growable: false);
}

double? _double(Object? value) => value is num ? value.toDouble() : null;
int? _int(Object? value) => value is num ? value.toInt() : null;

enum RecommendationResponseStatus {
  ranked('ranked'),
  unranked('unranked'),
  noEligibleCandidates('no_eligible_candidates'),
  priorityConflict('priority_conflict'),
  ahpSolverFailure('ahp_solver_failure'),
  ahpValidationFailure('ahp_validation_failure');

  const RecommendationResponseStatus(this.wireValue);
  final String wireValue;

  static RecommendationResponseStatus parse(Object? value) {
    return values.firstWhere(
      (status) => status.wireValue == value,
      orElse: () =>
          throw FormatException('Unsupported recommendation status: $value'),
    );
  }
}

class RecommendationMoneyEvidence {
  const RecommendationMoneyEvidence({
    this.currencyCode,
    this.units,
    this.nanos,
  });

  final String? currencyCode;
  final Object? units;
  final int? nanos;

  static RecommendationMoneyEvidence? fromJson(Object? value) {
    if (value == null) return null;
    final map = _map(value, 'money');
    final units = map['units'];
    return RecommendationMoneyEvidence(
      currencyCode: map['currencyCode'] as String?,
      units: units is String || units is num ? units : null,
      nanos: _int(map['nanos']),
    );
  }
}

class RecommendationPriceRange {
  const RecommendationPriceRange({this.startPrice, this.endPrice});

  final RecommendationMoneyEvidence? startPrice;
  final RecommendationMoneyEvidence? endPrice;

  static RecommendationPriceRange? fromJson(Object? value) {
    if (value == null) return null;
    final map = _map(value, 'priceRange');
    return RecommendationPriceRange(
      startPrice: RecommendationMoneyEvidence.fromJson(map['startPrice']),
      endPrice: RecommendationMoneyEvidence.fromJson(map['endPrice']),
    );
  }
}

class RecommendationOpeningHours {
  const RecommendationOpeningHours({
    this.openNow,
    this.nextOpenTime,
    this.nextCloseTime,
    this.weekdayDescriptions,
  });

  final bool? openNow;
  final String? nextOpenTime;
  final String? nextCloseTime;
  final List<String>? weekdayDescriptions;

  static RecommendationOpeningHours? fromJson(Object? value) {
    if (value == null) return null;
    final map = _map(value, 'openingHours');
    final descriptions = map['weekdayDescriptions'];
    return RecommendationOpeningHours(
      openNow: map['openNow'] as bool?,
      nextOpenTime: map['nextOpenTime'] as String?,
      nextCloseTime: map['nextCloseTime'] as String?,
      weekdayDescriptions: descriptions is List
          ? descriptions.whereType<String>().toList(growable: false)
          : null,
    );
  }
}

class RecommendationRestaurantDisplay {
  const RecommendationRestaurantDisplay({
    required this.placeId,
    required this.latitude,
    required this.longitude,
    this.name,
    this.formattedAddress,
    this.primaryType,
    this.types,
    this.businessStatus,
    this.rating,
    this.userRatingCount,
    this.priceRange,
    this.priceLevel,
    this.photoName,
    this.photoGoogleMapsUri,
    this.photoAttributions = const [],
    this.openingHours,
  });

  final String placeId;
  final String? name;
  final String? formattedAddress;
  final double latitude;
  final double longitude;
  final String? primaryType;
  final List<String>? types;
  final String? businessStatus;
  final double? rating;
  final int? userRatingCount;
  final RecommendationPriceRange? priceRange;
  final String? priceLevel;
  final String? photoName;
  final String? photoGoogleMapsUri;
  final List<RecommendationPhotoAttribution> photoAttributions;
  final RecommendationOpeningHours? openingHours;

  factory RecommendationRestaurantDisplay.fromJson(Object? value) {
    final map = _map(value, 'restaurant');
    final latitude = _double(map['latitude']);
    final longitude = _double(map['longitude']);
    if (map['placeId'] is! String || latitude == null || longitude == null) {
      throw const FormatException('Restaurant identity is invalid.');
    }
    final types = map['types'];
    final photoAttributions = map['photoAttributions'];
    return RecommendationRestaurantDisplay(
      placeId: map['placeId'] as String,
      name: map['name'] as String?,
      formattedAddress: map['formattedAddress'] as String?,
      latitude: latitude,
      longitude: longitude,
      primaryType: map['primaryType'] as String?,
      types: types is List
          ? types.whereType<String>().toList(growable: false)
          : null,
      businessStatus: map['businessStatus'] as String?,
      rating: _double(map['rating']),
      userRatingCount: _int(map['userRatingCount']),
      priceRange: RecommendationPriceRange.fromJson(map['priceRange']),
      priceLevel: map['priceLevel'] as String?,
      photoName: map['photoName'] as String?,
      photoGoogleMapsUri: map['photoGoogleMapsUri'] as String?,
      photoAttributions: photoAttributions is List
          ? photoAttributions
                .map(RecommendationPhotoAttribution.fromJson)
                .toList(growable: false)
          : const [],
      openingHours: RecommendationOpeningHours.fromJson(map['openingHours']),
    );
  }
}

class RecommendationPhotoAttribution {
  const RecommendationPhotoAttribution({required this.displayName, this.uri});

  final String displayName;
  final String? uri;

  factory RecommendationPhotoAttribution.fromJson(Object? value) {
    final map = _map(value, 'photoAttribution');
    return RecommendationPhotoAttribution(
      displayName: map['displayName'] as String? ?? '',
      uri: map['uri'] as String?,
    );
  }
}

class RecommendationCuisineEvidence {
  const RecommendationCuisineEvidence({
    required this.cuisineId,
    required this.score,
    required this.kind,
    this.matchedValue,
  });

  final String cuisineId;
  final int score;
  final String kind;
  final String? matchedValue;

  factory RecommendationCuisineEvidence.fromJson(Object? value) {
    final map = _map(value, 'cuisineEvidence');
    return RecommendationCuisineEvidence(
      cuisineId: map['cuisineId'] as String? ?? '',
      score: _int(map['score']) ?? 0,
      kind: map['kind'] as String? ?? 'none',
      matchedValue: map['matchedValue'] as String?,
    );
  }
}

class RecommendationPriceAssessment {
  const RecommendationPriceAssessment({
    required this.classification,
    required this.source,
    required this.budgetMyr,
    required this.confidence,
    required this.note,
    this.lowerMyr,
    this.upperMyr,
    this.currencyCode,
  });

  final String classification;
  final String source;
  final double budgetMyr;
  final double? lowerMyr;
  final double? upperMyr;
  final String? currencyCode;
  final String confidence;
  final String note;

  factory RecommendationPriceAssessment.fromJson(Object? value) {
    final map = _map(value, 'priceAssessment');
    return RecommendationPriceAssessment(
      classification: map['classification'] as String? ?? 'price_unavailable',
      source: map['source'] as String? ?? 'none',
      budgetMyr: _double(map['budgetMyr']) ?? 0,
      lowerMyr: _double(map['lowerMyr']),
      upperMyr: _double(map['upperMyr']),
      currencyCode: map['currencyCode'] as String?,
      confidence: map['confidence'] as String? ?? 'unknown',
      note: map['note'] as String? ?? '',
    );
  }
}

class RecommendationExplanation {
  const RecommendationExplanation({
    required this.code,
    required this.text,
    required this.evidenceSource,
  });

  final String code;
  final String text;
  final String evidenceSource;

  factory RecommendationExplanation.fromJson(Object? value) {
    final map = _map(value, 'explanation');
    return RecommendationExplanation(
      code: map['code'] as String? ?? '',
      text: map['text'] as String? ?? '',
      evidenceSource: map['evidenceSource'] as String? ?? 'none',
    );
  }
}

class RecommendationResultItem {
  const RecommendationResultItem({
    required this.restaurant,
    required this.cuisineEvidence,
    required this.priceAssessments,
    required this.halalStatus,
    required this.budgetGroup,
    required this.explanations,
    required this.caveats,
    this.distanceKm,
    this.topsisRank,
    required this.displayPosition,
    this.relativeCloseness,
    this.broaderSuggestion = false,
  });

  final RecommendationRestaurantDisplay restaurant;
  final List<RecommendationCuisineEvidence> cuisineEvidence;
  final List<RecommendationPriceAssessment> priceAssessments;
  final double? distanceKm;
  final String halalStatus;
  final String budgetGroup;
  final int? topsisRank;
  final int displayPosition;
  final double? relativeCloseness;
  final List<RecommendationExplanation> explanations;
  final List<String> caveats;

  /// Not a clear match for the food or cuisine asked for in chat. Separate from
  /// [budgetGroup], and never part of the ranking.
  final bool broaderSuggestion;

  factory RecommendationResultItem.fromJson(Object? value) {
    final map = _map(value, 'recommendation');
    return RecommendationResultItem(
      restaurant: RecommendationRestaurantDisplay.fromJson(map['restaurant']),
      cuisineEvidence: _mapList(
        map['cuisineEvidence'],
        'cuisineEvidence',
      ).map(RecommendationCuisineEvidence.fromJson).toList(growable: false),
      priceAssessments: _mapList(
        map['priceAssessments'],
        'priceAssessments',
      ).map(RecommendationPriceAssessment.fromJson).toList(growable: false),
      distanceKm: _double(map['distanceKm']),
      halalStatus: map['halalStatus'] as String? ?? 'halal_unknown',
      budgetGroup: map['budgetGroup'] as String? ?? 'main',
      topsisRank: _int(map['topsisRank']),
      displayPosition: _int(map['displayPosition']) ?? 0,
      relativeCloseness: _double(map['relativeCloseness']),
      explanations: _mapList(
        map['explanations'],
        'explanations',
      ).map(RecommendationExplanation.fromJson).toList(growable: false),
      caveats:
          (map['caveats'] as List?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const [],
      broaderSuggestion: map['broaderSuggestion'] == true,
    );
  }
}

class RecommendationResultCounts {
  const RecommendationResultCounts({
    required this.received,
    required this.eligible,
    required this.main,
    required this.alternatives,
    required this.excluded,
  });

  final int received;
  final int eligible;
  final int main;
  final int alternatives;
  final int excluded;

  factory RecommendationResultCounts.fromJson(Object? value) {
    final map = _map(value, 'counts');
    return RecommendationResultCounts(
      received: _int(map['received']) ?? 0,
      eligible: _int(map['eligible']) ?? 0,
      main: _int(map['main']) ?? 0,
      alternatives: _int(map['alternatives']) ?? 0,
      excluded: _int(map['excluded']) ?? 0,
    );
  }
}

class RecommendationResponseError {
  const RecommendationResponseError({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  static RecommendationResponseError? fromJson(Object? value) {
    if (value == null) return null;
    final map = _map(value, 'error');
    return RecommendationResponseError(
      code: map['code'] as String? ?? '',
      message: map['message'] as String? ?? '',
    );
  }
}

class RecommendationResponse {
  const RecommendationResponse({
    required this.status,
    required this.origin,
    required this.mainResults,
    required this.alternatives,
    required this.counts,
    required this.exclusionReasons,
    required this.retrievalWarnings,
    this.error,
    this.explanationContext,
  });

  final RecommendationResponseStatus status;
  final RecommendationOrigin origin;
  final Map<String, dynamic>? explanationContext;
  final List<RecommendationResultItem> mainResults;
  final List<RecommendationResultItem> alternatives;
  final RecommendationResultCounts counts;
  final Map<String, int> exclusionReasons;
  final List<String> retrievalWarnings;
  final RecommendationResponseError? error;

  factory RecommendationResponse.fromJson(Map<String, dynamic> map) {
    final origin = _map(map['origin'], 'origin');
    final source = RecommendationOriginSource.values.firstWhere(
      (value) => value.wireValue == origin['source'],
      orElse: () => throw const FormatException('Invalid origin source.'),
    );
    final latitude = _double(origin['latitude']);
    final longitude = _double(origin['longitude']);
    if (latitude == null || longitude == null) {
      throw const FormatException('Invalid response origin.');
    }
    final rawReasons = _map(map['exclusionReasons'], 'exclusionReasons');
    return RecommendationResponse(
      status: RecommendationResponseStatus.parse(map['status']),
      explanationContext:
          map['explanationContext'] is Map &&
              (map['explanationContext'] as Map)['version'] == 1
          ? Map<String, dynamic>.from(map['explanationContext'] as Map)
          : null,
      origin: RecommendationOrigin(
        source: source,
        latitude: latitude,
        longitude: longitude,
        label: origin['label'] as String?,
      ),
      mainResults: _mapList(
        map['mainResults'],
        'mainResults',
      ).map(RecommendationResultItem.fromJson).toList(growable: false),
      alternatives: _mapList(
        map['alternatives'],
        'alternatives',
      ).map(RecommendationResultItem.fromJson).toList(growable: false),
      counts: RecommendationResultCounts.fromJson(map['counts']),
      exclusionReasons: rawReasons.map(
        (key, value) => MapEntry(key, _int(value) ?? 0),
      ),
      retrievalWarnings:
          (map['retrievalWarnings'] as List?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const [],
      error: RecommendationResponseError.fromJson(map['error']),
    );
  }
}
