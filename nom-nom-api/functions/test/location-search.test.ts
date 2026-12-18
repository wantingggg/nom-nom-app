/* eslint-disable require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {resolveNamedLocation} from "../src/assistant/location-resolver.js";
import {handleLocationSearch} from "../src/location-search.js";
import {
  GooglePlacesPage,
  PlacesTransport,
} from "../src/recommendation/retrieval/contracts.js";
import {
  GooglePlacesClient,
} from "../src/recommendation/retrieval/google-places-client.js";

const area = ["sublocality_level_1", "sublocality", "political"];
const mall = ["shopping_mall", "point_of_interest", "establishment"];
const shop = ["point_of_interest", "establishment"];

function place(
  name: string,
  types: string[],
  options: {town?: string; state?: string; inArea?: string; at?: [number, number]; country?: string} = {},
): Record<string, unknown> {
  const {town = "Contoh Jaya", state = "Selangor", inArea, at = [3.07, 101.59], country = "MY"} = options;
  return {
    id: `${name}-${town}-${at.join()}`,
    displayName: {text: name},
    formattedAddress: `${name}, ${town}, ${state}`,
    location: {latitude: at[0], longitude: at[1]},
    types,
    addressComponents: [
      ...(inArea === undefined ? [] : [{longText: inArea, types: area}]),
      {longText: town, types: ["locality", "political"]},
      {longText: state, types: ["administrative_area_level_1", "political"]},
      {longText: "Country", shortText: country, types: ["country", "political"]},
    ],
  };
}

function places(results: unknown[]) {
  const sent: string[] = [];
  const transport: PlacesTransport = {
    searchNearby: async () => {
      throw new Error("Nearby Search is not used to find a location.");
    },
    searchText: async (body): Promise<GooglePlacesPage> => {
      sent.push(body.textQuery);
      return {places: results};
    },
  };
  return {sent, transport};
}

async function search(query: unknown, results: unknown[] = []) {
  const {sent, transport} = places(results);
  const outcomes: unknown[] = [];
  const {locations} = await handleLocationSearch(
    {authenticated: true, data: {query}},
    {transport: () => transport, onOutcome: (outcome) => outcomes.push(outcome)},
  );
  assert.equal(sent.length, 1, "one Google request for one search");
  return {locations, sent, outcomes, labels: locations.map((item) => `${item.name} | ${item.town}`)};
}

const codeIs = (code: string) => (error: {code?: string}) => error.code === code;

test("finds areas outside any list, with their town", async () => {
  for (const typed of ["SS15", "SS 15", " ss-15 "]) {
    const result = await search(typed, [place("Ss 15", area, {town: "Subang Jaya"})]);
    assert.deepEqual(result.locations, [{
      name: "Ss 15", town: "Subang Jaya, Selangor", latitude: 3.07, longitude: 101.59,
    }]);
  }
  // A town is not described by itself, and a territory is not repeated.
  assert.deepEqual((await search("Bentong", [
    place("Bentong", ["locality", "political"], {town: "Bentong", state: "Pahang"}),
  ])).labels, ["Bentong | Pahang"]);
  assert.deepEqual((await search("Zamrud Contoh", [place("Zamrud Contoh", area,
    {town: "Kuala Lumpur", state: "Federal Territory of Kuala Lumpur"})])).labels,
  ["Zamrud Contoh | Kuala Lumpur"]);
});

test("offers every place a name could mean, best first", async () => {
  assert.deepEqual((await search("Taman Contoh", [
    place("Taman Contoh", area, {town: "Kuala Lumpur", state: "Wilayah Persekutuan Kuala Lumpur"}),
    place("Taman Contoh", area, {town: "Johor Bahru", state: "Johor", at: [1.5, 103.7]}),
  ])).labels, ["Taman Contoh | Kuala Lumpur", "Taman Contoh | Johor Bahru, Johor"]);
  // Metres apart, but still the user's choice.
  assert.deepEqual((await search("Contoh Valley", [
    place("Contoh Valley Megamall", mall), place("Contoh Valley Hotel", shop),
    place("Kedai Lain", shop),
  ])).labels, ["Contoh Valley Megamall | Contoh Jaya, Selangor", "Contoh Valley Hotel | Contoh Jaya, Selangor"]);
  assert.deepEqual((await search("Contoh Valley", [
    place("Contoh Valley Station", ["train_station"]), place("Contoh Valley", area),
  ])).labels, ["Contoh Valley | Contoh Jaya, Selangor", "Contoh Valley Station | Contoh Jaya, Selangor"]);
});

test("never offers a different area, a business for an area code, or another country", async () => {
  assert.deepEqual((await search("SS2", [place("SS 20", area)])).labels, []);
  assert.deepEqual((await search("PJ", [place("PJ Hotel", shop)])).labels, []);
  assert.deepEqual((await search("Contoh", [place("Contoh", area, {country: "SG"})])).labels, []);
  const bank = place("Bank - Taipan USJ 10", shop, {inArea: "UEP"});
  const clinic = place("Klinik (USJ10)", shop, {inArea: "Usj 10", town: "Subang Jaya"});
  assert.deepEqual((await search("USJ 10", [bank, clinic, clinic])).labels,
    ["Usj 10 | Subang Jaya, Selangor"]);
  assert.deepEqual((await search("USJ 10", [bank])).labels, []);
  assert.deepEqual((await search("Nowhere Contoh")).locations, []);
});

test("the Assistant and location search agree on a clear place", async () => {
  for (const [typed, results] of [
    ["SS15", [place("Ss 15", area), place("SS15 Courtyard", mall)]],
    ["KLCC", [place("Kuala Lumpur City Centre", area)]],
    ["SS15 LRT station", [place("SS 15", area), place("SS 15", ["tram_stop", "transit_station"], {at: [3.076, 101.586]})]],
    ["USJ 10", [place("Klinik (USJ10)", shop, {inArea: "Usj 10"})]],
  ] as [string, unknown[]][]) {
    const resolved = await resolveNamedLocation(typed, places(results).transport);
    const [first] = (await search(typed, results)).locations;
    assert.equal(resolved.status, "resolved", typed);
    if (resolved.status === "resolved") {
      const {label, latitude, longitude} = resolved.origin;
      assert.deepEqual([first.name, first.latitude, first.longitude], [label, latitude, longitude]);
    }
  }
});

test("rejects signed-out and invalid requests before contacting Google", async () => {
  const unused = {transport: (): PlacesTransport => {
    throw new Error("Google must not be contacted.");
  }};
  await assert.rejects(handleLocationSearch({authenticated: false, data: {query: "SS15"}}, unused),
    codeIs("unauthenticated"));
  for (const data of [null, undefined, "SS15", {}, {query: 15}, {query: ["SS15"]},
    {query: ""}, {query: " a "}, {query: "!!!"}, {query: "a".repeat(101)}]) {
    await assert.rejects(handleLocationSearch({authenticated: true, data}, unused),
      codeIs("invalid-argument"), JSON.stringify(data));
  }
});

test("failures are safe to show and never reveal the key or Google's reply", async () => {
  const failing = (status: number) => handleLocationSearch({authenticated: true, data: {query: "SS15"}}, {
    transport: () => new GooglePlacesClient("secret-key", async () => ({
      ok: false, status, text: async () => "secret-key upstream detail",
    }), {retryDelayMs: 0}),
  });
  for (const [status, code] of [[403, "unavailable"], [429, "resource-exhausted"], [500, "unavailable"]] as const) {
    await assert.rejects(failing(status), (error: Error & {code?: string; details?: unknown}) =>
      error.code === code && error.details === undefined && !/secret|upstream/.test(error.message));
  }
  await assert.rejects(handleLocationSearch({authenticated: true, data: {query: "SS15"}}, {
    timeoutMs: 5,
    transport: () => ({
      searchNearby: async () => ({}),
      searchText: (_body, _mask, signal) => new Promise((_resolve, reject) =>
        signal?.addEventListener("abort", () => reject(signal.reason))),
    }),
  }), codeIs("deadline-exceeded"));
});

test("the reported outcome holds no location text", async () => {
  assert.deepEqual((await search("SS15", [place("Ss 15", area)])).outcomes,
    [{status: "resolved", basis: "exact_name", resultCount: 1}]);
});
