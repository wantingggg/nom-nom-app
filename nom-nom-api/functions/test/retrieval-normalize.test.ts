import assert from "node:assert/strict";
import test from "node:test";
import {normalizeGooglePlace}
  from "../src/recommendation/retrieval/normalize.js";
import {recommendationPlacesFieldMask}
  from "../src/recommendation/retrieval/field-mask.js";

test("recommendation retrieval requests one Google photo reference", () => {
  assert.ok(recommendationPlacesFieldMask.includes("places.photos"));
});

test("normalization preserves Google evidence", () => {
  const candidate = normalizeGooglePlace({
    id: "place-1",
    displayName: {text: "Sushi Example"},
    formattedAddress: "Bandar Sunway, Selangor",
    location: {latitude: 3.07, longitude: 101.61},
    primaryType: "sushi_restaurant",
    types: ["sushi_restaurant", "restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.6,
    userRatingCount: 321,
    priceLevel: "PRICE_LEVEL_MODERATE",
    priceRange: {
      startPrice: {currencyCode: "MYR", units: "15"},
      endPrice: {currencyCode: "MYR", units: "35"},
    },
    currentOpeningHours: {
      openNow: true,
      nextCloseTime: "2026-10-28T14:00:00Z",
      weekdayDescriptions: ["Wednesday: 10:00 AM – 10:00 PM"],
    },
    photos: [
      {
        name: "places/place-1/photos/photo-1",
        authorAttributions: [
          {
            displayName: "Example Photographer",
            uri: "https://example.com/photographer",
          },
          {displayName: "Second Photographer"},
          {uri: "https://example.com/missing-name"},
        ],
      },
      {name: "places/place-1/photos/photo-2"},
    ],
  });

  assert.equal(candidate.placeId, "place-1");
  assert.equal(candidate.rating, 4.6);
  assert.equal(candidate.userRatingCount, 321);
  assert.equal(candidate.priceRange?.endPrice?.units, "35");
  assert.equal(candidate.openingHours?.openNow, true);
  assert.equal(candidate.photoName, "places/place-1/photos/photo-1");
  assert.deepEqual(candidate.photoAttributions, [
    {
      displayName: "Example Photographer",
      uri: "https://example.com/photographer",
    },
    {displayName: "Second Photographer", uri: null},
  ]);
});

test("missing numeric evidence stays unknown instead of becoming zero", () => {
  const candidate = normalizeGooglePlace({id: "place-2"});
  assert.equal(candidate.rating, null);
  assert.equal(candidate.userRatingCount, null);
  assert.equal(candidate.priceRange, null);
  assert.equal(candidate.priceLevel, null);
  assert.equal(candidate.openingHours, null);
  assert.equal(candidate.photoName, null);
  assert.deepEqual(candidate.photoAttributions, []);
});
