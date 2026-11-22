import assert from "node:assert/strict";
import test from "node:test";
import {normalizeGooglePlace}
  from "../src/recommendation/retrieval/normalize.js";
import {recommendationPlacesFieldMask}
  from "../src/recommendation/retrieval/field-mask.js";
import {usablePhotoSource} from "../src/recommendation/photo-metadata.js";

test("photo author links must be safe absolute HTTPS URLs", () => {
  const photo = (uri: unknown) => ({name: "places/a/photos/b",
    googleMapsUri: "https://www.google.com/maps/photo/1",
    authorAttributions: [{displayName: "Author", uri}]});
  for (const uri of ["https://example.com/author", "https://maps.google.com/a"]) {
    assert.equal(usablePhotoSource(photo(uri)), "https://www.google.com/maps/photo/1");
  }
  for (const uri of [undefined, "", " ", "not a url", "http://example.com/a",
    "javascript:alert(1)", "https:///", "https:example.com/a",
    "https://user:pass@example.com/a",
    "https://example.com/\nunsafe", "https://example.com\\evil"]) {
    assert.equal(usablePhotoSource(photo(uri)), null);
  }
});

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
        googleMapsUri: "https://www.google.com/maps/photo/first",
        authorAttributions: [
          {
            displayName: "Example Photographer",
            uri: "https://example.com/photographer",
          },
          {displayName: "Second Photographer", uri: "https://example.com/second"},
        ],
      },
      {name: "places/place-1/photos/photo-2", googleMapsUri: "https://www.google.com/maps/photo/second"},
    ],
  });

  assert.equal(candidate.placeId, "place-1");
  assert.equal(candidate.rating, 4.6);
  assert.equal(candidate.userRatingCount, 321);
  assert.equal(candidate.priceRange?.endPrice?.units, "35");
  assert.equal(candidate.openingHours?.openNow, true);
  assert.equal(candidate.photoName, "places/place-1/photos/photo-1");
  assert.equal(candidate.photoGoogleMapsUri, "https://www.google.com/maps/photo/first");
  assert.deepEqual(candidate.photoAttributions, [
    {
      displayName: "Example Photographer",
      uri: "https://example.com/photographer",
    },
    {displayName: "Second Photographer", uri: "https://example.com/second"},
  ]);
});

test("photo source is withheld when its author metadata is missing", () => {
  for (const authorAttributions of [undefined, [{displayName: "Author"}]]) {
    const candidate = normalizeGooglePlace({photos: [{name: "places/a/photos/b",
      googleMapsUri: "https://www.google.com/maps/photo/1", authorAttributions}]});
    assert.equal(candidate.photoGoogleMapsUri, null);
  }
});

test("missing numeric evidence stays unknown instead of becoming zero", () => {
  const candidate = normalizeGooglePlace({id: "place-2"});
  assert.equal(candidate.rating, null);
  assert.equal(candidate.userRatingCount, null);
  assert.equal(candidate.priceRange, null);
  assert.equal(candidate.priceLevel, null);
  assert.equal(candidate.openingHours, null);
  assert.equal(candidate.photoName, null);
  assert.equal(candidate.photoGoogleMapsUri, null);
  assert.deepEqual(candidate.photoAttributions, []);
});
