/* eslint-disable valid-jsdoc, require-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {InterpretedPreferences}
  from "../src/standard-recommendation/contracts.js";
import {
  GooglePlacesPage,
  NearbySearchBody,
  PlacesTransport,
  TextSearchBody,
} from "../src/standard-recommendation/retrieval/contracts.js";
import {retrieveRecommendationCandidates}
  from "../src/standard-recommendation/retrieval/retrieve.js";
import {defaultRetrievalConfig}
  from "../src/standard-recommendation/retrieval/planner.js";

/** Minimal explicit preferences for retrieval tests. */
function preferences(): InterpretedPreferences {
  return {
    origin: {
      source: "selected_area",
      latitude: 3.0738,
      longitude: 101.6067,
      label: "Bandar Sunway",
    },
    soft: {
      cuisineIds: null,
      budgetMyr: null,
      preferredDistanceKm: null,
    },
    hard: {
      cuisineRequirements: [],
      budgetRequirements: [],
      maximumDistanceKm: null,
      minimumRating: null,
      halalRequired: false,
      halalSources: [],
      openNowRequired: false,
      openNowSources: [],
    },
    ahpPriorities: [],
  };
}

class FakeTransport implements PlacesTransport {
  readonly nearbyBodies: NearbySearchBody[] = [];
  readonly textBodies: TextSearchBody[] = [];

  constructor(
    private readonly nearbyPages: GooglePlacesPage[],
    private readonly textPages: GooglePlacesPage[],
  ) {}

  async searchNearby(body: NearbySearchBody): Promise<GooglePlacesPage> {
    this.nearbyBodies.push(body);
    return this.nearbyPages.shift() ?? {};
  }

  async searchText(body: TextSearchBody): Promise<GooglePlacesPage> {
    this.textBodies.push(body);
    return this.textPages.shift() ?? {};
  }
}

test("retrieval deduplicates candidates by Google Place ID", async () => {
  const transport = new FakeTransport([
    {places: [{id: "a", displayName: {text: "A"}}]},
    {places: [
      {id: "a", displayName: {text: "A duplicate"}},
      {id: "b", displayName: {text: "B"}},
    ]},
  ], []);
  const config = {...defaultRetrievalConfig, targetUniqueCandidates: 10};
  const result = await retrieveRecommendationCandidates({
    mode: "ai",
    preferences: preferences(),
  }, transport, config);

  assert.deepEqual(
    result.candidates.map((candidate) => candidate.placeId),
    ["a", "b"],
  );
  assert.equal(result.callsUsed, 2);
});

test("Directory never exceeds its one-call budget", async () => {
  const transport = new FakeTransport([], [{
    places: [{id: "a"}],
    nextPageToken: "page-2",
  }]);
  const result = await retrieveRecommendationCandidates({
    mode: "directory",
    preferences: preferences(),
    searchQuery: "ramen",
  }, transport);

  assert.equal(result.callsUsed, 1);
  assert.equal(transport.textBodies.length, 1);
  assert.equal(transport.textBodies[0].pageToken, undefined);
});

test("Text pagination preserves the query and uses pageToken", async () => {
  const transport = new FakeTransport([
    {places: []},
    {places: []},
  ], [
    {places: [{id: "a"}], nextPageToken: "page-2"},
    {places: [{id: "b"}]},
  ]);
  const config = {
    ...defaultRetrievalConfig,
    aiMaximumCalls: 4,
    targetUniqueCandidates: 10,
  };
  const result = await retrieveRecommendationCandidates({
    mode: "ai",
    preferences: preferences(),
    searchQuery: "ramen",
  }, transport, config);

  assert.equal(result.callsUsed, 4);
  assert.equal(transport.textBodies[0].textQuery, "ramen");
  assert.equal(transport.textBodies[1].textQuery, "ramen");
  assert.equal(transport.textBodies[1].pageToken, "page-2");
});

test("candidates without Place IDs are not admitted", async () => {
  const transport = new FakeTransport([
    {places: [{displayName: {text: "No ID"}}, {id: "valid"}]},
  ], []);
  const result = await retrieveRecommendationCandidates({
    mode: "directory",
    preferences: preferences(),
  }, transport);
  assert.deepEqual(
    result.candidates.map((candidate) => candidate.placeId),
    ["valid"],
  );
});

test("radius cap and mandatory Halal limitations are auditable", async () => {
  const interpreted = preferences();
  interpreted.hard.maximumDistanceKm = {
    value: 60,
    sources: ["chatbot"],
  };
  interpreted.hard.halalRequired = true;
  interpreted.hard.halalSources = ["profile"];
  const transport = new FakeTransport([{places: []}], []);
  const result = await retrieveRecommendationCandidates({
    mode: "directory",
    preferences: interpreted,
  }, transport);

  assert.deepEqual(result.coverage, {
    requestedRadiusMeters: 60000,
    appliedRadiusMeters: 50000,
    googleNearbyRadiusCapMeters: 50000,
    radiusWasCapped: true,
  });
  assert.deepEqual(result.limitations, [
    "google_nearby_radius_capped",
    "google_listed_halal_not_jakim_certification",
    "halal_type_discovery_not_exhaustive",
  ]);
});
