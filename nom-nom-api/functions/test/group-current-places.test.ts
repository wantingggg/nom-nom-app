/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {currentGroupPlaces} from "../src/group-dining/current-places.js";

test("current group details preserve ID, attribution and unverified halal label", async () => {
  const mock = async () => new Response(JSON.stringify({id: "place1", displayName: {text: "Cafe"},
    location: {latitude: 3, longitude: 101}, types: ["halal_restaurant"],
    photos: [{name: "places/place1/photos/one", googleMapsUri: "https://maps.google.com/a", authorAttributions: [{displayName: "Author", uri: "//example.com/author"}]}]}));
  const load = currentGroupPlaces("test", undefined, mock as typeof fetch);
  const result = await load("place1", new AbortController().signal);
  assert.equal(result?.halalStatus, "google_listed_halal");
  assert.equal(result?.photos[0].attributions[0].uri, "https://example.com/author");
  assert.equal(await load("other1", new AbortController().signal), null);
});

test("invalid or absent photo attribution is not exposed", async () => {
  const mock = async () => new Response(JSON.stringify({id: "place1", displayName: {text: "Cafe"},
    location: {latitude: 3, longitude: 101}, photos: [{name: "places/place1/photos/a", googleMapsUri: "https://maps.google.com/a"}]}));
  const result = await currentGroupPlaces("test", undefined, mock as typeof fetch)("place1", new AbortController().signal);
  assert.deepEqual(result?.photos, []);
  assert.equal(result?.halalStatus, "halal_unknown");
  assert.equal(result?.userRatingCount, null);
  assert.equal(result?.priceLevel, null);
  assert.equal(result?.priceRange, null);
});

test("current details request and validate optional price and review count", async () => {
  let mask = "";
  const mock = async (_url: unknown, init?: RequestInit) => {
    mask = (init?.headers as Record<string, string>)["X-Goog-FieldMask"];
    return new Response(JSON.stringify({id: "place1", displayName: {text: "Cafe"},
      location: {latitude: 3, longitude: 101}, userRatingCount: 123, priceLevel: "PRICE_LEVEL_MODERATE",
      priceRange: {startPrice: {currencyCode: "MYR", units: "20"}, endPrice: {currencyCode: "MYR", units: "40"}}}));
  };
  const result = await currentGroupPlaces("test", undefined, mock as typeof fetch)("place1", new AbortController().signal);
  assert.ok(["rating", "userRatingCount", "priceLevel", "priceRange"].every((field) => mask.split(",").includes(field)));
  assert.equal(result?.userRatingCount, 123);
  assert.equal(result?.priceLevel, "PRICE_LEVEL_MODERATE");
  assert.equal(result?.priceRange?.startPrice?.units, "20");
});

test("invalid price and review data are omitted", async () => {
  const mock = async () => new Response(JSON.stringify({id: "place1", displayName: {text: "Cafe"},
    location: {latitude: 3, longitude: 101}, userRatingCount: -1, priceLevel: "UNKNOWN", priceRange: {startPrice: {currencyCode: "BAD!", units: "text"}}}));
  const result = await currentGroupPlaces("test", undefined, mock as typeof fetch)("place1", new AbortController().signal);
  assert.equal(result?.userRatingCount, null);
  assert.equal(result?.priceLevel, null);
  assert.equal(result?.priceRange, null);
});
