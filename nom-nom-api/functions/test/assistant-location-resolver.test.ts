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
