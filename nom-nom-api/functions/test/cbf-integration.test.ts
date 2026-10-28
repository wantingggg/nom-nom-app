/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  RecommendationRequest,
  RestaurantCandidate,
} from "../src/recommendation/contracts.js";
import {integrateCbfEligibility}
  from "../src/recommendation/cbf-integration.js";
import {RecommendationRetrievalResult}
  from "../src/recommendation/retrieval/contracts.js";

const origin = {source: "gps" as const, latitude: 3, longitude: 101};

/** Creates a valid normalized Places candidate. */
function candidate(
  placeId: string,
  overrides: Partial<RestaurantCandidate> = {},
): RestaurantCandidate {
  return {
    placeId,
    name: `Restaurant ${placeId}`,
    latitude: 3,
    longitude: 101,
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.5,
    userRatingCount: 100,
    ...overrides,
  };
}

/** Creates Phase 2 retrieval output for CBF integration tests. */
function retrieval(
  candidates: RestaurantCandidate[],
): RecommendationRetrievalResult {
  return {
    origin,
    radiusMeters: 5000,
    candidates,
    callsUsed: 1,
    maximumCalls: 1,
    targetReached: false,
    calls: [{
      strategyId: "nearby-distance",
      kind: "nearby",
      page: 1,
      received: candidates.length,
      uniqueAdded: candidates.length,
    }],
    coverage: {
      requestedRadiusMeters: 5000,
      appliedRadiusMeters: 5000,
      googleNearbyRadiusCapMeters: 50000,
      radiusWasCapped: false,
    },
    limitations: [],
  };
}

/** Runs the integrated CBF using optional raw preference inputs. */
function run(
  candidates: RestaurantCandidate[],
  request: Partial<Omit<RecommendationRequest, "candidates">> = {},
) {
  return integrateCbfEligibility({origin, ...request}, retrieval(candidates));
}

test("saved soft preferences do not override mandatory profile Halal", () => {
  const result = run([candidate("unknown-halal", {
    types: ["korean_restaurant"],
  })], {
    profile: {
      cuisineIds: ["japanese"],
      budgetMyr: 20,
      preferredDistanceKm: 1,
      halalRequired: true,
    },
    directory: {halalRequired: false},
  });

  assert.equal(result.counts.excluded, 1);
  assert.equal(result.counts.exclusions.halal_evidence_missing, 1);
  assert.deepEqual(
    result.interpretedPreferences.hard.halalSources,
    ["profile"],
  );
});

test("a hard maximum distance is inclusive at the exact boundary", () => {
  const item = candidate("boundary", {latitude: 3.01});
  const measured = run([item]).mainResults[0].evidence.distanceKm;
  assert.notEqual(measured, null);

  const result = run([item], {
    directory: {
      distance: {kind: "within", maxKm: measured as number},
    },
  });
  assert.equal(result.mainResults.length, 1);
  assert.equal(result.counts.exclusions.distance_exceeded, undefined);
});

test("missing rating fails only when a hard minimum is active", () => {
  const item = candidate("unrated", {rating: null});
  assert.equal(run([item]).mainResults.length, 1);
  const filtered = run([item], {directory: {minimumRating: 4}});
  assert.equal(filtered.excluded.length, 1);
  assert.equal(
    filtered.counts.exclusions.rating_missing_or_below_minimum,
    1,
  );
});

test("flexible budget keeps overlap as a labelled alternative", () => {
  const result = run([candidate("overlap", {
    priceRange: {
      startPrice: {currencyCode: "MYR", units: 20},
      endPrice: {currencyCode: "MYR", units: 40},
    },
  })], {
    directory: {budget: {kind: "up_to", amountMyr: 30}},
  });
  assert.equal(result.alternatives.length, 1);
  assert.equal(
    result.alternatives[0].evidence.budget[0].evidence.classification,
    "possibly_within_budget",
  );
});

test("strict budget requires valid supporting MYR upper-bound evidence", () => {
  const result = run([
    candidate("supported", {
      priceRange: {endPrice: {currencyCode: "MYR", units: 30}},
    }),
    candidate("level-only", {priceLevel: "PRICE_LEVEL_INEXPENSIVE"}),
  ], {
    chatbot: {hard: {budget: {amountMyr: 30, mode: "strict"}}},
  });
  assert.deepEqual(
    result.mainResults.map((item) => item.candidate.placeId),
    ["supported"],
  );
  assert.deepEqual(
    result.excluded.map((item) => item.candidate.placeId),
    ["level-only"],
  );
});

test("strict budget cannot be weakened by a flexible budget", () => {
  const result = run([candidate("uncertain")], {
    directory: {budget: {kind: "up_to", amountMyr: 30}},
    chatbot: {hard: {budget: {amountMyr: 50, mode: "strict"}}},
  });
  assert.equal(result.alternatives.length, 0);
  assert.equal(result.counts.exclusions.budget_not_supported, 1);
  assert.equal(result.excluded[0].evidence.budget.length, 2);
});

test("missing opening evidence fails an explicit open-now requirement", () => {
  const result = run([candidate("unknown-hours")], {
    chatbot: {hard: {openNowRequired: true}},
  });
  assert.equal(result.counts.exclusions.opening_status_unknown, 1);
  assert.equal(result.excluded[0].evidence.openingStatus, "unknown");
});

test("closed-now evidence is distinct from unknown opening evidence", () => {
  const result = run([candidate("closed-now", {
    openingHours: {openNow: false},
  })], {
    directory: {openNowRequired: true},
  });
  assert.equal(result.counts.exclusions.not_open_now, 1);
  assert.equal(result.excluded[0].evidence.openingStatus, "closed_now");
});

test("multi-cuisine restaurant satisfies Directory OR cuisine matching", () => {
  const result = run([candidate("fusion", {
    primaryType: "japanese_restaurant",
    types: ["japanese_restaurant", "korean_restaurant", "restaurant"],
  })], {
    directory: {cuisineIds: ["thai", "korean"]},
  });
  assert.equal(result.mainResults.length, 1);
  assert.equal(result.mainResults[0].evidence.cuisine[1].score, 10);
});

test("origin mismatch is rejected instead of recalculating silently", () => {
  const result = retrieval([candidate("place")]);
  result.origin = {...origin, longitude: 102};
  assert.throws(
    () => integrateCbfEligibility({origin}, result),
    /same origin/,
  );
});
