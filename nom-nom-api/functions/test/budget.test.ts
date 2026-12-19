import assert from "node:assert/strict";
import test from "node:test";
import {
  budgetResultGroup,
  classifyBudgetEvidence,
} from "../src/recommendation/budget.js";

const myr = (units: number) => ({currencyCode: "MYR", units});

test("a valid upper bound within budget is likely within", () => {
  const evidence = classifyBudgetEvidence({
    priceRange: {endPrice: myr(30)},
  }, 30);

  assert.equal(evidence.classification, "likely_within_budget");
  assert.equal(budgetResultGroup(evidence, "strict"), "main");
});

test("an overlapping MYR range is a flexible-budget alternative", () => {
  const evidence = classifyBudgetEvidence({
    priceRange: {startPrice: myr(20), endPrice: myr(45)},
  }, 30);

  assert.equal(evidence.classification, "possibly_within_budget");
  assert.equal(budgetResultGroup(evidence, "flexible"), "alternative");
  assert.equal(budgetResultGroup(evidence, "strict"), "excluded");
});

test("a lower bound over budget is excluded", () => {
  const evidence = classifyBudgetEvidence({
    priceRange: {startPrice: myr(35), endPrice: myr(60)},
  }, 30);

  assert.equal(evidence.classification, "likely_over_budget");
  assert.equal(budgetResultGroup(evidence, "flexible"), "excluded");
});

test("price level stays low-confidence and does not invent MYR", () => {
  const evidence = classifyBudgetEvidence({
    priceLevel: "PRICE_LEVEL_INEXPENSIVE",
  }, 30);

  assert.equal(evidence.classification, "price_level_only");
  assert.equal(evidence.lowerMyr, null);
  assert.equal(evidence.upperMyr, null);
  assert.equal(evidence.confidence, "low");
  assert.equal(budgetResultGroup(evidence, "flexible"), "alternative");
});

test("unsupported currency is unknown instead of converted", () => {
  const evidence = classifyBudgetEvidence({
    priceRange: {
      startPrice: {currencyCode: "USD", units: 5},
      endPrice: {currencyCode: "USD", units: 10},
    },
  }, 30);

  assert.equal(evidence.classification, "price_unavailable");
  assert.equal(evidence.currencyCode, "USD");
});

test("missing pricing remains unknown", () => {
  const evidence = classifyBudgetEvidence({}, 30);
  assert.equal(evidence.classification, "price_unavailable");
  assert.equal(budgetResultGroup(evidence, "flexible"), "alternative");
});

// The app explains preferred budgets with the same boundaries; see
// "preferred budget" in recommendation_explanation_test.dart.
test("budget boundaries shared with the app's explanations", () => {
  const sgd = {currencyCode: "SGD", units: 5};
  for (const [startPrice, endPrice, expected] of [
    [myr(10), myr(20), "likely_within_budget"],
    [myr(20), myr(30), "likely_within_budget"],
    [null, myr(30), "likely_within_budget"],
    [myr(20), {...myr(30), nanos: 10_000_000}, "possibly_within_budget"],
    [myr(20), myr(40), "possibly_within_budget"],
    [myr(30), myr(40), "possibly_within_budget"],
    [myr(20), null, "possibly_within_budget"],
    [null, myr(40), "possibly_within_budget"],
    [myr(31), myr(50), "likely_over_budget"],
    [myr(40), null, "likely_over_budget"],
    [null, null, "price_unavailable"],
    [sgd, sgd, "price_unavailable"],
    [myr(5), sgd, "price_unavailable"],
    [null, {units: 9}, "price_unavailable"],
  ] as const) {
    assert.equal(classifyBudgetEvidence({
      priceRange: {startPrice, endPrice},
    }, 30).classification, expected, JSON.stringify([startPrice, endPrice]));
  }
});
