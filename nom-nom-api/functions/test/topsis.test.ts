/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {calculateAhp} from "../src/recommendation/ahp.js";
import {integrateCbfEligibility}
  from "../src/recommendation/cbf-integration.js";
import {
  RecommendationRequest,
  RestaurantCandidate,
} from "../src/recommendation/contracts.js";
import {RecommendationRetrievalResult}
  from "../src/recommendation/retrieval/contracts.js";
import {
  calculateTopsis,
  rankEligibleRecommendations,
} from "../src/recommendation/topsis.js";

const origin = {source: "gps" as const, latitude: 3, longitude: 101};

/** Creates a valid candidate for ranking tests. */
function candidate(
  placeId: string,
  overrides: Partial<RestaurantCandidate> = {},
): RestaurantCandidate {
  return {
    placeId,
    name: placeId,
    latitude: 3,
    longitude: 101,
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.5,
    userRatingCount: 100,
    ...overrides,
  };
}

/** Wraps normalized candidates in Phase 2 retrieval diagnostics. */
function retrieval(candidates: RestaurantCandidate[]):
  RecommendationRetrievalResult {
  return {
    origin,
    radiusMeters: 5000,
    candidates,
    callsUsed: 1,
    maximumCalls: 1,
    targetReached: false,
    calls: [],
    coverage: {
      requestedRadiusMeters: 5000,
      appliedRadiusMeters: 5000,
      googleNearbyRadiusCapMeters: 50000,
      radiusWasCapped: false,
    },
    limitations: [],
  };
}

/** Runs CBF and ranking from a raw preference request. */
function rank(
  candidates: RestaurantCandidate[],
  request: Partial<Omit<RecommendationRequest, "candidates">> = {},
) {
  const cbf = integrateCbfEligibility(
    {origin, ...request},
    retrieval(candidates),
  );
  return rankEligibleRecommendations(cbf);
}

test("standard TOPSIS reproduces the Chapter 3 worked example", () => {
  const ahp = calculateAhp();
  assert.equal(ahp.status, "default");
  if (ahp.status !== "default") return;
  const result = calculateTopsis([
    [9, 2.0, 25, 4.6, 520],
    [8, 1.2, 22, 4.5, 680],
    [10, 3.1, 30, 4.8, 1050],
  ], ["benefit", "cost", "cost", "benefit", "benefit"], ahp.weightVector);
  assert.ok(Math.abs((result.closeness[0] ?? 0) - 0.5544) < 0.001);
  assert.ok(Math.abs((result.closeness[1] ?? 0) - 0.6917) < 0.001);
  assert.ok(Math.abs((result.closeness[2] ?? 0) - 0.3155) < 0.001);
});

test("missing rating, review count, and comparable price are imputed", () => {
  const result = rank([
    candidate("a", {
      rating: 4,
      userRatingCount: 50,
      priceRange: {endPrice: {currencyCode: "MYR", units: 20}},
    }),
    candidate("b", {
      rating: null,
      userRatingCount: null,
      priceRange: null,
    }),
    candidate("c", {
      rating: 5,
      userRatingCount: 200,
      priceRange: {endPrice: {currencyCode: "MYR", units: 40}},
      latitude: 3.01,
    }),
  ]);
  assert.notEqual(result.status, "ahp_failure");
  if (result.status === "ahp_failure") return;
  assert.equal(result.diagnostics.missingRatingsImputed, 1);
  assert.equal(result.diagnostics.missingReviewCountsImputed, 1);
  assert.equal(result.diagnostics.missingPricesImputed, 1);
  const missing = result.globalOrder.find(
    (item) => item.evaluation.candidate.placeId === "b",
  );
  assert.equal(missing?.criteria.rating.rankingValue, 4.5);
  assert.equal(missing?.criteria.popularity.originalValue, null);
  assert.equal(missing?.criteria.price.originalValue, null);
  assert.equal(missing?.criteria.price.rankingValue, 0.5);
  assert.equal(missing?.criteria.price.imputed, true);
  assert.equal(missing?.criteria.price.missing, true);
  assert.equal(missing?.criteria.price.source, "median_myr_upper_bound");
});

test("active-budget unknown price keeps missing evidence separate", () => {
  const result = rank([
    candidate("known", {
      priceRange: {endPrice: {currencyCode: "MYR", units: 30}},
    }),
    candidate("unknown", {priceRange: null, priceLevel: null}),
  ], {
    directory: {budget: {kind: "up_to", amountMyr: 30}},
  });
  assert.notEqual(result.status, "ahp_failure");
  if (result.status === "ahp_failure") return;
  const unknown = result.globalOrder.find(
    (item) => item.evaluation.candidate.placeId === "unknown",
  );
  assert.equal(unknown?.criteria.price.originalValue, null);
  assert.equal(unknown?.criteria.price.rankingValue, 0.5);
  assert.equal(unknown?.criteria.price.missing, true);
  assert.equal(unknown?.criteria.price.imputed, false);
  assert.match(unknown?.criteria.price.source ?? "", /price_unavailable/);
  assert.equal(
    unknown?.evaluation.evidence.budget[0]?.evidence.classification,
    "price_unavailable",
  );
  assert.equal(unknown?.evaluation.candidate.priceRange, null);
  assert.equal(unknown?.evaluation.candidate.priceLevel, null);
});

test("inactive criteria are removed and remaining weights sum to one", () => {
  const result = rank([
    candidate("a", {rating: 4, userRatingCount: 10}),
    candidate("b", {rating: 5, userRatingCount: 100, latitude: 3.01}),
  ]);
  assert.equal(result.status, "ranked");
  assert.ok(result.diagnostics.inactiveCriteria.includes("cuisine_match"));
  assert.ok(result.diagnostics.inactiveCriteria.includes("price"));
  const total = Object.values(result.effectiveTopsisWeights)
    .reduce((sum, value) => sum + (value ?? 0), 0);
  assert.ok(Math.abs(total - 1) < 1e-12);
});

test("saved preferences and hard filters do not change default AHP", () => {
  const result = rank([
    candidate("a", {
      types: ["japanese_restaurant", "halal_restaurant", "restaurant"],
      priceRange: {endPrice: {currencyCode: "MYR", units: 20}},
    }),
    candidate("b", {
      types: ["japanese_restaurant", "halal_restaurant", "restaurant"],
      priceRange: {endPrice: {currencyCode: "MYR", units: 30}},
      latitude: 3.01,
    }),
  ], {
    profile: {
      cuisineIds: ["japanese"],
      budgetMyr: 30,
      preferredDistanceKm: 3,
      halalRequired: true,
    },
    directory: {
      cuisineIds: ["japanese"],
      distance: {kind: "within", maxKm: 5},
    },
  });
  assert.notEqual(result.status, "ahp_failure");
  if (result.status === "ahp_failure") return;
  const baseline = calculateAhp();
  assert.equal(baseline.status, "default");
  if (baseline.status !== "default") return;
  assert.equal(result.ahp.status, "default");
  assert.deepEqual(result.originalAhpWeights, baseline.weights);
});

test("single candidate is rank one with no misleading closeness", () => {
  const result = rank([candidate("only")]);
  assert.notEqual(result.status, "ahp_failure");
  if (result.status === "ahp_failure") return;
  assert.equal(result.globalOrder.length, 1);
  assert.equal(result.globalOrder[0].topsisCloseness, null);
  assert.equal(result.globalOrder[0].topsisRank, 1);
  assert.equal(result.globalOrder[0].displayPosition, 1);
});

test("identical candidates remain deterministically unranked", () => {
  const result = rank([candidate("b"), candidate("a")]);
  assert.equal(result.status, "unranked");
  assert.equal(result.diagnostics.noActiveCriteria, true);
  assert.equal(result.topsisCalculation, null);
  assert.deepEqual(result.globalOrder.map(
    (item) => item.evaluation.candidate.placeId), ["a", "b"]);
  assert.ok(result.globalOrder.every((item) => item.topsisRank === null));
});

test("equal closeness within tolerance shares a stable rank", () => {
  const result = rank([
    candidate("b", {rating: 5}),
    candidate("a", {rating: 5}),
    candidate("c", {rating: 4}),
  ]);
  assert.equal(result.status, "ranked");
  assert.notEqual(result.topsisCalculation, null);
  assert.deepEqual(result.globalOrder.slice(0, 2).map(
    (item) => item.evaluation.candidate.placeId), ["a", "b"]);
  assert.equal(typeof result.globalOrder[0].topsisRank, "number");
  assert.equal(result.globalOrder[0].topsisRank, 1);
  assert.equal(result.globalOrder[1].topsisRank, 1);
});

test("empty eligible set returns diagnostics and no ranked candidates", () => {
  const result = rank([candidate("not-halal")], {
    profile: {halalRequired: true},
  });
  assert.equal(result.status, "empty");
  assert.equal(result.globalOrder.length, 0);
  assert.equal(result.excluded.length, 1);
});

test("Main Results display first without changing TOPSIS rank", () => {
  const result = rank([
    candidate("main", {
      latitude: 3.02,
      rating: 3,
      userRatingCount: 1,
      priceRange: {endPrice: {currencyCode: "MYR", units: 30}},
    }),
    candidate("alternative", {
      rating: 5,
      userRatingCount: 10000,
      priceLevel: "PRICE_LEVEL_INEXPENSIVE",
    }),
  ], {
    directory: {budget: {kind: "up_to", amountMyr: 30}},
  });
  assert.equal(result.status, "ranked");
  assert.equal(
    result.globalOrder[0].evaluation.candidate.placeId,
    "alternative",
  );
  assert.equal(result.displayOrder[0].evaluation.candidate.placeId, "main");
  assert.equal(result.displayOrder[0].displayPosition, 1);
  const alternative = result.displayOrder.find(
    (item) => item.evaluation.candidate.placeId === "alternative",
  );
  assert.equal(alternative?.topsisRank, 1);
});

test("hard-filter exclusions can never enter TOPSIS ranking", () => {
  const result = rank([
    candidate("halal", {types: ["restaurant", "halal_restaurant"]}),
    candidate("excluded"),
  ], {profile: {halalRequired: true}});
  assert.notEqual(result.status, "ahp_failure");
  if (result.status === "ahp_failure") return;
  assert.deepEqual(result.globalOrder.map(
    (item) => item.evaluation.candidate.placeId), ["halal"]);
  assert.deepEqual(result.excluded.map(
    (item) => item.candidate.placeId), ["excluded"]);
});
