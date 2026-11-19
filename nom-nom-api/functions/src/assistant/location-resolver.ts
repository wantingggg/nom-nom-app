/* eslint-disable require-jsdoc, valid-jsdoc */
import {SearchOrigin} from "../recommendation/contracts.js";
import {PlacesTransport} from "../recommendation/retrieval/contracts.js";

export type NamedLocationResolution =
  | {status: "resolved"; origin: SearchOrigin; placeId: string}
  | {status: "ambiguous" | "not_found"};

export type NamedLocationResolver = (
  query: string,
  signal?: AbortSignal,
) => Promise<NamedLocationResolution>;

export const locationResolutionFieldMask = [
  "places.id",
  "places.displayName",
  "places.formattedAddress",
  "places.location",
  "places.addressComponents",
  "places.types",
].join(",");

function record(value: unknown): Record<string, unknown> | null {
  return typeof value === "object" && value !== null && !Array.isArray(value) ?
    value as Record<string, unknown> : null;
}

function text(value: unknown): string {
  if (typeof value === "string") return value.trim();
  const raw = record(value);
  return typeof raw?.text === "string" ? raw.text.trim() : "";
}

function normalized(value: string): string {
  return value.toLocaleLowerCase("en").replace(/[^a-z0-9]+/g, " ").trim();
}

function isMalaysia(place: Record<string, unknown>): boolean {
  if (Array.isArray(place.addressComponents)) {
    for (const value of place.addressComponents) {
      const component = record(value);
      const types = Array.isArray(component?.types) ? component.types : [];
      if (types.includes("country")) {
        return component?.shortText === "MY";
      }
    }
  }
  return /\bmalaysia\b/i.test(text(place.formattedAddress));
}

function relevance(place: Record<string, unknown>, query: string): number {
  const wanted = normalized(query);
  const name = normalized(text(place.displayName));
  const address = normalized(text(place.formattedAddress));
  if (wanted.length === 0) return 0;
  if (name === wanted) return 4;
  if (name.includes(wanted)) return 3;
  if (address.includes(wanted)) return 2;
  const tokens = wanted.split(" ").filter((token) => token.length > 1);
  return tokens.length > 0 && tokens.every(
    (token) => name.includes(token) || address.includes(token),
  ) ? 1 : 0;
}

/** Resolves one explicitly named Malaysian location without a GPS fallback. */
export async function resolveNamedLocation(
  query: string,
  transport: PlacesTransport,
  signal?: AbortSignal,
): Promise<NamedLocationResolution> {
  const response = await transport.searchText({
    textQuery: `${query}, Malaysia`,
    pageSize: 5,
    languageCode: "en",
    regionCode: "MY",
  }, locationResolutionFieldMask, signal);
  const candidates = (response.places ?? []).flatMap((value) => {
    const place = record(value);
    const location = record(place?.location);
    const latitude = location?.latitude;
    const longitude = location?.longitude;
    const placeId = typeof place?.id === "string" ? place.id.trim() : "";
    if (place === null || placeId.length === 0 ||
        typeof latitude !== "number" || !Number.isFinite(latitude) ||
        typeof longitude !== "number" || !Number.isFinite(longitude) ||
        !isMalaysia(place)) return [];
    const score = relevance(place, query);
    if (score === 0) return [];
    return [{place, placeId, latitude, longitude, score}];
  }).sort((left, right) => right.score - left.score);
  if (candidates.length === 0) return {status: "not_found"};
  if (candidates.length > 1 && candidates[0].score === candidates[1].score) {
    return {status: "ambiguous"};
  }
  const selected = candidates[0];
  return {
    status: "resolved",
    placeId: selected.placeId,
    origin: {
      source: "selected_area",
      latitude: selected.latitude,
      longitude: selected.longitude,
      label: text(selected.place.displayName) || query,
    },
  };
}
