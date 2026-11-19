/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  RecommendationRequest,
  RestaurantCandidate,
} from "../src/recommendation/contracts.js";
import {
  buildRecommendationFoundation,
} from "../src/recommendation/foundation.js";

const origin = {source: "gps" as const, latitude: 3, longitude: 101};

/** Creates a valid candidate that individual tests can override. */
function candidate(
  overrides: Partial<RestaurantCandidate> = {},
): RestaurantCandidate {
  return {
    placeId: "place-1",
    name: "Restaurant",
    latitude: 3,
    longitude: 101,
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.3,
    userRatingCount: 100,
    ...overrides,
  };
}

/** Evaluates one candidate using optional request preferences. */
function run(
  inputCandidate: RestaurantCandidate,
  overrides: Partial<RecommendationRequest> = {},
) {
  return buildRecommendationFoundation({
    origin,
    candidates: [inputCandidate],
    ...overrides,
  });
}

test("base validation rejects missing identity and coordinates", () => {
  const result = run(candidate({
    placeId: null,
    latitude: null,
    longitude: null,
  }));

  assert.deepEqual(result.excluded[0].exclusionCodes, [
    "missing_place_id",
    "missing_coordinates",
  ]);
  assert.deepEqual(result.excluded[0].evidence.missingFields, [
    "coordinates",
    "price",
    "opening_hours",
  ]);
});

test("closed and non-food candidates are excluded", () => {
  const result = run(candidate({
    types: ["clothing_store"],
    businessStatus: "CLOSED_TEMPORARILY",
  }));

  assert.deepEqual(result.excluded[0].exclusionCodes, [
    "unsupported_food_service_type",
    "business_closed",
  ]);
});

test("missing rating is eligible without a hard minimum", () => {
  const result = run(candidate({rating: null}));

  assert.equal(result.mainResults.length, 1);
  assert.equal(result.mainResults[0].evidence.rating, null);
  assert.ok(result.mainResults[0].evidence.missingFields.includes("rating"));
});

test("missing rating fails an active Directory minimum", () => {
  const result = run(candidate({rating: null}), {
    directory: {minimumRating: 4},
  });

  assert.ok(result.excluded[0].exclusionCodes.includes(
    "rating_missing_or_below_minimum",
  ));
});

test("saved Halal ON excludes unknown status and preserves source", () => {
  const result = run(candidate(), {
    profile: {halalRequired: true},
  });

  assert.deepEqual(
    result.interpretedPreferences.hard.halalSources,
    ["profile"],
  );
  assert.ok(result.excluded[0].exclusionCodes.includes(
    "halal_evidence_missing",
  ));
  assert.equal(result.excluded[0].evidence.halalStatus, "halal_unknown");
});

test("Google-listed Halal satisfies mandatory general Halal filtering", () => {
  const result = run(candidate({types: ["restaurant", "halal_restaurant"]}), {
    profile: {halalRequired: true},
  });

  assert.equal(result.mainResults.length, 1);
  assert.equal(
    result.mainResults[0].evidence.halalStatus,
    "google_listed_halal",
  );
});

test("Halal query wording never replaces Google type evidence", () => {
  const result = run(candidate({
    name: "Halal Japanese Restaurant",
    types: ["restaurant", "japanese_restaurant"],
  }), {
    profile: {halalRequired: true},
  });

  assert.equal(result.mainResults.length, 0);
  assert.equal(result.excluded[0].evidence.halalStatus, "halal_unknown");
  assert.ok(result.excluded[0].exclusionCodes.includes(
    "halal_evidence_missing",
  ));
});

test("saved soft preferences never exclude a candidate", () => {
  const result = run(candidate({
    types: ["korean_restaurant"],
    latitude: 4,
    rating: null,
  }), {
    profile: {
      cuisineIds: ["japanese"],
      budgetMyr: 10,
      preferredDistanceKm: 1,
    },
  });

  assert.equal(result.mainResults.length, 1);
});

test("flexible budget separates supported and uncertain candidates", () => {
  const request: RecommendationRequest = {
    origin,
    directory: {budget: {kind: "up_to", amountMyr: 30}},
    candidates: [
      candidate({
        placeId: "within",
        priceRange: {endPrice: {currencyCode: "MYR", units: 30}},
      }),
      candidate({placeId: "unknown"}),
      candidate({
        placeId: "over",
        priceRange: {startPrice: {currencyCode: "MYR", units: 40}},
      }),
    ],
  };

  const result = buildRecommendationFoundation(request);
  assert.deepEqual(result.mainResults.map((item) => item.candidate.placeId), [
    "within",
  ]);
  assert.deepEqual(result.alternatives.map((item) => item.candidate.placeId), [
    "unknown",
  ]);
  assert.deepEqual(result.excluded.map((item) => item.candidate.placeId), [
    "over",
  ]);
});

test("flexible Directory budget cannot weaken strict chatbot budget", () => {
  const result = run(candidate({priceLevel: "PRICE_LEVEL_INEXPENSIVE"}), {
    directory: {budget: {kind: "up_to", amountMyr: 30}},
    chatbot: {
      hard: {budget: {amountMyr: 50, mode: "strict"}},
    },
  });

  assert.equal(result.alternatives.length, 0);
  assert.ok(result.excluded[0].exclusionCodes.includes(
    "budget_not_supported",
  ));
  assert.deepEqual(
    result.interpretedPreferences.hard.budgetRequirements,
    [
      {amountMyr: 30, mode: "flexible", source: "directory"},
      {amountMyr: 50, mode: "strict", source: "chatbot"},
    ],
  );
});

test("hard distance uses exact distance from the explicit origin", () => {
  const result = run(candidate({latitude: 3.1, longitude: 101}), {
    directory: {distance: {kind: "within", maxKm: 5}},
  });

  const measuredDistance = result.excluded[0].evidence.distanceKm;
  assert.notEqual(measuredDistance, null);
  assert.ok((measuredDistance ?? 0) > 5);
  assert.ok(result.excluded[0].exclusionCodes.includes("distance_exceeded"));
});
