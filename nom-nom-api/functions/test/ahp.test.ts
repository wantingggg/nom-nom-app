import assert from "node:assert/strict";
import test from "node:test";
import {calculateAhp} from "../src/recommendation/ahp.js";

test("default matrix produces Chapter 3 weights and an acceptable CR", () => {
  const result = calculateAhp();
  assert.equal(result.status, "default");
  if (result.status !== "default") return;
  assert.ok(Math.abs(result.weights.cuisine_match - 0.4382273) < 1e-6);
  assert.ok(Math.abs(result.weights.distance - 0.2590870) < 1e-6);
  assert.ok(Math.abs(result.weights.price - 0.1559864) < 1e-6);
  assert.ok(Math.abs(result.weights.rating - 0.0932595) < 1e-6);
  assert.ok(Math.abs(result.weights.popularity - 0.0534398) < 1e-6);
  assert.ok(result.consistencyRatio <= 0.10);
});

test("no explicit priority always preserves the original matrix", () => {
  const first = calculateAhp([]);
  const second = calculateAhp([]);
  assert.equal(first.status, "default");
  assert.deepEqual(first, second);
});

test("most-important adjustment guarantees the criterion is highest", () => {
  const result = calculateAhp([{
    kind: "most_important",
    criteria: ["popularity"],
  }]);
  assert.equal(result.status, "dynamic");
  if (result.status !== "dynamic") return;
  const others = Object.entries(result.weights)
    .filter(([criterion]) => criterion !== "popularity")
    .map(([, value]) => value);
  assert.ok(others.every((value) =>
    result.weights.popularity + 1e-9 >= 2 * value));
  assert.ok(result.consistencyRatio <= 0.10);
});

test("exact and equal importance relationships are preserved", () => {
  const result = calculateAhp([
    {
      kind: "times_as_important",
      criterion: "price",
      otherCriterion: "rating",
      ratio: 3,
    },
    {
      kind: "equally_important",
      criteria: ["distance", "cuisine_match"],
    },
  ]);
  assert.equal(result.status, "dynamic");
  if (result.status !== "dynamic") return;
  assert.ok(Math.abs(result.weights.price / result.weights.rating - 3) < 1e-9);
  assert.ok(Math.abs(result.weights.distance -
    result.weights.cuisine_match) < 1e-9);
});

test("contradictory priorities return a structured conflict", () => {
  const result = calculateAhp([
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
  ]);
  assert.equal(result.status, "priority_conflict");
});
