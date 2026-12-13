/* eslint-disable valid-jsdoc, require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {CuisineId, InterpretedPreferences} from "../src/standard-recommendation/contracts.js";
import {orchestrateRecommendation} from "../src/standard-recommendation/orchestrator.js";
import {
  GooglePlacesPage,
  NearbySearchBody,
  PlacesTransport,
  RecommendationRetrievalRequest,
  TextSearchBody,
} from "../src/standard-recommendation/retrieval/contracts.js";
import {defaultRetrievalConfig, planRetrieval} from "../src/standard-recommendation/retrieval/planner.js";
import {retrieveRecommendationCandidates} from "../src/standard-recommendation/retrieval/retrieve.js";

const origin = {source: "selected_area" as const, latitude: 3, longitude: 101};
const japanese = ["japanese_restaurant", "ramen_restaurant", "sushi_restaurant"];
const korean = ["korean_restaurant"];

function preferences(cuisines: CuisineId[] | null, halal = false): InterpretedPreferences {
  return {
    origin,
    soft: {
      cuisineIds: cuisines === null ? null : {value: cuisines, sources: ["chatbot"]},
      budgetMyr: null,
      preferredDistanceKm: {value: 3, sources: ["chatbot"]},
    },
    hard: {
      cuisineRequirements: [], budgetRequirements: [], maximumDistanceKm: null,
      minimumRating: null, halalRequired: halal, halalSources: halal ? ["chatbot"] : [],
      openNowRequired: false, openNowSources: [],
    },
    ahpPriorities: [],
  } as InterpretedPreferences;
}

function plan(cuisines: CuisineId[] | null, options: Partial<RecommendationRetrievalRequest> = {}, halal = false) {
  return planRetrieval({mode: "ai", preferences: preferences(cuisines, halal), languageCode: "en", regionCode: "MY", ...options});
}

const summary = (strategies: ReturnType<typeof plan>) => strategies.map((item) => ({
  id: item.id, types: item.nearbyBody?.includedTypes, max: item.nearbyBody?.maxResultCount,
  radius: item.nearbyBody?.locationRestriction.circle.radius, alwaysRun: item.alwaysRun === true,
}));

function place(id: string, types: string[], latitudeOffset = 0): Record<string, unknown> {
  return {
    id, displayName: {text: id}, formattedAddress: `${id} address`,
    location: {latitude: 3 + latitudeOffset, longitude: 101}, primaryType: types[0], types,
    businessStatus: "OPERATIONAL", rating: 4.3, userRatingCount: 120,
  };
}

/** Answers each Nearby call from the places whose types it requested. */
class TypedTransport implements PlacesTransport {
  readonly calls: NearbySearchBody[] = [];
  readonly textCalls: TextSearchBody[] = [];
  constructor(private readonly places: Record<string, unknown>[]) {}
  async searchNearby(body: NearbySearchBody): Promise<GooglePlacesPage> {
    this.calls.push(body);
    return {places: this.places.filter((item) => (item.types as string[]).some(
      (type) => body.includedTypes.includes(type))).slice(0, body.maxResultCount)};
  }
  async searchText(body: TextSearchBody): Promise<GooglePlacesPage> {
    this.textCalls.push(body);
    return {places: []};
  }
}

const generic = (count: number, prefix = "generic") => Array.from({length: count}, (_, index) =>
  place(`${prefix}-${index}`, index % 2 ? ["cafe"] : ["indian_restaurant", "restaurant"], 0.0001 * index));

test("both members choosing Japanese searches Japanese categories first, then the general nearest search", () => {
  const strategies = plan(["japanese"], {groupCuisineDiscovery: true});
  const generalRadius = plan(["japanese"])[0].nearbyBody?.locationRestriction.circle.radius;
  assert.deepEqual(summary(strategies), [
    {id: "nearby-cuisine-1", types: japanese, max: 20, radius: generalRadius, alwaysRun: true},
    {id: "nearby-distance", types: ["restaurant", "cafe"], max: 20, radius: generalRadius, alwaysRun: true},
    {id: "nearby-popularity", types: ["restaurant", "cafe"], max: 20, radius: generalRadius, alwaysRun: false},
  ]);
  assert.equal(strategies[0].nearbyBody?.rankPreference, "DISTANCE");
});

test("different cuisines get equal, separate searches before the general search", () => {
  assert.deepEqual(summary(plan(["japanese", "korean"], {groupCuisineDiscovery: true})).map(({id, types, max}) => ({id, types, max})), [
    {id: "nearby-cuisine-1", types: japanese, max: 10},
    {id: "nearby-cuisine-2", types: korean, max: 10},
    {id: "nearby-distance", types: ["restaurant", "cafe"], max: 20},
  ]);
  // Three or more cuisines are interleaved across the two cuisine searches.
  const three = plan(["japanese", "korean", "chinese"], {groupCuisineDiscovery: true});
  assert.equal(three.length, defaultRetrievalConfig.aiMaximumCalls);
  assert.ok(three[0].nearbyBody?.includedTypes.includes("japanese_restaurant"));
  assert.ok(three[0].nearbyBody?.includedTypes.includes("chinese_restaurant"));
  assert.deepEqual(three[1].nearbyBody?.includedTypes, korean);
  assert.equal(three[2].id, "nearby-distance");
});

test("Halal-required groups keep the Halal search first and add one cuisine search", () => {
  assert.deepEqual(summary(plan(["japanese", "korean"], {groupCuisineDiscovery: true}, true)).map(({id, types, alwaysRun}) => ({id, types, alwaysRun})), [
    {id: "nearby-distance", types: ["halal_restaurant"], alwaysRun: true},
    {id: "nearby-cuisine-1", types: [...japanese, ...korean], alwaysRun: true},
    {id: "nearby-popularity", types: ["halal_restaurant"], alwaysRun: false},
  ]);
});

test("no cuisine preference, Directory and Assistant plans are unchanged", () => {
  assert.deepEqual(plan(null, {groupCuisineDiscovery: true}), plan(null));
  assert.deepEqual(plan([], {groupCuisineDiscovery: true}), plan([]));
  assert.deepEqual(summary(plan(["japanese"])).map((item) => item.id), ["nearby-distance", "nearby-popularity"]);
  assert.deepEqual(plan(["japanese"]).map((item) => item.nearbyBody?.includedTypes), [["restaurant", "cafe"], ["restaurant", "cafe"]]);
  assert.deepEqual(plan(["japanese"], {searchQuery: "Japanese food"}).map((item) => item.id), ["text-query", "nearby-distance", "nearby-popularity"]);
  assert.deepEqual(planRetrieval({mode: "directory", preferences: preferences(["japanese"]), languageCode: "en", regionCode: "MY"}).map((item) => item.id), ["nearby-distance"]);
  assert.ok(plan(["japanese"]).every((item) => item.alwaysRun === undefined));
});

test("insufficient Japanese candidates are filled by the general search", async () => {
  const transport = new TypedTransport([place("sushi-1", ["sushi_restaurant", "restaurant"]), place("ramen-1", ["ramen_restaurant"]), ...generic(20)]);
  const result = await retrieveRecommendationCandidates({mode: "ai", preferences: preferences(["japanese"]), groupCuisineDiscovery: true}, transport);
  assert.deepEqual(result.calls.map((call) => [call.strategyId, call.received, call.uniqueAdded]), [["nearby-cuisine-1", 2, 2], ["nearby-distance", 20, 19]]);
  assert.equal(result.candidates.length, 21);
  assert.equal(result.callsUsed, 2);
});

test("plentiful Japanese candidates still keep general candidates within the call budget", async () => {
  const sushi = Array.from({length: 25}, (_, index) => place(`sushi-${index}`, ["sushi_restaurant"]));
  const transport = new TypedTransport([...sushi, ...generic(20)]);
  const result = await retrieveRecommendationCandidates({mode: "ai", preferences: preferences(["japanese"]), groupCuisineDiscovery: true}, transport);
  assert.deepEqual(result.calls.map((call) => call.strategyId), ["nearby-cuisine-1", "nearby-distance"]);
  assert.ok(result.candidates.some((item) => item.placeId?.startsWith("generic")));
  assert.equal(new Set(result.candidates.map((item) => item.placeId)).size, result.candidates.length);
});

test("two cuisines are both represented and the request limit is never exceeded", async () => {
  const sushi = Array.from({length: 20}, (_, index) => place(`sushi-${index}`, ["sushi_restaurant"]));
  const kbbq = Array.from({length: 20}, (_, index) => place(`kbbq-${index}`, ["korean_restaurant"]));
  const transport = new TypedTransport([...sushi, ...kbbq, ...generic(20)]);
  const result = await retrieveRecommendationCandidates({mode: "ai", preferences: preferences(["japanese", "korean"]), groupCuisineDiscovery: true}, transport);
  assert.equal(result.callsUsed, defaultRetrievalConfig.aiMaximumCalls);
  assert.equal(result.candidates.filter((item) => item.placeId?.startsWith("sushi")).length, 10);
  assert.equal(result.candidates.filter((item) => item.placeId?.startsWith("kbbq")).length, 10);
  assert.ok(result.candidates.some((item) => item.placeId?.startsWith("generic")));
});

test("the existing early stop is unchanged for Assistant retrieval", async () => {
  const transport = new TypedTransport(generic(20));
  const result = await retrieveRecommendationCandidates({mode: "ai", preferences: preferences(["japanese"])}, transport);
  assert.deepEqual(result.calls.map((call) => call.strategyId), ["nearby-distance"]);
});

const groupRequest = (halal = false) => ({mode: "ai", origin, chatbot: {soft: {cuisineIds: ["japanese"], budgetMyr: 30, preferredDistanceKm: 5}, hard: {halalRequired: halal}}});
const noProfile = async () => ({exists: false, data: null});

test("group generation ranks a retrieved Japanese restaurant above nearer unrelated places", async () => {
  // The fake returns places in list order, like Google's nearest-first order:
  // the Japanese restaurant is farther than the 20 nearest general places.
  const transport = new TypedTransport([...generic(20), place("sakura", ["japanese_restaurant", "restaurant"], 0.0135)]);
  const response = await orchestrateRecommendation("host", groupRequest(), {loadProfile: noProfile, placesTransport: transport, groupCuisineDiscovery: true});
  assert.deepEqual(transport.calls[0].includedTypes, japanese);
  assert.ok("mainResults" in response);
  const ranked = [...response.mainResults, ...response.alternatives].sort((a, b) => (a.topsisRank ?? 99) - (b.topsisRank ?? 99));
  assert.equal(ranked[0].evaluation.candidate.placeId, "sakura");
});

test("Halal remains a hard constraint for cuisine-search results", async () => {
  const transport = new TypedTransport([
    place("sushi-not-halal", ["sushi_restaurant"]), place("sushi-halal", ["japanese_restaurant", "halal_restaurant"], 0.002),
    place("halal-other", ["halal_restaurant", "malaysian_restaurant"]),
  ]);
  const response = await orchestrateRecommendation("host", groupRequest(true), {loadProfile: noProfile, placesTransport: transport, groupCuisineDiscovery: true});
  assert.ok("mainResults" in response);
  const ids = [...response.mainResults, ...response.alternatives].map((item) => item.evaluation.candidate.placeId);
  assert.ok(ids.includes("sushi-halal"));
  assert.ok(!ids.includes("sushi-not-halal"));
});

test("a callable payload cannot switch on group cuisine discovery", async () => {
  const transport = new TypedTransport(generic(20));
  await orchestrateRecommendation("user", {...groupRequest(), groupCuisineDiscovery: true}, {loadProfile: noProfile, placesTransport: transport});
  assert.deepEqual(transport.calls.map((call) => call.includedTypes), [["restaurant", "cafe"]]);
});
