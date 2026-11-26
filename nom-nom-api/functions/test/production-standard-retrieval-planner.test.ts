/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  InterpretedPreferences,
} from "../src/standard-recommendation/contracts.js";
import {
  defaultRetrievalConfig,
  discoveryRadiusMeters,
  planRetrieval,
  textSearchMetroBiasRadiusMeters,
} from "../src/standard-recommendation/retrieval/planner.js";

/** Creates minimal interpreted preferences for retrieval planning. */
function preferences(
  overrides: Partial<InterpretedPreferences> = {},
): InterpretedPreferences {
  return {
    origin: {source: "gps", latitude: 3.0738, longitude: 101.6067},
    soft: {
      cuisineIds: null,
      budgetMyr: null,
      preferredDistanceKm: null,
    },
    hard: {
      cuisineRequirements: [],
      budgetRequirements: [],
      maximumDistanceKm: null,
      minimumRating: null,
      halalRequired: false,
      halalSources: [],
      openNowRequired: false,
      openNowSources: [],
    },
    ahpPriorities: [],
    ...overrides,
  };
}

test("saved distance expands coverage without becoming a hard limit", () => {
  const result = preferences({
    soft: {
      cuisineIds: null,
      budgetMyr: null,
      preferredDistanceKm: {value: 8, sources: ["profile"]},
    },
  });
  assert.equal(discoveryRadiusMeters(result), 8000);
  assert.equal(result.hard.maximumDistanceKm, null);
});

test("hard distance controls the discovery boundary", () => {
  const result = preferences({
    hard: {
      ...preferences().hard,
      maximumDistanceKm: {value: 3, sources: ["directory"]},
    },
  });
  assert.equal(discoveryRadiusMeters(result), 3000);
});

test("Directory uses one request and explicit request origin", () => {
  const strategies = planRetrieval({
    mode: "directory",
    preferences: preferences(),
  });
  assert.equal(strategies.length, 1);
  assert.equal(strategies[0].kind, "nearby");
  assert.deepEqual(
    strategies[0].nearbyBody?.locationRestriction.circle.center,
    {latitude: 3.0738, longitude: 101.6067},
  );
});

test("AI query uses bounded complementary text and nearby pools", () => {
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences(),
    searchQuery: "Japanese food near Sunway",
  });
  assert.deepEqual(
    strategies.map((strategy) => strategy.id),
    ["text-query", "nearby-distance", "nearby-popularity"],
  );
  assert.ok(strategies.length <= defaultRetrievalConfig.aiMaximumCalls);
});

test("text search covers the local metro when distance is not hard", () => {
  const strategies = planRetrieval({
    mode: "directory",
    preferences: preferences(),
    searchQuery: "Village Park Restaurant",
  });
  assert.equal(
    strategies[0].textBody?.locationBias.circle.radius,
    textSearchMetroBiasRadiusMeters,
  );
});

test("hard distance remains the text search boundary", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "directory",
    preferences: preferences({
      hard: {
        ...base.hard,
        maximumDistanceKm: {value: 2, sources: ["directory"]},
      },
    }),
    searchQuery: "Village Park Restaurant",
  });
  assert.equal(strategies[0].textBody?.locationBias.circle.radius, 2000);
});

test("Halal and cuisine are not combined into an accidental type AND", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "directory",
    preferences: preferences({
      hard: {
        ...base.hard,
        halalRequired: true,
        halalSources: ["profile"],
        cuisineRequirements: [{
          cuisineIds: ["japanese"],
          matchMode: "any",
          source: "directory",
        }],
      },
    }),
  });
  assert.deepEqual(
    strategies[0].nearbyBody?.includedTypes,
    ["halal_restaurant"],
  );
});

test("Text Search carries a mandatory Halal type restriction", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    searchQuery: "dinner",
    preferences: preferences({
      hard: {
        ...base.hard,
        halalRequired: true,
        halalSources: ["profile"],
      },
    }),
  });
  assert.equal(strategies[0].textBody?.includedType, "halal_restaurant");
  assert.equal(strategies[0].textBody?.strictTypeFiltering, true);
});
