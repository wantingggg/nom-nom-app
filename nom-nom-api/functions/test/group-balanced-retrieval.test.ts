/* eslint-disable valid-jsdoc, require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {balancedGroupTransport} from "../src/group-dining/balanced-retrieval.js";
import {CuisineId, cuisineIds as everyCuisine} from "../src/standard-recommendation/contracts.js";
import {cuisineTypeRegistry} from "../src/standard-recommendation/cuisine.js";
import {orchestrateRecommendation} from "../src/standard-recommendation/orchestrator.js";
import {GooglePlacesPage, NearbySearchBody, PlacesTransport} from "../src/standard-recommendation/retrieval/contracts.js";

const origin = {source: "selected_area" as const, latitude: 3, longitude: 101};
interface Spot {cuisine: string; km: number; types: string[]}

/** An invented town with evenly spread places, returned nearest first. */
function town(spacingKm: Partial<Record<CuisineId, number>>): Spot[] {
  const spots: Spot[] = Array.from({length: 60}, (_, index) => ({cuisine: "other", km: 0.02 * (index + 1), types: ["restaurant"]}));
  for (const [cuisine, spacing] of Object.entries(spacingKm)) {
    for (let km = spacing; km <= 5; km += spacing) spots.push({cuisine, km, types: [cuisineTypeRegistry[cuisine as CuisineId][0], "restaurant"]});
  }
  return spots.sort((a, b) => a.km - b.km);
}

class Town implements PlacesTransport {
  readonly calls: NearbySearchBody[] = [];
  constructor(private readonly spots: Spot[]) {}
  async searchNearby(body: NearbySearchBody): Promise<GooglePlacesPage> {
    this.calls.push(body);
    return {places: this.spots.map((spot, index) => ({spot, index})).filter(({spot}) => spot.types.some((type) => body.includedTypes.includes(type)))
      .slice(0, body.maxResultCount).map(({spot, index}) => ({id: `${spot.cuisine}-${index}`, displayName: {text: `Place ${index}`},
        location: {latitude: 3 + spot.km / 111.195, longitude: 101}, primaryType: spot.types[0], types: spot.types, businessStatus: "OPERATIONAL", rating: 4.2, userRatingCount: 100}))};
  }
  async searchText(): Promise<GooglePlacesPage> {
    return {places: []};
  }
}

async function generate(spots: Spot[], ids: CuisineId[], balanced: boolean, halal = false) {
  const inner = new Town(spots);
  const response = await orchestrateRecommendation("host", {mode: "ai", origin, chatbot: {soft: {cuisineIds: ids, budgetMyr: 30, preferredDistanceKm: 5}, hard: {halalRequired: halal}}},
    {loadProfile: async () => ({exists: false, data: null}), groupCuisineDiscovery: true, placesTransport: balanced ? balancedGroupTransport(inner, ids, halal) : inner});
  assert.ok("mainResults" in response);
  const items = [...response.mainResults, ...response.alternatives];
  const count = (cuisine: string) => items.filter((item) => (item.evaluation.candidate.placeId ?? "").startsWith(`${cuisine}-`)).length;
  return {calls: inner.calls, items, count, lowest: Math.min(...ids.map(count))};
}

function combinations<T>(values: readonly T[], size: number): T[][] {
  if (size === 0) return [[]];
  return values.flatMap((value, index) => combinations(values.slice(index + 1), size - 1).map((rest) => [value, ...rest]));
}

// Each cuisine takes a turn at being common, so no result depends on which one.
const spacings = [0.03, 0.09, 0.25, 0.4, 0.6];

test("every combination of two to five cuisines stays within three requests and is covered at least as well", async () => {
  let improved = 0;
  let checked = 0;
  for (const size of [2, 3, 4, 5]) {
    for (const ids of combinations(everyCuisine, size)) {
      const common = checked % size;
      const spots = town(Object.fromEntries(ids.map((id, index) => [id, spacings[(index + size - common) % size]])));
      const before = await generate(spots, ids, false);
      const after = await generate(spots, ids, true);
      checked += 1;
      assert.ok(after.calls.length <= before.calls.length, ids.join());
      assert.ok(after.lowest >= before.lowest, `${ids.join()}: ${before.lowest} -> ${after.lowest}`);
      assert.ok(after.lowest > 0, ids.join());
      assert.ok(after.count("other") >= 5, "general trade-off candidates remain");
      if (after.lowest > before.lowest) improved += 1;
    }
  }
  assert.equal(checked, 78 + 286 + 715 + 1287);
  assert.ok(improved > 0);
});

test("whichever cuisine is common, the rarer ones are searched again without it", async () => {
  const ids: CuisineId[] = ["japanese", "korean", "cafe_dessert"];
  for (const common of ids) {
    const {calls} = await generate(town(Object.fromEntries(ids.map((id) => [id, id === common ? 0.03 : 0.4]))), ids, true);
    assert.equal(calls.length, 3);
    for (const id of ids) {
      const type = cuisineTypeRegistry[id][0];
      assert.ok(calls[0].includedTypes.includes(type));
      assert.equal(calls[1].includedTypes.includes(type), id !== common, `${common} common, ${id}`);
    }
    assert.deepEqual([calls[2].includedTypes, calls[2].maxResultCount], [["restaurant", "cafe"], 10]);
  }
});

test("one or two cuisines keep a full search each", async () => {
  const two = await generate(town({japanese: 0.1, korean: 0.1}), ["japanese", "korean"], true);
  assert.deepEqual(two.calls.map((call) => call.maxResultCount), [20, 20, 10]);
  assert.deepEqual(two.calls[1].includedTypes, ["korean_restaurant"]);
  const one = await generate(town({japanese: 0.1}), ["japanese"], true);
  assert.deepEqual(one.calls.map((call) => call.maxResultCount), [20, 10]);
});

test("where matches are scarce, the general search is full and nothing is searched twice", async () => {
  const ids: CuisineId[] = ["japanese", "korean", "thai"];
  const {calls, count} = await generate(town({japanese: 4, korean: 4, thai: 4}), ids, true);
  assert.deepEqual(calls.map((call) => call.maxResultCount), [20, 20]);
  assert.deepEqual(ids.map(count), [1, 1, 1]);
});

test("Halal groups and groups without cuisines keep the engine's own requests", async () => {
  const spots = town({japanese: 0.1}).map((spot, index) => index % 2 ? spot : {...spot, types: [...spot.types, "halal_restaurant"]});
  const ids: CuisineId[] = ["japanese", "korean", "cafe_dessert"];
  assert.deepEqual((await generate(spots, ids, true, true)).calls, (await generate(spots, ids, false, true)).calls);
  const inner = new Town(spots);
  assert.equal(balancedGroupTransport(inner, [], false), inner);
});

test("a non-matching place can still outrank a distant cuisine match", async () => {
  const spots: Spot[] = [{cuisine: "other", km: 0.05, types: ["restaurant"]}, {cuisine: "japanese", km: 4.9, types: ["japanese_restaurant", "restaurant"]}, {cuisine: "japanese", km: 0.1, types: ["japanese_restaurant", "restaurant"]}];
  const {items, count} = await generate(spots, ["japanese"], true);
  assert.equal(count("other"), 1);
  assert.equal(items.length, 3);
});
