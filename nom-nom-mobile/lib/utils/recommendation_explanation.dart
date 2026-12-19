import 'dart:convert';

import '../models/recommendation_request.dart';
import '../models/restaurant_cuisine.dart';
import '../models/recommendation_response.dart';

/// A snapshot of the evidence returned for one recommendation generation.
class RecommendationExplanationContext {
  RecommendationExplanationContext(
    RecommendationResultItem item, {
    RecommendationRequest? request,
    Map<String, dynamic>? effectiveContext,
    this.explainSoftBudget = false,
  }) : effectiveSnapshot = effectiveContext == null
           ? null
           : jsonEncode(effectiveContext),
       requestSnapshot = request == null ? null : jsonEncode(request.toJson()),
       requestOriginLabel = request?.origin.label,
       maximumDistanceKm = switch (request?.directory?.distance) {
         WithinRecommendationDistance(:final maxKm) => maxKm,
         _ => request?.chatbot?.hard?.maxDistanceKm,
       },
       placeId = item.restaurant.placeId,
       priceRange = item.restaurant.priceRange,
       cuisine = List.unmodifiable(item.cuisineEvidence),
       prices = List.unmodifiable(item.priceAssessments),
       distanceKm = item.distanceKm,
       rating = item.restaurant.rating,
       reviewCount = item.restaurant.userRatingCount;

  /// Exact client request serialized at creation; server-loaded profile data may be absent.
  final String? effectiveSnapshot;

  /// Whether a preferred budget is explained when no budget limit applies.
  final bool explainSoftBudget;
  final String? requestSnapshot;
  final String? requestOriginLabel;
  final double? maximumDistanceKm;
  final String placeId;
  final RecommendationPriceRange? priceRange;
  final List<RecommendationCuisineEvidence> cuisine;
  final List<RecommendationPriceAssessment> prices;
  final double? distanceKm;
  final double? rating;
  final int? reviewCount;
}

class RecommendationReasons {
  const RecommendationReasons({required this.short, required this.detailed});
  final String short;
  final String detailed;
}

/// A valid MYR amount, or null. The currency is never assumed or converted.
double? _myrAmount(RecommendationMoneyEvidence? money) {
  if (money?.currencyCode?.toUpperCase() != 'MYR') return null;
  final units = num.tryParse('${money!.units ?? ''}')?.toDouble();
  if (units == null || !units.isFinite || units < 0) return null;
  return units + (money.nanos ?? 0) / 1000000000;
}

/// Explains a preferred budget using the same price rules as the backend's
/// budget.ts, which sends an assessment only when a budget limit applies.
({bool fits, String text}) _softBudgetReason(
  RecommendationPriceRange? range,
  double budget,
) {
  final label =
      'your preferred RM${budget.toStringAsFixed(budget == budget.roundToDouble() ? 0 : 2)} budget';
  final lower = _myrAmount(range?.startPrice);
  final upper = _myrAmount(range?.endPrice);
  final otherCurrency = [range?.startPrice, range?.endPrice].any(
    (money) =>
        money?.currencyCode != null &&
        money!.currencyCode!.toUpperCase() != 'MYR',
  );
  if (otherCurrency ||
      (lower == null && upper == null) ||
      (lower != null && upper != null && upper < lower)) {
    return (
      fits: false,
      text:
          'Available pricing information cannot confirm whether it fits $label.',
    );
  }
  if (upper != null && upper <= budget) {
    return (fits: true, text: 'Its estimated price range fits $label.');
  }
  if (lower != null && lower > budget) {
    return (fits: false, text: 'Its estimated price range is above $label.');
  }
  return (
    fits: false,
    text: lower != null && upper != null
        ? 'Its estimated price range partly overlaps with $label.'
        : 'Its estimated price range may fit $label.',
  );
}

RecommendationReasons formatRecommendationReasons(
  RecommendationExplanationContext c,
) {
  final positive = <String>[];
  final caveats = <String>[];
  String? cuisineFact, budgetFact, distanceFact, ratingFact;
  String? shortRatingFact, priceRangeFact;
  final effective = c.effectiveSnapshot == null
      ? null
      : jsonDecode(c.effectiveSnapshot!) as Map<String, dynamic>;
  final constraints = effective?['constraints'] is Map
      ? effective!['constraints'] as Map
      : null;
  final soft = effective?['soft'] is Map ? effective!['soft'] as Map : null;
  final matches = c.cuisine
      .where((e) => e.kind == 'structured_type' || e.kind == 'name_keyword')
      .toList();
  String label(String id) =>
      RestaurantCuisineClassifier.preferenceCuisines
          .where((c) => c.id == id)
          .map((c) => c.label)
          .firstOrNull ??
      id.replaceAll('_', ' ');
  String cuisineName(String id) => switch (id) {
    'cafe_dessert' => 'cafés and desserts',
    'local_food' => 'local food',
    _ => '${label(id)} food',
  };
  if (matches.isNotEmpty) {
    final names = matches
        .map((e) => cuisineName(e.cuisineId))
        .toSet()
        .join(' and ');
    final softIds = soft?['cuisineIds'];
    final requirements = constraints?['cuisines'];
    final hardIds = requirements is List
        ? requirements.whereType<Map>().expand(
            (r) => r['cuisineIds'] is List
                ? (r['cuisineIds'] as List).whereType<String>()
                : <String>[],
          )
        : <String>[];
    final hardOnly =
        effective != null &&
        matches.every((e) => hardIds.contains(e.cuisineId)) &&
        !(softIds is List && matches.any((e) => softIds.contains(e.cuisineId)));
    if (matches.every((e) => e.kind == 'structured_type')) {
      cuisineFact = hardOnly
          ? 'Matches your selected cuisine requirement: $names.'
          : 'Matches your preference for $names.';
    } else {
      cuisineFact =
          'Its name or listed category suggests it may match your preference for $names.';
    }
  } else if (c.cuisine.isNotEmpty) {
    final names = c.cuisine
        .map((e) => label(e.cuisineId))
        .toSet()
        .join(' and ');
    caveats.add(
      'A match with your $names cuisine preference could not be confirmed.',
    );
  }
  for (final p in c.prices) {
    final budget = p.budgetMyr == p.budgetMyr.roundToDouble()
        ? p.budgetMyr.toStringAsFixed(0)
        : p.budgetMyr.toStringAsFixed(2);
    final budgetRequirements = constraints?['budgets'];
    final relevant = budgetRequirements is List
        ? budgetRequirements
              .whereType<Map>()
              .where((b) => b['amountMyr'] == p.budgetMyr)
              .toList()
        : <Map>[];
    final strict = relevant.any((b) => b['mode'] == 'strict');
    final flexible = !strict && relevant.any((b) => b['mode'] == 'flexible');
    final budgetLabel = strict
        ? 'RM$budget budget limit'
        : flexible
        ? 'RM$budget budget'
        : 'RM$budget budget';
    switch (p.classification) {
      case 'likely_within_budget':
        budgetFact = 'Its estimated price range fits your $budgetLabel.';
      case 'likely_over_budget':
        caveats.add('Its estimated price range may exceed your $budgetLabel.');
      case 'possibly_within_budget':
        caveats.add(
          'Its price range does not fully confirm whether it fits your $budgetLabel.',
        );
      case 'price_level_only':
      case 'price_unavailable':
        caveats.add(
          'Available pricing cannot confirm whether it fits your $budgetLabel.',
        );
    }
    break;
  }
  final hardBudgets = constraints?['budgets'];
  final softBudget = soft?['budgetMyr'];
  if (c.explainSoftBudget &&
      c.prices.isEmpty &&
      (hardBudgets is! List || hardBudgets.isEmpty) &&
      softBudget is num &&
      softBudget.isFinite &&
      softBudget > 0) {
    final reason = _softBudgetReason(c.priceRange, softBudget.toDouble());
    if (reason.fits) {
      budgetFact = reason.text;
    } else {
      caveats.add(reason.text);
    }
  }
  final d = c.distanceKm;
  if (d != null && d.isFinite && d >= 0) {
    final rawMax = constraints?['maximumDistanceKm'];
    final rawOrigin = c.requestOriginLabel?.trim();
    final origin =
        rawOrigin == null ||
            rawOrigin.isEmpty ||
            rawOrigin.toLowerCase() == 'selected map position'
        ? null
        : rawOrigin;
    final max = rawMax is num ? rawMax.toDouble() : c.maximumDistanceKm;
    if (max != null && max.isFinite && d <= max) {
      final where = origin != null && origin.isNotEmpty
          ? 'from $origin'
          : 'from your selected location';
      final proximity = d < 0.05
          ? 'very close to ${origin != null && origin.isNotEmpty ? origin : 'your selected location'}'
          : 'approximately ${d.toStringAsFixed(1)} km $where';
      distanceFact =
          'It is $proximity in a straight line, within your ${max.toStringAsFixed(max == max.roundToDouble() ? 0 : 1)} km limit.';
    } else {
      final preferred = soft?['preferredDistanceKm'];
      if (preferred is num && preferred > 0 && d > preferred) {
        caveats.add(
          'It is approximately ${d.toStringAsFixed(1)} km away in a straight line, beyond your preferred ${preferred.toString()} km distance.',
        );
      } else {
        final place = origin != null && origin.isNotEmpty
            ? origin
            : 'your selected location';
        distanceFact = d < 0.05
            ? 'It is very close to $place by straight-line distance.'
            : 'It is approximately ${d.toStringAsFixed(1)} km from $place in a straight line.';
      }
    }
  }
  final rating = c.rating, count = c.reviewCount;
  if (rating != null && rating.isFinite && count != null && count > 0) {
    shortRatingFact = 'Google rating: ${rating.toStringAsFixed(1)}.';
    ratingFact =
        'It has a Google rating of ${rating.toStringAsFixed(1)} from $count ${count == 1 ? 'review' : 'reviews'}.';
  }
  final range = c.priceRange;
  double? amount(RecommendationMoneyEvidence? m) {
    if (m == null || (m.currencyCode != null && m.currencyCode != 'MYR')) {
      return null;
    }
    final units = num.tryParse('${m.units ?? ''}')?.toDouble();
    if (units == null || !units.isFinite || units < 0) return null;
    final value = units + (m.nanos ?? 0) / 1000000000;
    return value.isFinite && value >= 0 ? value : null;
  }

  String money(double n) =>
      n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2);
  final lower = amount(range?.startPrice), upper = amount(range?.endPrice);
  if (lower != null && upper != null && upper >= lower) {
    priceRangeFact =
        'Its listed approximate price range is RM${money(lower)}–${money(upper)}.';
  }
  if (cuisineFact != null) positive.add(cuisineFact);
  if (distanceFact != null) positive.add(distanceFact);
  if (budgetFact != null) positive.add(budgetFact);
  if (ratingFact != null) positive.add(ratingFact);
  final facts = [...positive, ?priceRangeFact, ...caveats];
  if (facts.isEmpty) {
    return const RecommendationReasons(
      short: 'A recommendation from your current search.',
      detailed:
          'A recommendation from your current search. More supporting details are unavailable.',
    );
  }
  final shortFacts = <String>[
    ?cuisineFact,
    ?distanceFact,
    ?budgetFact,
    if (shortRatingFact != null && budgetFact == null) shortRatingFact,
  ];
  if (shortFacts.isEmpty && caveats.isEmpty && priceRangeFact != null) {
    shortFacts.add(priceRangeFact);
  }
  return RecommendationReasons(
    short: [
      ...shortFacts.take(caveats.isEmpty ? 3 : 2),
      ...caveats.take(1),
    ].join(' '),
    detailed: facts.join(' '),
  );
}
