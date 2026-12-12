/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {assessCurrentGroupFit} from "../src/group-dining/current-fit.js";
import {GroupAggregationContract} from "../src/group-dining/contract.js";
import {CurrentGroupPlace} from "../src/group-dining/current-places.js";

// Synthetic places and preferences only.
const preferences: GroupAggregationContract = {
  sharedLocation: {latitude: 3, longitude: 101},
  cuisineIds: ["japanese", "korean"],
  budgetMedianMyr: 30,
  preferredDistanceMedianKm: 3,
  halalRequired: false,
  participantWeight: "equal",
};

const myr = (units: number) => ({currencyCode: "MYR", units: String(units), nanos: 0});

function place(overrides: Partial<CurrentGroupPlace> = {}): CurrentGroupPlace {
  return {placeId: "synthetic-place", name: "Synthetic Place", address: null,
    latitude: 3.01, longitude: 101, types: ["japanese_restaurant", "restaurant"], rating: 4.2,
    priceRange: {startPrice: myr(10), endPrice: myr(20)}, googleMapsUri: null, photos: [],
    halalStatus: "halal_unknown", ...overrides};
}

test("a structured cuisine, fitting price and nearby place fits on every criterion", () => {
  assert.deepEqual(assessCurrentGroupFit(place(), preferences),
    {basis: "current_details", cuisine: "matched", budget: "within", distance: "within"});
});

test("cuisine uses the pipeline's structured and name evidence rules", () => {
  assert.equal(assessCurrentGroupFit(place({types: ["restaurant"], name: "Sushi Corner"}), preferences).cuisine, "likely");
  assert.equal(assessCurrentGroupFit(place({types: ["restaurant"], name: "Corner Kitchen"}), preferences).cuisine, "unconfirmed");
  assert.equal(assessCurrentGroupFit(place({types: ["korean_restaurant"]}), preferences).cuisine, "matched");
  assert.equal(assessCurrentGroupFit(place(), {...preferences, cuisineIds: []}).cuisine, "none");
});

test("budget follows the pipeline's price classification", () => {
  assert.equal(assessCurrentGroupFit(place({priceRange: {startPrice: myr(50), endPrice: myr(80)}}), preferences).budget, "over");
  assert.equal(assessCurrentGroupFit(place({priceRange: {startPrice: myr(20), endPrice: myr(40)}}), preferences).budget, "possible");
  assert.equal(assessCurrentGroupFit(place({priceRange: null, priceLevel: "PRICE_LEVEL_MODERATE"}), preferences).budget, "unknown");
  assert.equal(assessCurrentGroupFit(place({priceRange: null, priceLevel: null}), preferences).budget, "unknown");
  assert.equal(assessCurrentGroupFit(place(), {...preferences, budgetMedianMyr: 0}).budget, "unknown");
});

test("distance compares the straight line from the shared location with the preferred distance", () => {
  // About 4.4 km north: beyond the 3 km preference.
  assert.equal(assessCurrentGroupFit(place({latitude: 3.04}), preferences).distance, "beyond");
  assert.equal(assessCurrentGroupFit(place({latitude: Number.NaN}), preferences).distance, "unknown");
  assert.equal(assessCurrentGroupFit(place(), {...preferences, preferredDistanceMedianKm: 0}).distance, "unknown");
});

test("the result holds only coarse codes, never amounts, distances or preferences", () => {
  const fit = assessCurrentGroupFit(place({latitude: 3.04, priceRange: {startPrice: myr(50), endPrice: myr(80)}}), preferences);
  assert.deepEqual(Object.keys(fit).sort(), ["basis", "budget", "cuisine", "distance"]);
  assert.ok(Object.values(fit).every((value) => typeof value === "string" && !/\d/.test(value)));
  assert.equal(JSON.stringify(fit).includes("japanese"), false);
});
