import {strict as assert} from "node:assert";
import {test} from "node:test";
import {validateGroupPreferences} from "../src/group-dining/contract.js";

test("validates group preferences without profile data", () => {
  const prefs = {cuisineIds: ["japanese"], budgetPerPerson: 40,
    preferredDistanceKm: 5, halalRequired: true};
  assert.deepEqual(validateGroupPreferences(prefs), prefs);
  for (const bad of [
    {...prefs, cuisineIds: []}, {...prefs, cuisineIds: ["unknown"]},
    {...prefs, budgetPerPerson: 0}, {...prefs, preferredDistanceKm: NaN},
    {...prefs, halalRequired: "yes"}, {...prefs, diningPurpose: "lunch"},
  ]) assert.throws(() => validateGroupPreferences(bad));
});
