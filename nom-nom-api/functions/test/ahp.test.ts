import assert from "node:assert/strict";
import test from "node:test";
import {ahpCriteria, calculateAhp} from "../src/recommendation/ahp.js";
import {
  AhpCriterion,
  AhpPriorityStatement,
} from "../src/recommendation/contracts.js";

type Pair = {criterion: AhpCriterion; otherCriterion: AhpCriterion};
const pairs: Pair[] = ahpCriteria.flatMap((criterion) => ahpCriteria
  .filter((otherCriterion) => otherCriterion !== criterion)
  .map((otherCriterion) => ({criterion, otherCriterion})));

/**
 * Solves one statement set; checks the 1-to-9 limit and CR of the result.
 * @param {AhpPriorityStatement[]} priorities Statements to solve.
 * @return {Record<AhpCriterion, number>} The resulting weights.
 */
function solved(
  priorities: AhpPriorityStatement[],
): Record<AhpCriterion, number> {
  const label = JSON.stringify(priorities);
  const result = calculateAhp(priorities);
  assert.equal(result.status, "dynamic", label);
  if (result.status !== "dynamic") throw new Error(label);
  assert.ok(Math.max(...result.matrix.flat()) <= 9 + 2e-9, label);
  assert.ok(Math.min(...result.matrix.flat()) >= 1 / 9 - 1e-10, label);
  assert.ok(result.consistencyRatio < 1e-9, label);
  assert.ok(Math.abs(result.weightVector.reduce((a, b) => a + b, 0) - 1) <
    1e-12, label);
  return result.weights;
}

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

test("each criterion can be the single most important one", () => {
  for (const criterion of ahpCriteria) {
    const weights = solved([{kind: "most_important", criteria: [criterion]}]);
    for (const other of ahpCriteria) {
      if (other === criterion) continue;
      assert.ok(weights[criterion] / weights[other] >= 2 - 1e-8);
    }
  }
});

test("every pairwise statement is solved at the requested strength", () => {
  let checked = 0;
  for (const pair of pairs) {
    const ratio = (priority: AhpPriorityStatement): number => {
      checked += 1;
      const weights = solved([priority]);
      return weights[pair.criterion] / weights[pair.otherCriterion];
    };
    assert.ok(ratio({kind: "more_important_than", ...pair}) >= 3 - 1e-8);
    assert.ok(ratio({kind: "much_more_important_than", ...pair}) >= 5 - 1e-8);
    for (let times = 1; times <= 9; times += 1) {
      assert.ok(Math.abs(ratio({
        kind: "times_as_important", ...pair, ratio: times,
      }) - times) < 1e-8);
    }
  }
  assert.equal(checked, 220);
});

test("one criterion can be placed above every other", () => {
  for (const criterion of ahpCriteria) {
    for (const [kind, minimum] of [
      ["more_important_than", 3], ["much_more_important_than", 5],
    ] as const) {
      const weights = solved(pairs.filter((pair) =>
        pair.criterion === criterion).map((pair) => ({kind, ...pair})));
      for (const other of ahpCriteria) {
        if (other === criterion) continue;
        assert.ok(weights[criterion] / weights[other] >= minimum - 1e-8);
      }
    }
  }
});

test("ratios beyond the 1-to-9 limit are still refused", () => {
  for (const ratio of [0.5, 9.000001, 9.1, 10]) {
    assert.equal(calculateAhp([{
      kind: "times_as_important", criterion: "distance",
      otherCriterion: "price", ratio,
    }]).status, "priority_conflict", String(ratio));
  }
  // Each step is allowed, but together distance would be 9.03 times rating.
  assert.equal(calculateAhp([
    {
      kind: "times_as_important", criterion: "distance",
      otherCriterion: "price", ratio: 3.01,
    },
    {
      kind: "times_as_important", criterion: "price",
      otherCriterion: "rating", ratio: 3,
    },
  ]).status, "priority_conflict");
});
