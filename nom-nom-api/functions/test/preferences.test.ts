/* eslint-disable valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  RecommendationRequest,
} from "../src/recommendation/contracts.js";
import {interpretPreferences} from "../src/recommendation/preferences.js";

/** Creates a minimal recommendation request for preference tests. */
function request(
  overrides: Partial<RecommendationRequest> = {},
): RecommendationRequest {
  return {
    origin: {source: "gps", latitude: 3.0738, longitude: 101.6067},
    candidates: [],
    ...overrides,
  };
}

test("saved cuisine, budget, and distance stay soft", () => {
  const result = interpretPreferences(request({
    profile: {
      cuisineIds: ["japanese"],
      budgetMyr: 30,
      preferredDistanceKm: 4,
    },
  }));

  assert.deepEqual(result.soft.cuisineIds, {
    value: ["japanese"],
    sources: ["profile"],
  });
  assert.deepEqual(result.soft.budgetMyr, {
    value: 30,
    sources: ["profile"],
  });
  assert.deepEqual(result.soft.preferredDistanceKm, {
    value: 4,
    sources: ["profile"],
  });
  assert.equal(result.hard.cuisineRequirements.length, 0);
  assert.deepEqual(result.hard.budgetRequirements, []);
  assert.equal(result.hard.maximumDistanceKm, null);
});

test("profile Halal remains mandatory and preserves its source", () => {
  const result = interpretPreferences(request({
    profile: {halalRequired: true},
    directory: {halalRequired: false},
  }));

  assert.equal(result.hard.halalRequired, true);
  assert.deepEqual(result.hard.halalSources, ["profile"]);
});

test("Directory Any Price and Any Distance add no hard constraints", () => {
  const result = interpretPreferences(request({
    directory: {
      budget: {kind: "any"},
      distance: {kind: "any"},
    },
  }));

  assert.deepEqual(result.hard.budgetRequirements, []);
  assert.equal(result.hard.maximumDistanceKm, null);
});

test("Directory selections become hard constraints", () => {
  const result = interpretPreferences(request({
    directory: {
      cuisineIds: ["japanese", "korean"],
      budget: {kind: "up_to", amountMyr: 30},
      distance: {kind: "within", maxKm: 3},
      minimumRating: 4.2,
      halalRequired: true,
    },
  }));

  assert.deepEqual(result.hard.cuisineRequirements, [{
    cuisineIds: ["japanese", "korean"],
    matchMode: "any",
    source: "directory",
  }]);
  assert.deepEqual(result.hard.budgetRequirements, [{
    amountMyr: 30,
    mode: "flexible",
    source: "directory",
  }]);
  assert.deepEqual(result.hard.maximumDistanceKm, {
    value: 3,
    sources: ["directory"],
  });
  assert.deepEqual(result.hard.minimumRating, {
    value: 4.2,
    sources: ["directory"],
  });
  assert.deepEqual(result.hard.halalSources, ["directory"]);
});

test("chatbot soft, hard, and AHP statements remain distinct", () => {
  const result = interpretPreferences(request({
    profile: {halalRequired: true},
    directory: {halalRequired: true},
    chatbot: {
      soft: {cuisineIds: ["japanese"]},
      hard: {
        cuisine: {cuisineIds: ["korean"], matchMode: "all"},
        halalRequired: true,
      },
      ahpPriorities: [{kind: "most_important", criteria: ["distance"]}],
    },
  }));

  assert.deepEqual(result.soft.cuisineIds?.value, ["japanese"]);
  assert.deepEqual(result.hard.cuisineRequirements, [{
    cuisineIds: ["korean"],
    matchMode: "all",
    source: "chatbot",
  }]);
  assert.deepEqual(result.hard.halalSources, [
    "profile",
    "directory",
    "chatbot",
  ]);
  assert.deepEqual(result.ahpPriorities, [
    {kind: "most_important", criteria: ["distance"]},
  ]);
});

test("Profile Chinese plus chat Japanese uses Japanese", () => {
  const result = interpretPreferences(request({
    profile: {
      cuisineIds: ["chinese"],
      halalRequired: true,
    },
    chatbot: {soft: {cuisineIds: ["japanese"]}},
  }));

  assert.deepEqual(result.soft.cuisineIds, {
    value: ["japanese"],
    sources: ["chatbot"],
  });
  assert.equal(result.hard.halalRequired, true);
  assert.deepEqual(result.hard.halalSources, ["profile"]);
});

test("Profile Cafe plus chat Korean uses Korean", () => {
  const result = interpretPreferences(request({
    profile: {cuisineIds: ["cafe_dessert"]},
    chatbot: {soft: {cuisineIds: ["korean"]}},
  }));

  assert.deepEqual(result.soft.cuisineIds, {
    value: ["korean"],
    sources: ["chatbot"],
  });
});

test("multiple explicit chatbot cuisines preserve OR choices", () => {
  const result = interpretPreferences(request({
    profile: {cuisineIds: ["chinese"]},
    chatbot: {soft: {cuisineIds: ["japanese", "korean"]}},
  }));

  assert.deepEqual(result.soft.cuisineIds?.value, ["japanese", "korean"]);
});

test("hard chatbot cuisine suppresses Profile cuisine ranking", () => {
  const result = interpretPreferences(request({
    profile: {cuisineIds: ["cafe_dessert"]},
    chatbot: {
      hard: {cuisine: {cuisineIds: ["japanese"], matchMode: "any"}},
    },
  }));

  assert.equal(result.soft.cuisineIds, null);
  assert.deepEqual(result.hard.cuisineRequirements, [{
    cuisineIds: ["japanese"],
    matchMode: "any",
    source: "chatbot",
  }]);
});

test("invalid origin is rejected without fallback", () => {
  assert.throws(
    () => interpretPreferences(request({
      origin: {source: "selected_area", latitude: 95, longitude: 101},
    })),
    /valid explicit search origin/,
  );
});
