/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {aggregateGroupPreferences} from "../src/group-dining/aggregation.js";

const location = {latitude: 3.1, longitude: 101.6, label: "Area"};
const member = (cuisineIds: string[], budgetPerPerson: number,
  preferredDistanceKm: number, halalRequired = false) =>
  ({cuisineIds, budgetPerPerson, preferredDistanceKm, halalRequired});

test("group aggregation uses unweighted union, medians and halal OR", () => {
  const result = aggregateGroupPreferences(location, [
    member(["japanese"], 20, 3), member(["japanese", "korean"], 60, 9, true),
  ]);
  assert.deepEqual(new Set(result.cuisineIds), new Set(["japanese", "korean"]));
  assert.equal(result.budgetMedianMyr, 40);
  assert.equal(result.preferredDistanceMedianKm, 6);
  assert.equal(result.halalRequired, true);
  assert.deepEqual(result.sharedLocation, location);
  assert.equal(result.participantWeight, "equal");
});

test("group aggregation rejects missing and out-of-range inputs", () => {
  assert.throws(() => aggregateGroupPreferences(location, []));
  assert.throws(() => aggregateGroupPreferences(location, [member(["japanese"], 10001, 1)]));
  assert.throws(() => aggregateGroupPreferences(location, [member(["japanese"], 10, 501)]));
  assert.throws(() => aggregateGroupPreferences(location, [member([], 10, 2)]));
});
