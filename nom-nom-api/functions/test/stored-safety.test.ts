/* eslint-disable require-jsdoc, valid-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {safeHistoryText, safeStoredRecommendation} from "../src/assistant/stored-safety.js";

function item(status = "halal_unknown") {
  return {
    restaurant: {placeId: "test-place", name: null, formattedAddress: null,
      latitude: 3, longitude: 101, primaryType: "restaurant",
      types: status === "google_listed_halal" ? ["halal_restaurant"] : ["restaurant"],
      businessStatus: null, rating: null, userRatingCount: null, priceRange: null,
      priceLevel: null, photoName: null, photoAttributions: [], openingHours: null}, halalStatus: status,
    cuisineEvidence: [], priceAssessments: [],
    caveats: status === "halal_unknown" ? ["halal_status_unavailable"] : [],
    distanceKm: null, budgetGroup: "main",
    displayPosition: 1, relativeCloseness: null, topsisRank: null,
    explanations: status === "google_listed_halal" ? [{
      code: "google_listed_halal", text: "Google-listed Halal; this is not JAKIM certification.",
      evidenceSource: "google_places_type",
    }] : [{code: "halal_status_unavailable", text: "Halal status is unavailable from Google Places.", evidenceSource: "none"}],
  };
}

function response() {
  return {status: "ranked", origin: {source: "gps", latitude: 3, longitude: 101},
    counts: {received: 1, eligible: 1, main: 1, alternatives: 0, excluded: 0}, exclusionReasons: {},
    retrievalWarnings: [], error: null, mainResults: [item()], alternatives: []};
}

test("valid Google and unknown evidence remain available", () => {
  for (const status of ["google_listed_halal", "halal_unknown"]) {
    const value = {...response(), mainResults: [item(status)]};
    assert.equal(safeStoredRecommendation(value).refreshRequired, false);
  }
  assert.equal(safeStoredRecommendation({...response(), alternatives: [{...item(), budgetGroup: "alternative"}]}).refreshRequired, false);
  assert.equal(safeStoredRecommendation({...response(), retrievalWarnings: ["halal_verification_unavailable"]}).refreshRequired, false);
  assert.equal(safeStoredRecommendation({...response(), mainResults: [item("google_listed_halal")], retrievalWarnings: ["google_listed_halal_not_jakim_certification"]}).refreshRequired, false);
});

test("official, legacy, malformed and contradictory evidence fails closed", () => {
  const invalid: unknown[] = [
    {...response(), mainResults: [item("officially_verified")]},
    {...response(), alternatives: [item("officially_verified")]},
    {...response(), officialHalalCheckedAt: "2026-11-01"},
    {...response(), alternatives: [{...item(), officialHalalVerification: {}}]},
    {...response(), mainResults: null},
    {...response(), alternatives: [null]},
    {...response(), mainResults: [{...item(), halalStatus: undefined}]},
    {...response(), mainResults: [{...item(), halalStatus: "google_listed_halal"}]},
    {...response(), mainResults: [{...item(), explanations: [{code: "officially_verified_halal", text: "verified", evidenceSource: "manual_official_directory"}]}]},
    {...response(), mainResults: [{...item(), explanations: []}]},
    {...response(), mainResults: [{...item(), caveats: null}]},
    {...response(), mainResults: [{...item(), restaurant: {placeId: "test-place"}}]},
    {...response(), mainResults: [{...item(), restaurant: {...item().restaurant, latitude: "bad"}}]},
    {...response(), mainResults: [{...item("google_listed_halal"), restaurant: {...item("google_listed_halal").restaurant, types: ["restaurant"]}}]},
    {...response(), mainResults: [{...item(), cuisineEvidence: [{}]}]},
    {...response(), mainResults: [{...item(), priceAssessments: [{}]}]},
  ];
  for (const value of invalid) {
    const result = safeStoredRecommendation(value);
    assert.equal(result.recommendation, null);
    assert.equal(result.refreshRequired, true);
  }
});

test("history preserves user text and only recognized safe assistant text", () => {
  assert.equal(safeHistoryText("user", "My own message"), "My own message");
  assert.equal(safeHistoryText("assistant", "Restaurant recommendations are ready."), "Restaurant recommendations are ready.");
  assert.equal(safeHistoryText("assistant", "Officially certified Halal"), "Earlier assistant message unavailable.");
  assert.equal(safeHistoryText("assistant", "Unknown legacy response"), "Earlier assistant message unavailable.");
});

test("every required restaurant field is required for legacy recommendations", () => {
  for (const key of Object.keys(item().restaurant)) {
    const value = item();
    delete (value.restaurant as unknown as Record<string, unknown>)[key];
    assert.equal(safeStoredRecommendation({...response(), mainResults: [value]}).refreshRequired, true, key);
  }
});

test("every required top-level and result field is required", () => {
  for (const key of Object.keys(response())) {
    const value = response() as unknown as Record<string, unknown>;
    delete value[key];
    assert.equal(safeStoredRecommendation(value).refreshRequired, true, key);
  }
  for (const key of Object.keys(item())) {
    const value = item() as unknown as Record<string, unknown>;
    delete value[key];
    assert.equal(safeStoredRecommendation({...response(), mainResults: [value]}).refreshRequired, true, key);
  }
});

test("unsupported evidence and contradictory Google classification are withheld", () => {
  const invalid = [
    {...item(), halalStatus: "unsupported"},
    {...item(), caveats: []},
    {...item("google_listed_halal"), explanations: [{code: "google_listed_halal", text: "yes", evidenceSource: "manual_official_directory"}]},
    {...item(), explanations: [{code: "halal_status_unavailable", text: "unknown", evidenceSource: "google_places_type"}]},
    {...item(), restaurant: {...item().restaurant, openingHours: {openNow: "yes"}}},
    {...item(), restaurant: {...item().restaurant, photoAttributions: [{}]}},
    {...item(), restaurant: {...item().restaurant, priceRange: {startPrice: {nanos: "wrong"}}}},
  ];
  for (const value of invalid) {
    assert.equal(safeStoredRecommendation({...response(), mainResults: [value]}).refreshRequired, true);
  }
});
