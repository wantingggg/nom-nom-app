import assert from "node:assert/strict";
import test from "node:test";
import {
  matchCuisineEvidence,
  matchesCuisineRequirement,
} from "../src/recommendation/cuisine.js";

test("mapped Google cuisine subtypes receive a structured score of 10", () => {
  const evidence = matchCuisineEvidence({
    placeId: "ramen-1",
    name: "Noodle House",
    types: ["restaurant", "ramen_restaurant"],
  }, "japanese");

  assert.deepEqual(evidence, {
    cuisineId: "japanese",
    score: 10,
    kind: "structured_type",
    matchedValue: "ramen_restaurant",
  });
});

test("specific structured cuisine mismatch blocks name inference", () => {
  const evidence = matchCuisineEvidence({
    placeId: "mismatch-1",
    name: "Sushi Thai Kitchen",
    types: ["thai_restaurant", "restaurant"],
  }, "japanese");

  assert.equal(evidence.score, 0);
  assert.equal(evidence.kind, "none");
});

test("high-specificity name evidence scores 8 with generic types", () => {
  const evidence = matchCuisineEvidence({
    placeId: "name-1",
    name: "Hokkaido Ramen House",
    types: ["restaurant", "food"],
  }, "japanese");

  assert.equal(evidence.score, 8);
  assert.equal(evidence.kind, "name_keyword");
  assert.equal(evidence.matchedValue, "ramen");
});

test("ambiguous restaurant names do not satisfy cuisine filters", () => {
  const evidence = matchCuisineEvidence({
    placeId: "ambiguous-1",
    name: "Happy Family Kitchen",
    types: ["restaurant"],
  }, "chinese");

  assert.equal(evidence.score, 0);
});

test("multiple Directory cuisines use OR while explicit all uses AND", () => {
  const candidate = {
    placeId: "fusion-1",
    name: "Restaurant",
    types: ["japanese_restaurant"],
  };

  assert.equal(matchesCuisineRequirement(
    candidate,
    ["japanese", "korean"],
    "any",
  ), true);
  assert.equal(matchesCuisineRequirement(
    candidate,
    ["japanese", "korean"],
    "all",
  ), false);
});
