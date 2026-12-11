/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {readFileSync} from "node:fs";
import {test} from "node:test";
import {essentialPlaceFields, malformedPlaceDetails, placeDetailsFailure} from "../src/place-details-errors.js";

test("only a confirmed Places 404 NOT_FOUND is a permanent not-found", () => {
  assert.equal(placeDetailsFailure(404, {error: {code: 404, message: "Place not found.", status: "NOT_FOUND"}}).code, "not-found");
  const retryable: Array<[number, unknown]> = [
    [404, {error: {code: 404, message: "Not Found"}}], // proxy or path 404 without the API status
    [404, null], [404, "<html>Not Found</html>"],
    [200, {error: {status: "NOT_FOUND"}}],
    [400, {error: {code: 400, status: "INVALID_ARGUMENT"}}],
    [403, {error: {code: 403, status: "PERMISSION_DENIED"}}],
    [429, {error: {code: 429, status: "RESOURCE_EXHAUSTED"}}],
    [500, {error: {code: 500, status: "INTERNAL"}}],
    [503, {error: {code: 503, status: "UNAVAILABLE"}}],
    [504, null],
    [200, null],
  ];
  for (const [status, body] of retryable) {
    const failure = placeDetailsFailure(status, body);
    assert.equal(failure.code, "internal", `${status} ${JSON.stringify(body)}`);
    assert.match(failure.message, /try again/);
  }
  assert.doesNotMatch(placeDetailsFailure(404, {error: {status: "NOT_FOUND"}}).message, /try again/);
});

const validPlace = {id: "ChIJ-valid_place1", displayName: {text: "Synthetic Cafe"}, location: {latitude: 3.1, longitude: 101.6}};

test("successful but malformed Places bodies are rejected without substitutes", () => {
  const malformed: unknown[] = [
    null, "text", 42, [], [validPlace], {},
    {...validPlace, id: undefined}, {...validPlace, id: ""}, {...validPlace, id: "bad id!"}, {...validPlace, id: 12345},
    {...validPlace, displayName: undefined}, {...validPlace, displayName: {}}, {...validPlace, displayName: {text: "  "}},
    {...validPlace, displayName: "Synthetic Cafe"},
    {...validPlace, location: undefined}, {...validPlace, location: {}}, {...validPlace, location: {latitude: 3.1}},
    {...validPlace, location: {latitude: "3.1", longitude: 101.6}}, {...validPlace, location: {latitude: 91, longitude: 101.6}},
    {...validPlace, location: {latitude: 3.1, longitude: -181}}, {...validPlace, location: {latitude: Number.NaN, longitude: 101.6}},
    {error: {status: "NOT_FOUND"}},
  ];
  for (const body of malformed) {
    assert.equal(essentialPlaceFields(body), null, JSON.stringify(body));
  }
});

test("valid Places bodies pass with optional fields missing, values unchanged", () => {
  assert.deepEqual(essentialPlaceFields(validPlace), {id: "ChIJ-valid_place1", name: "Synthetic Cafe", latitude: 3.1, longitude: 101.6});
  // No address, rating, photos, hours or reviews: still a valid restaurant.
  assert.ok(essentialPlaceFields({...validPlace, formattedAddress: undefined}));
  assert.deepEqual(essentialPlaceFields({...validPlace, location: {latitude: 0, longitude: 0}}),
    {id: "ChIJ-valid_place1", name: "Synthetic Cafe", latitude: 0, longitude: 0}, "a real zero is kept");
  assert.ok(essentialPlaceFields({...validPlace, location: {latitude: -90, longitude: 180}}));
});

test("malformed responses are retryable; only a confirmed 404 NOT_FOUND is permanent", () => {
  const malformed = malformedPlaceDetails();
  assert.equal(malformed.code, "internal");
  assert.match(malformed.message, /try again/);
  assert.equal(placeDetailsFailure(404, {error: {status: "NOT_FOUND"}}).code, "not-found");
  assert.equal(placeDetailsFailure(200, {error: {status: "NOT_FOUND"}}).code, "internal");
});

test("restaurantDetails uses only validated essentials and logs a fixed code", () => {
  const source = readFileSync("src/index.ts", "utf8");
  const start = source.indexOf("export const restaurantDetails");
  assert.ok(start > 0);
  const handler = source.slice(start, source.indexOf("\n);\n", start));
  assert.match(handler, /const essentials = essentialPlaceFields\(body\);\s*if \(!essentials\) \{/);
  assert.match(handler, /logger\.error\("Places Details response was malformed", \{\s*code: "places_details_malformed",\s*\}\);\s*throw malformedPlaceDetails\(\);/);
  for (const field of ["id", "name", "latitude", "longitude"]) {
    assert.match(handler, new RegExp(`\\b${field}: essentials\\.${field},`), field);
  }
  for (const substitute of ["?? input.placeId", "?? \"Restaurant\"", "latitude ?? 0", "longitude ?? 0"]) {
    assert.ok(!handler.includes(substitute), substitute);
  }
});
