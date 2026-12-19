import 'package:flutter_test/flutter_test.dart';
import 'package:nom_nom_mobile/models/recommendation_response.dart';
import 'package:nom_nom_mobile/models/recommendation_request.dart';
import 'package:nom_nom_mobile/utils/recommendation_explanation.dart';

RecommendationResultItem item({
  List<RecommendationCuisineEvidence> cuisine = const [],
  List<RecommendationPriceAssessment> prices = const [],
  double? distance,
  int? reviews,
  double rating = 5,
  RecommendationPriceRange? priceRange,
}) => RecommendationResultItem(
  restaurant: RecommendationRestaurantDisplay(
    placeId: 'place',
    latitude: 0,
    longitude: 0,
    rating: rating,
    priceRange: priceRange,
    userRatingCount: reviews,
  ),
  cuisineEvidence: cuisine,
  priceAssessments: prices,
  distanceKm: distance,
  halalStatus: 'halal_unknown',
  budgetGroup: 'main',
  explanations: const [],
  caveats: const [],
  displayPosition: 1,
);
RecommendationPriceAssessment price(String c) => RecommendationPriceAssessment(
  classification: c,
  source: 'test',
  budgetMyr: 30,
  confidence: 'unknown',
  note: '',
);
void main() {
  test('uses supported matches and the same facts for both lengths', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(
          cuisine: const [
            RecommendationCuisineEvidence(
              cuisineId: 'japanese',
              score: 10,
              kind: 'structured_type',
            ),
          ],
          prices: [price('likely_within_budget')],
          distance: 1.2,
          reviews: 1,
        ),
      ),
    );
    expect(r.short, contains('preference for Japanese food'));
    expect(r.short, contains('estimated price range'));
    expect(r.detailed, startsWith(r.short));
    expect(r.detailed, contains('straight line'));
    expect(r.detailed, contains('1 review.'));
  });
  test('unknown cuisine and pricing do not claim a mismatch or budget fit', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(
          cuisine: const [
            RecommendationCuisineEvidence(
              cuisineId: 'indian',
              score: 0,
              kind: 'none',
            ),
          ],
          prices: [price('price_unavailable')],
        ),
      ),
    );
    expect(r.detailed, contains('could not be confirmed'));
    expect(r.detailed, contains('cannot confirm'));
    expect(r.detailed, isNot(contains('matches your')));
    expect(r.detailed, isNot(contains('0.0 km')));
  });
  test('price level alone does not establish a budget match', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(prices: [price('price_level_only')]),
      ),
    );
    expect(r.short, contains('cannot confirm'));
  });
  test('missing evidence uses neutral fallback', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(item()),
    );
    expect(r.short, 'A recommendation from your current search.');
  });
  test(
    'captures original hard distance and does not claim an unavailable distance',
    () {
      final request = RecommendationRequest(
        mode: RecommendationMode.directory,
        origin: const RecommendationOrigin(
          source: RecommendationOriginSource.selectedArea,
          latitude: 1,
          longitude: 2,
          label: 'Sunway',
        ),
        directory: const RecommendationDirectoryFilters(
          distance: RecommendationDistanceFilter.within(5),
          cuisineIds: ['japanese', 'indian'],
        ),
      );
      final context = RecommendationExplanationContext(
        item(distance: 1.2),
        request: request,
      );
      expect(context.requestSnapshot, contains('japanese'));
      expect(context.requestSnapshot, contains('indian'));
      expect(context.requestOriginLabel, 'Sunway');
      expect(
        formatRecommendationReasons(context).detailed,
        contains('within your 5 km limit'),
      );
      final missing = RecommendationExplanationContext(
        item(),
        request: request,
      );
      expect(
        formatRecommendationReasons(missing).detailed,
        isNot(contains('within your 5 km')),
      );
    },
  );
  test('multiple supported cuisines use readable names', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(
          cuisine: const [
            RecommendationCuisineEvidence(
              cuisineId: 'japanese',
              score: 10,
              kind: 'structured_type',
            ),
            RecommendationCuisineEvidence(
              cuisineId: 'indian',
              score: 10,
              kind: 'structured_type',
            ),
          ],
        ),
      ),
    );
    expect(r.short, contains('Japanese food and Indian food'));
  });
  test('name keyword remains qualified', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(
          cuisine: const [
            RecommendationCuisineEvidence(
              cuisineId: 'japanese',
              score: 8,
              kind: 'name_keyword',
            ),
          ],
        ),
      ),
    );
    expect(r.short, contains('suggests it may match'));
  });
  test(
    'backend effective distance overrides client request and remains immutable',
    () {
      final effective = <String, dynamic>{
        'version': 1,
        'soft': {'preferredDistanceKm': 3},
        'constraints': {'maximumDistanceKm': 5},
      };
      final context = RecommendationExplanationContext(
        item(distance: 4),
        effectiveContext: effective,
      );
      (effective['constraints'] as Map)['maximumDistanceKm'] = 1;
      expect(
        formatRecommendationReasons(context).detailed,
        contains('within your 5 km limit'),
      );
    },
  );
  test('soft preferred distance is qualified as straight-line', () {
    final context = RecommendationExplanationContext(
      item(distance: 4),
      effectiveContext: {
        'version': 1,
        'soft': {'preferredDistanceKm': 3},
        'constraints': {},
      },
    );
    expect(
      formatRecommendationReasons(context).detailed,
      contains('beyond your preferred 3 km distance'),
    );
  });
  test('strict and flexible budgets retain their correct wording', () {
    for (final mode in ['strict', 'flexible']) {
      final context = RecommendationExplanationContext(
        item(prices: [price('likely_within_budget')]),
        effectiveContext: {
          'version': 1,
          'soft': {},
          'constraints': {
            'budgets': [
              {'amountMyr': 30, 'mode': mode},
            ],
          },
        },
      );
      final text = formatRecommendationReasons(context).short;
      expect(
        text,
        contains(mode == 'strict' ? 'RM30 budget limit' : 'RM30 budget'),
      );
    }
  });
  test('zero rounded distance leads and names the uncertain cuisine', () {
    final r = formatRecommendationReasons(
      RecommendationExplanationContext(
        item(
          distance: 0.01,
          cuisine: const [
            RecommendationCuisineEvidence(
              cuisineId: 'indian',
              score: 0,
              kind: 'none',
            ),
          ],
        ),
        request: RecommendationRequest(
          mode: RecommendationMode.directory,
          origin: const RecommendationOrigin(
            source: RecommendationOriginSource.selectedArea,
            latitude: 1,
            longitude: 2,
            label: 'Subang Jaya',
          ),
        ),
      ),
    );
    expect(r.short, startsWith('It is very close to Subang Jaya'));
    expect(
      r.short,
      contains('Indian cuisine preference could not be confirmed'),
    );
    expect(r.detailed, contains(r.short));
    expect(r.short, isNot(contains('0.0 km')));
  });
  test('restaurant-specific distance distinguishes otherwise similar tips', () {
    final one = formatRecommendationReasons(
      RecommendationExplanationContext(item(distance: 0.3)),
    );
    final two = formatRecommendationReasons(
      RecommendationExplanationContext(item(distance: 1.2)),
    );
    expect(one.short, contains('0.3 km'));
    expect(two.short, contains('1.2 km'));
    expect(one.short, isNot(two.short));
  });
  test('card and details use same evidence with fuller details', () {
    final context = RecommendationExplanationContext(
      item(
        cuisine: const [
          RecommendationCuisineEvidence(
            cuisineId: 'cafe_dessert',
            score: 10,
            kind: 'structured_type',
          ),
        ],
        distance: 0.1,
        rating: 4.7,
        reviews: 162,
        priceRange: const RecommendationPriceRange(
          startPrice: RecommendationMoneyEvidence(
            currencyCode: 'MYR',
            units: '1',
          ),
          endPrice: RecommendationMoneyEvidence(
            currencyCode: 'MYR',
            units: '20',
          ),
        ),
      ),
      request: RecommendationRequest(
        mode: RecommendationMode.directory,
        origin: const RecommendationOrigin(
          source: RecommendationOriginSource.mapPosition,
          latitude: 1,
          longitude: 2,
          label: 'Selected map position',
        ),
      ),
    );
    final r = formatRecommendationReasons(context);
    expect(r.short, contains('cafés and desserts'));
    expect(r.short, contains('your selected location'));
    expect(r.short, contains('4.7'));
    expect(r.short, isNot(contains('Selected map position')));
    expect(r.short, isNot(contains('162')));
    expect(r.detailed, contains('162 reviews'));
    expect(r.detailed, contains('RM1–20'));
    expect(r.detailed, contains('straight line'));
    expect(r.detailed, isNot(r.short));
  });
  test('price range alone never produces an empty tip', () {
    final c = RecommendationExplanationContext(
      item(
        priceRange: const RecommendationPriceRange(
          startPrice: RecommendationMoneyEvidence(
            currencyCode: 'MYR',
            units: '1',
          ),
          endPrice: RecommendationMoneyEvidence(
            currencyCode: 'MYR',
            units: '20',
          ),
        ),
      ),
    );
    expect(formatRecommendationReasons(c).short, contains('RM1–20'));
  });

  group('preferred budget', () {
    RecommendationMoneyEvidence rm(Object? units, {int? nanos}) =>
        RecommendationMoneyEvidence(
          currencyCode: 'MYR',
          units: units,
          nanos: nanos,
        );
    RecommendationPriceRange range(
      RecommendationMoneyEvidence? low,
      RecommendationMoneyEvidence? high,
    ) => RecommendationPriceRange(startPrice: low, endPrice: high);
    RecommendationReasons reasons(
      RecommendationPriceRange? priceRange, {
      Object? budget = 30,
      bool explain = true,
      List<Map<String, Object>> hard = const [],
      List<RecommendationPriceAssessment> prices = const [],
    }) => formatRecommendationReasons(
      RecommendationExplanationContext(
        item(priceRange: priceRange, prices: prices, distance: 1.2, reviews: 9),
        effectiveContext: {
          'version': 1,
          'soft': {'budgetMyr': budget},
          'constraints': {'budgets': hard},
        },
        explainSoftBudget: explain,
      ),
    );
    const fits = 'Its estimated price range fits your preferred RM30 budget.';
    const overlaps =
        'Its estimated price range partly overlaps with your preferred RM30 budget.';
    const mayFit =
        'Its estimated price range may fit your preferred RM30 budget.';
    const above =
        'Its estimated price range is above your preferred RM30 budget.';
    const unknown =
        'Available pricing information cannot confirm whether it fits your preferred RM30 budget.';

    // The same cases are checked against the backend in budget.test.ts.
    final cases = <String, (RecommendationPriceRange?, String)>{
      'within': (range(rm('10'), rm('20')), fits),
      'upper price equal to the budget': (range(rm('20'), rm('30')), fits),
      'only an upper price within': (range(null, rm('30')), fits),
      'one sen above the budget': (
        range(rm('20'), rm('30', nanos: 10000000)),
        overlaps,
      ),
      'overlapping': (range(rm('20'), rm('40')), overlaps),
      'lower price equal to the budget': (range(rm('30'), rm('40')), overlaps),
      'only a lower price within': (range(rm('20'), null), mayFit),
      'only an upper price above': (range(null, rm('40')), mayFit),
      'lower price above': (range(rm('31'), rm('50')), above),
      'only a lower price above': (range(rm('40'), null), above),
      'no price range': (null, unknown),
      'empty price range': (range(null, null), unknown),
      'unreadable amounts': (range(rm('abc'), rm(null)), unknown),
      'reversed range': (range(rm('40'), rm('20')), unknown),
      'another currency': (
        range(
          const RecommendationMoneyEvidence(currencyCode: 'SGD', units: '5'),
          const RecommendationMoneyEvidence(currencyCode: 'SGD', units: '9'),
        ),
        unknown,
      ),
      'mixed currencies': (
        range(
          rm('5'),
          const RecommendationMoneyEvidence(currencyCode: 'USD', units: '9'),
        ),
        unknown,
      ),
      'no currency': (
        range(null, const RecommendationMoneyEvidence(units: '9')),
        unknown,
      ),
    };
    cases.forEach((name, value) {
      test(name, () {
        final result = reasons(value.$1);
        expect(result.short, contains(value.$2));
        expect(result.detailed, contains(value.$2));
        expect('budget'.allMatches(result.detailed), hasLength(1));
      });
    });

    test('uses the effective amount, including sen', () {
      final price = range(rm('40'), rm('45'));
      expect(
        reasons(price, budget: 45).short,
        contains('fits your preferred RM45 budget.'),
      );
      expect(
        reasons(price, budget: 25.5).short,
        contains('is above your preferred RM25.50 budget.'),
      );
    });
    test('says nothing without a usable preferred budget', () {
      for (final budget in <Object?>[null, 0, -5, 'RM30']) {
        expect(
          reasons(range(rm('10'), rm('20')), budget: budget).detailed,
          isNot(contains('budget')),
        );
      }
    });
    test('is off unless requested, so Bite Directory is unchanged', () {
      expect(
        reasons(range(rm('10'), rm('20')), explain: false).detailed,
        isNot(contains('budget')),
      );
    });
    test('a budget limit keeps its own wording', () {
      const wording = {
        'likely_within_budget': 'fits your RM30 budget.',
        'possibly_within_budget':
            'does not fully confirm whether it fits your RM30 budget.',
        'likely_over_budget': 'may exceed your RM30 budget.',
        'price_level_only': 'cannot confirm whether it fits your RM30 budget.',
        'price_unavailable': 'cannot confirm whether it fits your RM30 budget.',
      };
      wording.forEach((classification, text) {
        RecommendationReasons result(bool explain) => reasons(
          range(rm('20'), rm('40')),
          budget: 45,
          explain: explain,
          hard: [
            {'amountMyr': 30, 'mode': 'flexible'},
          ],
          prices: [price(classification)],
        );
        expect(result(true).detailed, contains(text));
        expect(result(true).detailed, isNot(contains('preferred')));
        expect(result(true).detailed, result(false).detailed);
        expect(result(true).short, result(false).short);
      });
    });
    test('explains only the latest budget when its type changes', () {
      final priceRange = range(rm('20'), rm('40'));
      final limit = reasons(
        priceRange,
        budget: null,
        hard: [
          {'amountMyr': 25, 'mode': 'flexible'},
        ],
        prices: const [
          RecommendationPriceAssessment(
            classification: 'possibly_within_budget',
            source: 'myr_price_range',
            budgetMyr: 25,
            confidence: 'high',
            note: '',
          ),
        ],
      ).detailed;
      expect(limit, contains('your RM25 budget'));
      expect(limit, isNot(contains('preferred')));
      final preferred = reasons(priceRange, budget: 40).detailed;
      expect(preferred, contains('fits your preferred RM40 budget.'));
      expect(preferred, isNot(contains('RM25')));
    });
    test('short tips keep their order and length limit', () {
      RecommendationReasons tip(int high, String kind) =>
          formatRecommendationReasons(
            RecommendationExplanationContext(
              item(
                cuisine: [
                  RecommendationCuisineEvidence(
                    cuisineId: 'korean',
                    score: kind == 'none' ? 0 : 10,
                    kind: kind,
                  ),
                ],
                priceRange: range(rm('20'), rm(high)),
                distance: 1.2,
                reviews: 9,
              ),
              effectiveContext: const {
                'version': 1,
                'soft': {'budgetMyr': 30},
                'constraints': {'budgets': <Object>[]},
              },
              explainSoftBudget: true,
            ),
          );
      expect(
        tip(30, 'structured_type').short,
        'Matches your preference for Korean food. It is approximately 1.2 km '
        'from your selected location in a straight line. $fits',
      );
      expect(tip(40, 'structured_type').short, endsWith(overlaps));
      // An unconfirmed cuisine still takes the single caution.
      final unconfirmed = tip(40, 'none');
      expect(unconfirmed.short, endsWith('could not be confirmed.'));
      expect(unconfirmed.short, isNot(contains('budget')));
      expect(unconfirmed.detailed, contains(overlaps));
    });
  });
}
