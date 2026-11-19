/* eslint-disable require-jsdoc */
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
