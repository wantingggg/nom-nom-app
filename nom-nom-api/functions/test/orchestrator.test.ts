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
import {toPublicRecommendationResponse}
  from "../src/recommendation/public-response.js";
import {GooglePlacesClient}
  from "../src/recommendation/retrieval/google-places-client.js";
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

test("cuisine explanations identify only supported evidence", async () => {
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    chatbot: {soft: {cuisineIds: ["japanese"]}},
  }, dependencies([
    place("structured", {primaryType: "japanese_restaurant"}),
    place("Ramen House", {primaryType: "restaurant"}),
    place("unsupported", {primaryType: "restaurant"}),
  ], {cuisinePreferences: ["chinese"]}));

  assert.equal(response.status, "ranked");
  if (response.status !== "ranked") return;
  const byId = new Map(response.mainResults.map(
    (item) => [item.evaluation.candidate.placeId, item],
  ));
  assert.equal(
    byId.get("structured")?.explanations.find(
      (item) => item.code === "cuisine_structured_match",
    )?.text,
    "Google lists the category \"japanese restaurant\", which supports " +
      "the Japanese preference.",
  );
  assert.match(
    byId.get("Ramen House")?.explanations.find(
      (item) => item.code === "cuisine_name_inference",
    )?.text ?? "",
    /approved Japanese keyword "ramen"/,
  );
  assert.equal(
    byId.get("unsupported")?.explanations.some(
      (item) => item.code === "cuisine_structured_match" ||
        item.code === "cuisine_name_inference",
    ),
    false,
  );
});

test("public response keeps compact original display evidence", async () => {
  const internal = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    directory: {budget: {kind: "up_to", amountMyr: 30}},
  }, dependencies([
    place("display", {
      formattedAddress: "1 Test Street",
      types: ["restaurant", "japanese_restaurant"],
      rating: 4.7,
      userRatingCount: 321,
      priceRange: {
        startPrice: {currencyCode: "MYR", units: 15},
        endPrice: {currencyCode: "MYR", units: 30},
      },
      currentOpeningHours: {openNow: true},
      photos: [{
        name: "places/display/photos/photo-1",
        authorAttributions: [{
          displayName: "Display Photographer",
          uri: "https://example.com/display-photographer",
        }],
      }],
    }),
  ], {cuisinePreferences: ["japanese"]}));
  const response = toPublicRecommendationResponse(internal);
  assert.doesNotThrow(() => JSON.stringify(response));
  assert.equal(response.mainResults.length, 1);
  const item = response.mainResults[0];
  assert.equal(item.restaurant.placeId, "display");
  assert.equal(item.restaurant.formattedAddress, "1 Test Street");
  assert.equal(item.restaurant.rating, 4.7);
  assert.equal(item.restaurant.userRatingCount, 321);
  assert.equal(item.restaurant.priceRange?.endPrice?.units, 30);
  assert.equal(item.restaurant.openingHours?.openNow, true);
  assert.equal(item.restaurant.photoName, "places/display/photos/photo-1");
  assert.deepEqual(item.restaurant.photoAttributions, [{
    displayName: "Display Photographer",
    uri: "https://example.com/display-photographer",
  }]);
  assert.equal(item.distanceKm, 0);
  assert.ok(item.cuisineEvidence.some((value) => value.score === 10));
  assert.ok(item.priceAssessments.some(
    (value) => value.classification === "likely_within_budget",
  ));
  assert.equal("evaluation" in item, false);
  assert.equal("criteria" in item, false);
  assert.equal("excluded" in response, false);
  assert.equal("ahp" in response, false);
  assert.equal("topsisCalculation" in response, false);
  assert.equal("diagnostics" in response, false);
});

test("public response preserves missing Google values as null", async () => {
  const internal = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
  }, dependencies([
    place("missing", {
      rating: undefined,
      userRatingCount: undefined,
    }),
  ]));
  const response = toPublicRecommendationResponse(internal);
  const item = response.mainResults[0];
  assert.equal(item.restaurant.rating, null);
  assert.equal(item.restaurant.userRatingCount, null);
  assert.equal(item.restaurant.priceRange, null);
  assert.equal(item.restaurant.priceLevel, null);
  assert.equal(item.restaurant.openingHours, null);
  assert.equal(item.restaurant.photoName, null);
  assert.deepEqual(item.restaurant.photoAttributions, []);
  assert.ok(item.caveats.includes("rating_unavailable"));
  assert.ok(item.caveats.includes("price_unavailable"));
  assert.equal("rankingValue" in item, false);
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

test("official outlet evidence is attached before CBF filtering", async () => {
  const base = dependencies([
    place("verified-outlet"),
    place("unknown-outlet"),
  ], {halalRequired: true});
  const response = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
  }, {
    ...base,
    now: () => new Date("2026-11-20T00:00:00.000Z"),
    halalVerificationRepository: {
      loadByPlaceIds: async () => new Map([["verified-outlet", {
        schemaVersion: 1,
        googlePlaceId: "verified-outlet",
        status: "active",
        matchStatus: "confirmed",
        authority: "JAKIM",
        certificateReference: "TEST-CERTIFICATE-REFERENCE",
        officialHolderName: "Verified Restaurant Sdn Bhd",
        officialPremiseName: "Verified Restaurant Test Outlet",
        officialPremiseAddress: "Unit TEST, Test Mall, Selangor",
        branchDescriptor: "Unit TEST, Test Mall",
        sourceUrl: "https://www.halal.gov.my/",
        evidenceReference: "test-evidence",
        reviewerId: "test-reviewer",
        sourceCheckedAt: "2026-11-19T00:00:00.000Z",
        certificationStatusCheck: "not_explicitly_shown",
        reviewerAttestation: {
          noKnownConflictingOfficialEvidence: true,
          reviewerId: "test-reviewer",
          sourceCheckedAt: "2026-11-19T00:00:00.000Z",
          attestedAt: "2026-11-19T01:00:00.000Z",
        },
        certificateValidThrough: "2028-04-30",
        nextReviewAt: "2027-02-17T00:00:00.000Z",
        placeIdLastConfirmedAt: "2026-11-19T00:00:00.000Z",
        verificationMethod: "manual_official_directory",
      }]]),
    },
  });

  assert.equal(response.status, "unranked");
  if (response.status !== "unranked") return;
  assert.deepEqual(response.mainResults.map(
    (item) => item.evaluation.candidate.placeId), ["verified-outlet"]);
  assert.equal(
    response.mainResults[0].evaluation.evidence.halalStatus,
    "officially_verified",
  );
  assert.ok(response.mainResults[0].explanations.some(
    (item) => item.code === "officially_verified_halal" &&
      !item.text.includes("2026-11-19") &&
      item.text.includes("status may have changed"),
  ));
  assert.deepEqual(response.excluded.map(
    (item) => item.candidate.placeId), ["unknown-outlet"]);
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

test("public no-result response has aggregate exclusions", async () => {
  const internal = await orchestrateRecommendation("user-1", {
    mode: "directory",
    origin,
    directory: {minimumRating: 5},
  }, dependencies([place("low", {rating: 4})]));
  const response = toPublicRecommendationResponse(internal);
  assert.equal(response.status, "no_eligible_candidates");
  assert.equal(response.mainResults.length, 0);
  assert.equal(response.alternatives.length, 0);
  assert.equal(response.counts.excluded, 1);
  assert.equal(
    response.exclusionReasons.rating_missing_or_below_minimum,
    1,
  );
  assert.equal("excluded" in response, false);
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
  const publicResponse = toPublicRecommendationResponse(response);
  assert.equal(publicResponse.status, "priority_conflict");
  assert.equal(publicResponse.error?.code, "priority_conflict");
  assert.equal("ahp" in publicResponse, false);
  assert.equal("matrix" in (publicResponse.error ?? {}), false);
});

test("retrieval deadline aborts fetch and prevents later calls", async () => {
  let calls = 0;
  let observedSignal: AbortSignal | undefined;
  const transport: PlacesTransport = {
    searchNearby: async (body, mask, signal) => {
      void body;
      void mask;
      calls += 1;
      observedSignal = signal;
      return new Promise((resolve, reject) => {
        void resolve;
        signal?.addEventListener("abort", () => {
          reject(new DOMException("Aborted", "AbortError"));
        }, {once: true});
      });
    },
    searchText: async () => ({places: []}),
  };
  await assert.rejects(
    orchestrateRecommendation("user-1", {
      mode: "ai",
      origin,
    }, {
      loadProfile: async () => ({exists: false, data: undefined}),
      placesTransport: transport,
      retrievalTimeoutMs: 5,
    }),
    (error: unknown) => error instanceof RecommendationRetrievalError &&
      error.kind === "timeout",
  );
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(observedSignal?.aborted, true);
  assert.equal(calls, 1);
});

test("Google Places client passes AbortSignal to fetch", async () => {
  let fetchSignal: AbortSignal | undefined;
  const client = new GooglePlacesClient("test-key", async (url, init) => {
    void url;
    fetchSignal = init.signal;
    return new Promise((resolve, reject) => {
      void resolve;
      init.signal?.addEventListener("abort", () => {
        reject(new DOMException("Aborted", "AbortError"));
      }, {once: true});
    });
  });
  const controller = new AbortController();
  const request = client.searchNearby({
    includedTypes: ["restaurant"],
    maxResultCount: 20,
    locationRestriction: {
      circle: {center: {latitude: 3, longitude: 101}, radius: 5000},
    },
    rankPreference: "DISTANCE",
  }, "places.id", controller.signal);
  controller.abort();
  await assert.rejects(request, (error: unknown) =>
    error instanceof DOMException && error.name === "AbortError");
  assert.equal(fetchSignal, controller.signal);
  assert.equal(fetchSignal?.aborted, true);
});

test("Google Places client retries one transient 5xx response", async () => {
  let calls = 0;
  const diagnostics: Array<{status?: number; willRetry: boolean}> = [];
  const client = new GooglePlacesClient("test-key", async () => {
    calls += 1;
    if (calls === 1) {
      return {ok: false, status: 503, text: async () => "unavailable"};
    }
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({places: [{id: "recovered"}]}),
    };
  }, {
    retryDelayMs: 0,
    onDiagnostic: (value) => diagnostics.push(value),
  });

  const result = await client.searchNearby({
    includedTypes: ["restaurant"],
    maxResultCount: 20,
    locationRestriction: {
      circle: {center: {latitude: 3, longitude: 101}, radius: 1000},
    },
    rankPreference: "DISTANCE",
  }, "places.id");

  assert.equal(calls, 2);
  assert.deepEqual(result.places, [{id: "recovered"}]);
  assert.deepEqual(diagnostics, [{
    kind: "upstream_http",
    method: "places:searchNearby",
    attempt: 1,
    status: 503,
    willRetry: true,
  }]);
});

test("Google Places does not retry permanent HTTP failures", async () => {
  for (const status of [400, 429]) {
    let calls = 0;
    const client = new GooglePlacesClient("test-key", async () => {
      calls += 1;
      return {ok: false, status, text: async () => "hidden upstream body"};
    }, {retryDelayMs: 0});

    await assert.rejects(client.searchNearby({
      includedTypes: ["restaurant"],
      maxResultCount: 20,
      locationRestriction: {
        circle: {center: {latitude: 3, longitude: 101}, radius: 1000},
      },
      rankPreference: "DISTANCE",
    }, "places.id"));
    assert.equal(calls, 1);
  }
});

test("Google Places client retries one network failure", async () => {
  let calls = 0;
  const client = new GooglePlacesClient("test-key", async () => {
    calls += 1;
    if (calls === 1) throw new TypeError("fetch failed");
    return {ok: true, status: 200, text: async () => "{}"};
  }, {retryDelayMs: 0});

  await client.searchNearby({
    includedTypes: ["restaurant"],
    maxResultCount: 20,
    locationRestriction: {
      circle: {center: {latitude: 3, longitude: 101}, radius: 1000},
    },
    rankPreference: "DISTANCE",
  }, "places.id");
  assert.equal(calls, 2);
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
