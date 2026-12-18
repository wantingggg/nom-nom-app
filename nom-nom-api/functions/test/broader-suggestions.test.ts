/* eslint-disable valid-jsdoc, require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {createAssistantConversationState, reduceAssistantConversation} from "../src/assistant/reducer.js";
import {CuisineId} from "../src/recommendation/contracts.js";
import {orchestrateRecommendation} from "../src/recommendation/orchestrator.js";
import {toPublicRecommendationResponse} from "../src/recommendation/public-response.js";
import {GooglePlacesPage, NearbySearchBody, PlacesTransport, TextSearchBody} from "../src/recommendation/retrieval/contracts.js";

const origin = {source: "selected_area" as const, latitude: 3, longitude: 101, label: "Testville"};
const place = (id: string, types: string[], extra: Record<string, unknown> = {}) => ({
  id, displayName: {text: id}, location: {latitude: 3.001, longitude: 101}, primaryType: types[0],
  types: [...types, "restaurant", "food"], businessStatus: "OPERATIONAL", rating: 4.3, userRatingCount: 120, ...extra,
});
const many = (prefix: string, count: number, types: string[]) =>
  Array.from({length: count}, (_, index) => place(`${prefix}-${index}`, types));

/** Answers Text Search by phrase and Nearby Search with cafes, like a busy area. */
class Transport implements PlacesTransport {
  readonly calls: string[] = [];
  readonly nearby: NearbySearchBody[] = [];
  readonly text: TextSearchBody[] = [];
  constructor(private readonly byPhrase: Record<string, unknown[]>, private readonly nearbyPlaces: unknown[] = many("cafe", 20, ["cafe"]),
    private readonly wider: unknown[] = []) {}
  async searchNearby(body: NearbySearchBody): Promise<GooglePlacesPage> {
    this.calls.push(`nearby:${body.rankPreference}`);
    this.nearby.push(body);
    return {places: this.nearbyPlaces};
  }
  async searchText(body: TextSearchBody): Promise<GooglePlacesPage> {
    const wider = body.locationBias !== undefined;
    this.calls.push(`text${wider ? "-wider" : ""}:${body.textQuery}`);
    this.text.push(body);
    return {places: wider ? this.wider : this.byPhrase[body.textQuery] ?? []};
  }
}

async function run(transport: Transport, cuisineIds: CuisineId[], searchQuery?: string, hard: Record<string, unknown> = {}, profile?: Record<string, unknown>) {
  const internal = await orchestrateRecommendation("user", {
    mode: "ai", origin, ...(searchQuery === undefined ? {} : {searchQuery}),
    chatbot: {...(cuisineIds.length === 0 ? {} : {soft: {cuisineIds}}), ...(Object.keys(hard).length === 0 ? {} : {hard})},
  }, {loadProfile: async () => profile === undefined ? {exists: false, data: null} : {exists: true, data: profile}, placesTransport: transport});
  const response = toPublicRecommendationResponse(internal, true);
  return [...response.mainResults, ...response.alternatives];
}

test("enough bingsu shops: only the bingsu search runs and no cafe dilutes it", async () => {
  const transport = new Transport({bingsu: many("bingsu", 16, ["dessert_shop"])});
  const items = await run(transport, ["cafe_dessert"], "bingsu");
  assert.deepEqual(transport.calls, ["text:bingsu"]);
  assert.equal(items.length, 16);
  assert.ok(items.every((item) => !("broaderSuggestion" in item)));
});

test("too few matches: the food is tried further away before anything broader, within three requests", async () => {
  const transport = new Transport({"bingsu": many("bingsu", 2, ["dessert_shop"]), "cafe or dessert restaurants near Testville": many("cafe", 8, ["cafe"])},
    undefined, many("far-bingsu", 1, ["dessert_shop"]));
  const items = await run(transport, ["cafe_dessert"], "bingsu");
  assert.deepEqual(transport.calls, ["text:bingsu", "text-wider:bingsu", "text:cafe or dessert restaurants near Testville"]);
  const label = (prefix: string) => items.filter((item) => item.restaurant.placeId.startsWith(prefix)).map((item) => item.broaderSuggestion === true);
  assert.deepEqual(label("bingsu"), [false, false]);
  assert.deepEqual(label("far-bingsu"), [false]);
  assert.deepEqual(label("cafe"), Array(8).fill(true));
});

test("enough found further away means no broader search", async () => {
  const transport = new Transport({bingsu: many("bingsu", 2, ["dessert_shop"])}, undefined, many("far-bingsu", 4, ["dessert_shop"]));
  await run(transport, ["cafe_dessert"], "bingsu");
  assert.deepEqual(transport.calls, ["text:bingsu", "text-wider:bingsu"]);
});

test("a hard distance limit is never searched past", async () => {
  const transport = new Transport({});
  await run(transport, ["cafe_dessert"], "bingsu", {maxDistanceKm: 2});
  assert.ok(transport.calls.every((call) => !call.startsWith("text-wider")));
  assert.equal(transport.nearby[0].locationRestriction.circle.radius, 2000);
});

test("places that fail a requirement do not count as enough", async () => {
  const transport = new Transport({ramen: many("ramen", 10, ["ramen_restaurant"]).map((item) => ({...item, rating: 3}))});
  await run(transport, ["japanese"], "ramen", {minimumRating: 4});
  assert.equal(transport.calls.length, 3);
});

test("a saved cuisine does not restrict an unrelated food request", async () => {
  const transport = new Transport({bingsu: many("bingsu", 16, ["dessert_shop"])});
  await run(transport, [], "bingsu", {}, {cuisinePreferences: ["thai"]});
  assert.equal(transport.text[0].includedType, undefined);
});

test("a cuisine by itself keeps its three searches and labels only non-matches", async () => {
  for (const query of [undefined, "Japanese food"]) {
    const transport = new Transport({"Japanese restaurants near Testville": [place("sushi", ["sushi_restaurant"]), place("rice", ["chinese_restaurant"])]}, many("ramen", 3, ["ramen_restaurant"]));
    const items = await run(transport, ["japanese"], query);
    assert.deepEqual(transport.calls, ["text:Japanese restaurants near Testville", "nearby:DISTANCE", "nearby:POPULARITY"]);
    assert.deepEqual(items.filter((item) => item.broaderSuggestion).map((item) => item.restaurant.placeId), ["rice"]);
  }
});

test("no named food or cuisine: nothing is labelled", async () => {
  const items = await run(new Transport({}), []);
  assert.ok(items.length > 0);
  assert.ok(items.every((item) => item.broaderSuggestion === undefined));
});

test("Halal stays mandatory, and broader Halal searches can reach officially verified places", async () => {
  const transport = new Transport({}, [place("plain-cafe", ["cafe"]), place("halal-cafe", ["cafe", "halal_restaurant"])]);
  const items = await run(transport, ["cafe_dessert"], "bingsu", {halalRequired: true});
  assert.deepEqual(transport.calls, ["text:bingsu", "text-wider:bingsu", "nearby:DISTANCE"]);
  assert.equal(transport.text[0].includedType, "halal_restaurant");
  assert.deepEqual(items.map((item) => item.restaurant.placeId), ["halal-cafe"]);
});

test("the label never changes scores or order", async () => {
  const pool = [...many("cafe", 6, ["cafe"]), place("far", ["cafe"], {location: {latitude: 3.02, longitude: 101}, rating: 4.9})];
  const exact = await run(new Transport({bingsu: pool}), ["cafe_dessert"], "bingsu");
  const broader = await run(new Transport({"cafe or dessert restaurants near Testville": pool}), ["cafe_dessert"], "bingsu");
  const score = (items: typeof exact) => items.map((item) => [item.restaurant.placeId, item.topsisRank, item.relativeCloseness, item.budgetGroup]);
  assert.deepEqual(score(broader), score(exact));
  assert.ok(broader.every((item) => item.broaderSuggestion === true) && exact.every((item) => item.broaderSuggestion === undefined));
});

const base = {schemaVersion: 1 as const, language: "en" as const, intent: "refine" as const, ambiguities: [], contradictions: [], clarificationQuestion: null, explanationTarget: null};
type Context = Parameters<typeof reduceAssistantConversation>[2];
function change(operations: unknown[]) {
  const state = {...createAssistantConversationState(), soft: {cuisineIds: ["cafe_dessert" as const]}, searchQuery: "bingsu"};
  const result = reduceAssistantConversation(state, {...base, operations} as Parameters<typeof reduceAssistantConversation>[1], {} as Context);
  return result.state.searchQuery;
}

test("a food from the previous cuisine is dropped only when the cuisine is replaced without mentioning food", () => {
  const cuisines = (value: string[]) => ({kind: "replace", field: "soft_cuisines", value});
  assert.equal(change([cuisines(["korean"])]), undefined);
  assert.equal(change([cuisines(["cafe_dessert", "korean"])]), "bingsu");
  assert.equal(change([cuisines(["korean"]), {kind: "replace", field: "search_query", value: "tteokbokki"}]), "tteokbokki");
  assert.equal(change([{kind: "set", field: "hard_max_distance_km", value: 2}]), "bingsu");
});
