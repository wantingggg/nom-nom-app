import assert from "node:assert/strict";
import test from "node:test";
import {normalizeRestaurantPlaceSuggestions} from
  "../src/place-autocomplete.js";

test("normalizes complete Google restaurant predictions", () => {
  const result = normalizeRestaurantPlaceSuggestions({
    suggestions: [{
      placePrediction: {
        placeId: "village-park",
        text: {text: "Village Park Restaurant, Petaling Jaya, Malaysia"},
        structuredFormat: {
          mainText: {text: "Village Park Restaurant"},
          secondaryText: {text: "Petaling Jaya, Selangor"},
        },
      },
    }],
  });
  assert.deepEqual(result, [{
    placeId: "village-park",
    displayText: "Village Park Restaurant, Petaling Jaya, Malaysia",
    mainText: "Village Park Restaurant",
    secondaryText: "Petaling Jaya, Selangor",
  }]);
});

test("drops malformed predictions without inventing fields", () => {
  assert.deepEqual(normalizeRestaurantPlaceSuggestions({
    suggestions: [{placePrediction: {text: {text: "Missing ID"}}}, {}],
  }), []);
});
