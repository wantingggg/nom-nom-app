/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  InterpretedPreferences,
} from "../src/recommendation/contracts.js";
import {
  defaultRetrievalConfig,
  discoveryRadiusMeters,
  planRetrieval,
  textSearchMetroBiasRadiusMeters,
} from "../src/recommendation/retrieval/planner.js";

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

test("AI query searches the named food before any broader pool", () => {
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences(),
    searchQuery: "Japanese food near Sunway",
  });
  assert.deepEqual(
    strategies.map((strategy) => strategy.id),
    ["text-food", "text-food-wider", "nearby-distance"],
  );
  assert.deepEqual(
    strategies.map((strategy) => strategy.onlyIfTooFew === true),
    [false, true, true],
  );
  assert.ok(strategies.length <= defaultRetrievalConfig.aiMaximumCalls);
});

test("chat cuisine adds a restricted cuisine Text Search", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      soft: {
        ...base.soft,
        cuisineIds: {
          value: ["japanese", "korean"],
          sources: ["chatbot"],
        },
      },
    }),
  });

  assert.deepEqual(strategies.map((value) => value.id), [
    "text-cuisine",
    "nearby-distance",
    "nearby-popularity",
  ]);
  assert.equal(
    strategies[0].textBody?.textQuery,
    "Japanese or Korean restaurants",
  );
  assert.equal(strategies[0].textBody?.locationBias, undefined);
  const rectangle = strategies[0].textBody?.locationRestriction?.rectangle;
  assert.ok(rectangle);
  assert.ok(rectangle.low.latitude < base.origin.latitude);
  assert.ok(rectangle.high.latitude > base.origin.latitude);
  assert.ok(rectangle.low.longitude < base.origin.longitude);
  assert.ok(rectangle.high.longitude > base.origin.longitude);
  assert.equal(strategies[0].localRadiusMeters, 5000);
  assert.equal(strategies.length, defaultRetrievalConfig.aiMaximumCalls);
});

test("named origin is included in the cuisine query", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      origin: {
        ...base.origin,
        source: "selected_area",
        label: "Sunway University",
      },
      soft: {
        ...base.soft,
        cuisineIds: {value: ["japanese"], sources: ["chatbot"]},
      },
    }),
  });
  assert.equal(
    strategies[0].textBody?.textQuery,
    "Japanese restaurants near Sunway University",
  );
});

test("hard distance controls cuisine Text Search rectangle and circle", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      soft: {
        ...base.soft,
        cuisineIds: {value: ["japanese"], sources: ["chatbot"]},
      },
      hard: {
        ...base.hard,
        maximumDistanceKm: {value: 2, sources: ["chatbot"]},
      },
    }),
  });
  assert.equal(strategies[0].localRadiusMeters, 2000);
  assert.equal(
    strategies[1].nearbyBody?.locationRestriction.circle.radius,
    2000,
  );
});

test("Profile-only cuisine keeps the existing typed Nearby discovery", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      soft: {
        ...base.soft,
        cuisineIds: {value: ["cafe_dessert"], sources: ["profile"]},
      },
    }),
  });

  assert.deepEqual(strategies.map((value) => value.id), [
    "nearby-distance",
    "nearby-popularity",
  ]);
});

test("text search covers the local metro when distance is not hard", () => {
  const strategies = planRetrieval({
    mode: "directory",
    preferences: preferences(),
    searchQuery: "Village Park Restaurant",
  });
  assert.equal(
    strategies[0].textBody?.locationBias?.circle.radius,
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
  assert.equal(strategies[0].textBody?.locationBias?.circle.radius, 2000);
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

test("mandatory Halal preserves one cuisine-focused Nearby strategy", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      soft: {
        ...base.soft,
        cuisineIds: {value: ["korean"], sources: ["chatbot"]},
      },
      hard: {
        ...base.hard,
        halalRequired: true,
        halalSources: ["profile"],
      },
    }),
  });
  assert.deepEqual(
    strategies[1].nearbyBody?.includedTypes,
    ["korean_restaurant", "korean_barbecue_restaurant"],
  );
  assert.deepEqual(
    strategies[2].nearbyBody?.includedTypes,
    ["halal_restaurant"],
  );
  assert.equal(
    strategies[0].textBody?.textQuery,
    "Halal Korean restaurants",
  );
  assert.equal(
    strategies[0].textBody?.includedType,
    "halal_restaurant",
  );
  assert.equal(strategies[0].textBody?.strictTypeFiltering, true);
  assert.ok(strategies[0].textBody?.locationRestriction?.rectangle);
  assert.equal(strategies[0].textBody?.locationBias, undefined);
  assert.equal(strategies.length, 3);
});

test("Halal Japanese query keeps the resolved location and call budget", () => {
  const base = preferences();
  const strategies = planRetrieval({
    mode: "ai",
    preferences: preferences({
      origin: {
        ...base.origin,
        source: "selected_area",
        label: "Sunway University",
      },
      soft: {
        ...base.soft,
        cuisineIds: {value: ["japanese"], sources: ["chatbot"]},
      },
      hard: {
        ...base.hard,
        halalRequired: true,
        halalSources: ["profile"],
      },
    }),
  });

  assert.equal(
    strategies[0].textBody?.textQuery,
    "Halal Japanese restaurants near Sunway University",
  );
  assert.equal(strategies[0].textBody?.includedType, "halal_restaurant");
  assert.equal(strategies[0].textBody?.strictTypeFiltering, true);
  assert.equal(strategies[0].localRadiusMeters, 5000);
  assert.deepEqual(strategies.map((value) => value.id), [
    "text-cuisine",
    "nearby-distance",
    "nearby-popularity",
  ]);
});
