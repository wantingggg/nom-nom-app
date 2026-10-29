/* eslint-disable valid-jsdoc, require-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  RecommendationProfileError,
  RecommendationRetrievalError,
  RecommendationValidationError,
  orchestrateRecommendation,
  validateRecommendationCallableRequest,
} from "../src/recommendation/orchestrator.js";
import {
  GooglePlacesPage,
  PlacesTransport,
} from "../src/recommendation/retrieval/contracts.js";

const origin = {
  source: "gps" as const,
  latitude: 3,
  longitude: 101,
};

function place(
  id: string,
  overrides: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    id,
    displayName: {text: id},
    formattedAddress: `${id} address`,
    location: {latitude: 3, longitude: 101},
    primaryType: "restaurant",
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.5,
    userRatingCount: 100,
    ...overrides,
  };
}

class MockPlacesTransport implements PlacesTransport {
  constructor(
    private readonly nearby: GooglePlacesPage,
    private readonly text: GooglePlacesPage = {},
  ) {}

  async searchNearby(): Promise<GooglePlacesPage> {
    return this.nearby;
  }

  async searchText(): Promise<GooglePlacesPage> {
    return this.text;
  }
}

function dependencies(
  places: unknown[],
  profile: Record<string, unknown> = {},
) {
  return {
    loadProfile: async () => ({exists: true, data: profile}),
    placesTransport: new MockPlacesTransport({places}),
  };
}

test("orchestrator runs Profile, retrieval, CBF, AHP, and TOPSIS", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    directory: {budget: {kind: "up_to", amountMyr: 30}},
  }, dependencies([
    place("supported", {
      types: ["restaurant", "halal_restaurant", "japanese_restaurant"],
      priceRange: {
        endPrice: {currencyCode: "MYR", units: 30},
      },
    }),
    place("unknown-price", {
      types: ["restaurant", "halal_restaurant", "japanese_restaurant"],
      rating: 5,
      userRatingCount: 1000,
    }),
  ], {
    cuisinePreferences: ["japanese"],
    budgetPerPerson: 40,
    preferredDistanceKm: 3,
    halalRequired: true,
  }));

  assert.equal(response.status, "ranked");
  if (response.status !== "ranked") return;
  assert.equal(response.mainResults.length, 1);
  assert.equal(response.alternatives.length, 1);
  assert.equal(
    response.mainResults[0].evaluation.candidate.placeId,
    "supported",
  );
  const unknown = response.alternatives[0];
  assert.equal(unknown.criteria.price.originalValue, null);
  assert.equal(unknown.criteria.price.rankingValue, 0.5);
  assert.equal(unknown.criteria.price.missing, true);
  assert.equal(unknown.criteria.price.imputed, false);
  assert.equal(
    unknown.evaluation.evidence.budget[0].evidence.classification,
    "price_unavailable",
  );
  assert.ok(unknown.explanations.some(
    (item) => item.code === "budget_unavailable",
  ));
  assert.equal(response.ahp.status, "default");
  assert.equal(response.diagnostics.retrieval.callsUsed, 1);
  assert.equal(response.diagnostics.cbf.eligible, 2);
});

test("mandatory saved Halal cannot be disabled by the request", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    directory: {halalRequired: false},
  }, dependencies([
    place("google-halal", {types: ["restaurant", "halal_restaurant"]}),
    place("unknown-halal"),
  ], {halalRequired: true}));

  assert.equal(response.status, "unranked");
  if (response.status !== "unranked") return;
  assert.deepEqual(response.mainResults.map(
    (item) => item.evaluation.candidate.placeId), ["google-halal"]);
  assert.deepEqual(response.excluded.map(
    (item) => item.candidate.placeId), ["unknown-halal"]);
  assert.deepEqual(
    response.mainResults[0].evaluation.evidence.halalStatus,
    "google_listed_halal",
  );
});

test("identical candidates are explicitly unranked", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
  }, dependencies([place("b"), place("a")]));

  assert.equal(response.status, "unranked");
  if (response.status !== "unranked") return;
  assert.equal(response.topsisCalculation, null);
  assert.equal(response.diagnostics.ranking.noActiveCriteria, true);
  assert.deepEqual(response.mainResults.map(
    (item) => item.evaluation.candidate.placeId), ["a", "b"]);
  assert.ok(response.mainResults.every((item) => item.topsisRank === null));
});

test("TOPSIS ties share a rank with stable Place ID ordering", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
  }, dependencies([
    place("b", {rating: 5}),
    place("a", {rating: 5}),
    place("c", {rating: 4}),
  ]));

  assert.equal(response.status, "ranked");
  if (response.status !== "ranked") return;
  assert.notEqual(response.topsisCalculation, null);
  assert.deepEqual(response.mainResults.slice(0, 2).map(
    (item) => item.evaluation.candidate.placeId), ["a", "b"]);
  assert.equal(response.mainResults[0].topsisRank, 1);
  assert.equal(response.mainResults[1].topsisRank, 1);
});

test("no eligible candidates is distinct from retrieval failure", async () => {
  const empty = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    directory: {minimumRating: 5},
  }, dependencies([place("low", {rating: 4})]));
  assert.equal(empty.status, "no_eligible_candidates");
  if (empty.status === "no_eligible_candidates") {
    assert.equal(empty.diagnostics.cbf.excluded, 1);
  }

  const failingTransport: PlacesTransport = {
    searchNearby: async () => {
      throw new Error("Google Places failed (429)");
    },
    searchText: async () => {
      throw new Error("Google Places failed (429)");
    },
  };
  await assert.rejects(
    orchestrateRecommendation("user-1", {
      mode: "directory",
      origin,
    }, {
      loadProfile: async () => ({exists: false, data: undefined}),
      placesTransport: failingTransport,
    }),
    (error: unknown) => error instanceof RecommendationRetrievalError &&
      error.kind === "rate_limited",
  );
});

test("conflicting AHP priorities return a structured response", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    chatbot: {ahpPriorities: [
      {
        kind: "times_as_important",
        criterion: "price",
        otherCriterion: "distance",
        ratio: 3,
      },
      {
        kind: "times_as_important",
        criterion: "distance",
        otherCriterion: "price",
        ratio: 3,
      },
    ]},
  }, dependencies([place("a"), place("b", {rating: 4})]));

  assert.equal(response.status, "priority_conflict");
  if (response.status === "priority_conflict") {
    assert.equal(response.error.code, "priority_conflict");
  }
});

test("runtime validation rejects client profile and unsupported enums", () => {
  assert.throws(() => validateRecommendationCallableRequest({
    mode: "directory",
    origin,
    profile: {halalRequired: false},
  }), RecommendationValidationError);
  assert.throws(() => validateRecommendationCallableRequest({
    mode: "unknown",
    origin,
  }), RecommendationValidationError);
});

test("malformed saved preferences fail without defaults", async () => {
  await assert.rejects(
    orchestrateRecommendation("user-1", {
      mode: "directory",
      origin,
    }, dependencies([], {halalRequired: "yes"})),
    RecommendationProfileError,
  );
});
