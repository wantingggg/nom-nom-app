/* eslint-disable require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {
  locationResolutionFieldMask,
  resolveNamedLocation,
} from "../src/assistant/location-resolver.js";
import {
  GooglePlacesPage,
  NearbySearchBody,
  PlacesTransport,
  TextSearchBody,
} from "../src/recommendation/retrieval/contracts.js";

function location(
  id: string,
  name: string,
  latitude: number,
  longitude: number,
  country = "MY",
): Record<string, unknown> {
  return {
    id,
    displayName: {text: name},
    formattedAddress: `${name}, Malaysia`,
    location: {latitude, longitude},
    types: ["point_of_interest"],
    addressComponents: [{shortText: country, types: ["country"]}],
  };
}

class LocationTransport implements PlacesTransport {
  textBody: TextSearchBody | null = null;
  fieldMask: string | null = null;
  constructor(private readonly places: unknown[]) {}
  async searchNearby(_body: NearbySearchBody): Promise<GooglePlacesPage> {
    void _body;
    throw new Error("Nearby Search is not used for location resolution.");
  }
  async searchText(
    body: TextSearchBody,
    fieldMask: string,
  ): Promise<GooglePlacesPage> {
    this.textBody = body;
    this.fieldMask = fieldMask;
    return {places: this.places};
  }
}

test("resolves a unique relevant Malaysian place with Place ID", async () => {
  const transport = new LocationTransport([
    location("sunway-id", "Sunway University", 3.068, 101.603),
    location("other-id", "Sunway Pyramid", 3.073, 101.607),
  ]);
  const result = await resolveNamedLocation("Sunway University", transport);
  assert.deepEqual(result, {
    status: "resolved",
    placeId: "sunway-id",
    origin: {
      source: "selected_area",
      latitude: 3.068,
      longitude: 101.603,
      label: "Sunway University",
    },
  });
  assert.equal(transport.textBody?.textQuery, "Sunway University, Malaysia");
  assert.equal(transport.textBody?.regionCode, "MY");
  assert.equal(transport.textBody?.locationBias, undefined);
  assert.equal(transport.fieldMask, locationResolutionFieldMask);
});

test("rejects foreign, malformed, and ambiguous locations", async () => {
  const nonMalaysia = new LocationTransport([
    location("foreign", "Central", 1, 2, "SG"),
  ]);
  assert.deepEqual(
    await resolveNamedLocation("Central", nonMalaysia),
    {status: "not_found"},
  );

  const ambiguous = new LocationTransport([
    location("one", "Central", 3.1, 101.1),
    location("two", "Central", 3.2, 101.2),
  ]);
  assert.deepEqual(
    await resolveNamedLocation("Central", ambiguous),
    {status: "ambiguous"},
  );
});

function area(id: string, name: string, latitude = 3.1, longitude = 101.6) {
  return {...location(id, name, latitude, longitude),
    types: ["locality", "political"]};
}

test("short forms and common spellings use one lookup for the full name", async () => {
  for (const [typed, full] of [
    ["KL", "Kuala Lumpur"], ["K.L.", "Kuala Lumpur"], ["kl", "Kuala Lumpur"],
    ["Kuala Lumpr", "Kuala Lumpur"], ["Kaula Lumpur", "Kuala Lumpur"],
    ["PJ", "Petaling Jaya"], ["Petaling Jya", "Petaling Jaya"],
    ["JB", "Johor Bahru"], ["Johor Baru", "Johor Bahru"],
    ["KK", "Kota Kinabalu"], ["Sunway", "Bandar Sunway"],
    ["Georgetown", "George Town"], ["Malacca", "Melaka"],
  ]) {
    const transport = new LocationTransport([area("area-id", full)]);
    let calls = 0;
    const result = await resolveNamedLocation(typed, {
      searchNearby: (body) => transport.searchNearby(body),
      searchText: (body, mask) => {
        calls += 1;
        return transport.searchText(body, mask);
      },
    });
    assert.equal(result.status, "resolved", typed);
    assert.equal(transport.textBody?.textQuery, `${full}, Malaysia`);
    assert.equal(calls, 1);
  }
});

test("an area short form never resolves to a business", async () => {
  const business = location("hotel", "PJ Hilton", 3.1, 101.6);
  const addressed = {...location("cafe", "Corner Cafe", 3.1, 101.6),
    formattedAddress: "Petaling Jaya, Malaysia"};
  const result = await resolveNamedLocation("PJ",
    new LocationTransport([business, addressed, area("pj", "Petaling Jaya")]));
  assert.equal(result.status === "resolved" && result.placeId, "pj");
  assert.deepEqual(await resolveNamedLocation("PJ",
    new LocationTransport([business, addressed])), {status: "not_found"});
  const sunway = await resolveNamedLocation("Sunway", new LocationTransport([
    location("mall", "Sunway Pyramid", 3.07, 101.6),
    area("town", "Bandar Sunway"),
  ]));
  assert.equal(sunway.status === "resolved" && sunway.placeId, "town");
});

test("Google's own spelling and duplicate district entries still resolve", async () => {
  const result = await resolveNamedLocation("Melaka", new LocationTransport([
    area("city", "Malacca City", 2.19, 102.25),
    area("district", "Melaka", 2.25, 102.3),
  ]));
  assert.equal(result.status === "resolved" && result.placeId, "city");
});

test("places outside the app's list work and real ambiguity still asks", async () => {
  const kampar = await resolveNamedLocation("Kampar",
    new LocationTransport([area("kampar", "Kampar", 4.3, 101.15)]));
  assert.equal(kampar.status, "resolved");
  const typo = await resolveNamedLocation("Semenyeh",
    new LocationTransport([area("semenyih", "Semenyih", 2.95, 101.84)]));
  assert.equal(typo.status, "resolved");
  assert.deepEqual(await resolveNamedLocation("Taman Melati",
    new LocationTransport([
      area("kl-one", "Taman Melati", 3.22, 101.72),
      area("jb-one", "Taman Melati", 1.5, 103.7),
    ])), {status: "ambiguous"});
});

interface FoundPlace {
  name: string;
  types: string[];
  address?: string;
  inArea?: string;
  town?: string;
  at?: [number, number];
}
const neighbourhood = ["sublocality_level_1", "sublocality", "political"];
const shop = ["establishment", "point_of_interest"];
const mall = ["shopping_mall", ...shop];
const railStop = ["tram_stop", "transit_stop", "transit_station"];

// A result shaped like Google's, whose address may omit the country.
function found(item: FoundPlace, index: number): Record<string, unknown> {
  const town = item.town ?? "Contoh Jaya";
  return {
    id: `place-${index}`,
    displayName: {text: item.name},
    formattedAddress: item.address ?? `${item.name}, ${town}, Selangor`,
    location: {latitude: item.at?.[0] ?? 3.07, longitude: item.at?.[1] ?? 101.59},
    types: item.types,
    addressComponents: [
      {longText: "Jalan Contoh"},
      ...(item.inArea === undefined ? [] :
        [{longText: item.inArea, types: neighbourhood}]),
      {longText: town, types: ["locality", "political"]},
      {longText: "Malaysia", shortText: "MY", types: ["country", "political"]},
    ],
  };
}

// The result as "label @place-index", or the reason for asking.
async function lookup(typed: string, items: FoundPlace[]) {
  const transport = new LocationTransport(items.map(found));
  let calls = 0;
  const outcomes: unknown[] = [];
  const result = await resolveNamedLocation(typed, {
    searchNearby: (body) => transport.searchNearby(body),
    searchText: (body, mask) => {
      calls += 1;
      return transport.searchText(body, mask);
    },
  }, undefined, (outcome) => outcomes.push(outcome));
  assert.equal(calls, 1, `${typed} uses exactly one search`);
  return {
    answer: result.status === "resolved" ?
      `${result.origin.label} @${result.placeId}` : result.status,
    sent: transport.textBody?.textQuery,
    outcomes,
  };
}

test("every way of typing a neighbourhood code gives the same answer", async () => {
  // SS 15 and USJ 10 are real; ZQ 47 does not exist, so no list can know it.
  for (const [code, google] of [["SS 15", "Ss 15"], ["USJ 10", "Usj 10"], ["ZQ 47", "ZQ47"]]) {
    for (const typed of [code, code.replace(" ", ""), code.replace(" ", "-"),
      code.toLowerCase(), ` ${code.replace(" ", "  ")} `]) {
      const result = await lookup(typed, [{name: google, types: neighbourhood}]);
      assert.equal(result.answer, `${google} @place-0`, typed);
      assert.equal(result.sent, `${code.replace(" ", "")}, Malaysia`);
    }
  }
  assert.equal((await lookup("Contoh-Indah", [{name: "Contoh Indah", types: neighbourhood}])).answer,
    "Contoh Indah @place-0");
  assert.equal((await lookup("SS15 Contoh Jaya", [{name: "Ss 15", types: neighbourhood}])).answer,
    "Ss 15 @place-0");
});

test("a number never matches part of another number", async () => {
  for (const [typed, other] of [["SS 2", "SS 20"], ["SS2", "SS 25"], ["SS 20", "SS 2"],
    ["SS 2", "SS 2A"], ["SS 15", "SS 1/5"], ["USJ 1", "USJ 10"],
    ["Section 14", "Section 15"], ["Section 1", "Section 14"],
    ["Taman Contoh 2", "Taman Contoh 3"]]) {
    assert.equal((await lookup(typed, [{name: other, types: neighbourhood}])).answer,
      "not_found", `${typed} is not ${other}`);
  }
  assert.equal((await lookup("SS2", [
    {name: "SS 20", types: neighbourhood}, {name: "SS 2", types: neighbourhood},
  ])).answer, "SS 2 @place-1");
  // A numbered name is not a misspelling of a listed town.
  assert.equal((await lookup("Petaling Jaya 2", [{name: "Petaling Jaya", types: neighbourhood}])).answer,
    "not_found");
});

test("a code without its own entry uses the area in Google's address", async () => {
  const bank = {name: "Bank - Taipan USJ 10", types: shop, inArea: "UEP"};
  const clinic = {name: "Klinik (USJ10)", types: shop, inArea: "Usj 10"};
  assert.equal((await lookup("USJ 10", [bank, clinic])).answer, "Usj 10 @place-1");
  // A business is not the neighbourhood, even when only one is found.
  assert.equal((await lookup("USJ 10", [bank])).answer, "not_found");
  assert.equal((await lookup("USJ 10", [clinic, {...clinic, town: "Bandar Lain"}])).answer,
    "ambiguous");
});

test("short forms need matching initials on Google's first result", async () => {
  for (const [typed, name, types] of [
    ["KLCC", "Kuala Lumpur City Centre", neighbourhood],
    ["K.L.C.C.", "Kuala Lumpur City Centre", neighbourhood],
    ["1U", "1 Utama Shopping Centre", mall],
    ["ZQW", "Zamrud Qasih Wangsa", neighbourhood],
  ] as [string, string, string[]][]) {
    assert.equal((await lookup(typed, [{name, types}])).answer, `${name} @place-0`, typed);
  }
  const area = {name: "Zamrud Qasih Wangsa", types: neighbourhood};
  // Not the first result, a different reading, or too short to be sure.
  assert.equal((await lookup("ZQW", [{name: "Kedai Lain", types: shop}, area])).answer, "not_found");
  assert.equal((await lookup("ZQW", [area, {name: "Zaba Qaseh Warisan", types: neighbourhood}])).answer,
    "ambiguous");
  assert.equal((await lookup("ZQ", [{name: "Zamrud Qasih", types: shop}])).answer, "not_found");
  assert.equal((await lookup("ZQ", [{name: "Zamrud Qasih", types: neighbourhood}])).answer,
    "Zamrud Qasih @place-0");
  assert.equal((await lookup("ZQW", [{...area, name: "Zamrud Qasih Mall", types: mall}])).answer,
    "not_found");
});

test("a station, mall or campus stays separate from its neighbourhood", async () => {
  const area = {name: "SS 15", types: neighbourhood};
  const station = {name: "SS 15", types: railStop, at: [3.076, 101.586] as [number, number]};
  const bus = {name: "SS 15", types: ["bus_stop", "transit_station"]};
  const courtyard = {name: "SS15 Courtyard", types: mall};
  const all = [area, station, courtyard];
  assert.equal((await lookup("SS15", all)).answer, "SS 15 @place-0");
  assert.equal((await lookup("SS15 LRT station", all)).answer, "SS 15 @place-1");
  assert.equal((await lookup("SS15 Courtyard", all)).answer, "SS15 Courtyard @place-2");
  assert.equal((await lookup("SS15 LRT", [area, bus])).answer, "not_found");
  assert.equal((await lookup("SS15", [station])).answer, "not_found");
  assert.equal((await lookup("Contoh Mall", [
    {name: "Contoh", types: neighbourhood}, {name: "Contoh", types: mall},
  ])).answer, "Contoh @place-1");
  assert.equal((await lookup("Contoh University", [
    {name: "Contoh University", types: ["university"]}, {name: "Contoh", types: neighbourhood},
  ])).answer, "Contoh University @place-0");
});

test("nearby but separate places are never merged", async () => {
  // Metres apart and equally good matches, so the user still decides.
  assert.equal((await lookup("Contoh Valley", [
    {name: "Contoh Valley Megamall", types: mall, at: [3.1176, 101.6774]},
    {name: "Contoh Valley Hotel", types: shop, at: [3.1177, 101.6775]},
  ])).answer, "ambiguous");
  assert.equal((await lookup("Contoh Valley", [
    {name: "Contoh Valley Megamall", types: mall},
  ])).answer, "Contoh Valley Megamall @place-0");
  assert.equal((await lookup("Contoh Uni", [
    {name: "Contoh University", types: ["university"]},
  ])).answer, "Contoh University @place-0");
});

test("the lookup outcome never contains location text", async () => {
  assert.deepEqual((await lookup("SS15", [{name: "Ss 15", types: neighbourhood}])).outcomes,
    [{status: "resolved", basis: "exact_name", resultCount: 1}]);
  assert.deepEqual((await lookup("Nowhere Contoh", [])).outcomes,
    [{status: "not_found", basis: "none", resultCount: 0}]);
});
