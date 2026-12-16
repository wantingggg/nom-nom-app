/* eslint-disable require-jsdoc, valid-jsdoc */
import {SearchOrigin} from "../recommendation/contracts.js";
import {PlacesTransport} from "../recommendation/retrieval/contracts.js";
import {
  allowedTypos,
  canonicalLocation,
  editDistance,
  normalizedLocation as normalized,
} from "./location-aliases.js";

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

const areaTypes = new Set([
  "locality", "sublocality", "sublocality_level_1", "neighborhood",
  "administrative_area_level_1", "administrative_area_level_2",
  "administrative_area_level_3", "postal_town", "colloquial_area",
]);

/** Google may list one town twice, as a city and as its district. */
const sameAreaKm = 30;

function distanceKm(
  left: {latitude: number; longitude: number},
  right: {latitude: number; longitude: number},
): number {
  const radians = Math.PI / 180;
  const x = (right.longitude - left.longitude) * radians *
    Math.cos((left.latitude + right.latitude) / 2 * radians);
  const y = (right.latitude - left.latitude) * radians;
  return Math.sqrt(x * x + y * y) * 6371;
}

function isArea(place: Record<string, unknown>): boolean {
  return Array.isArray(place.types) &&
    place.types.some((type) => areaTypes.has(type));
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
  // "Malacca City" is the known area Melaka under another spelling.
  const known = canonicalLocation(text(place.displayName));
  if (known.isArea && normalized(known.name) === wanted) return 4;
  if (name.includes(wanted)) return 3;
  if (address.includes(wanted)) return 2;
  const typos = allowedTypos(Math.min(name.length, wanted.length));
  if (typos > 0 && editDistance(name, wanted) <= typos) return 2;
  const tokens = wanted.split(" ").filter((token) => token.length > 1);
  return tokens.length > 0 && tokens.every(
    (token) => name.includes(token) || address.includes(token),
  ) ? 1 : 0;
}

/**
 * Resolves one explicitly named Malaysian location without a GPS fallback.
 * Always one lookup: short forms and misspellings only change its text.
 */
export async function resolveNamedLocation(
  query: string,
  transport: PlacesTransport,
  signal?: AbortSignal,
): Promise<NamedLocationResolution> {
  const wanted = canonicalLocation(query);
  const response = await transport.searchText({
    textQuery: `${wanted.name}, Malaysia`,
    pageSize: 5,
    languageCode: "en",
    regionCode: "MY",
  }, locationResolutionFieldMask, signal);
  const matches = (response.places ?? []).flatMap((value) => {
    const place = record(value);
    const location = record(place?.location);
    const latitude = location?.latitude;
    const longitude = location?.longitude;
    const placeId = typeof place?.id === "string" ? place.id.trim() : "";
    if (place === null || placeId.length === 0 ||
        typeof latitude !== "number" || !Number.isFinite(latitude) ||
        typeof longitude !== "number" || !Number.isFinite(longitude) ||
        !isMalaysia(place)) return [];
    const score = relevance(place, wanted.name);
    if (score === 0) return [];
    return [{place, placeId, latitude, longitude, score}];
  }).sort((left, right) => right.score - left.score);
  // A known town or area must never resolve to a business that merely has the
  // name in its title or address ("PJ" is not a hotel).
  const areas = matches.filter((match) => isArea(match.place));
  const exact = matches.filter((match) => match.score === 4);
  const corrected = normalized(wanted.name) !== normalized(query);
  const candidates = !wanted.isArea ? matches :
    areas.length > 0 ? areas : corrected ? exact : matches;
  if (candidates.length === 0) return {status: "not_found"};
  const tied = candidates.filter((item) => item.score === candidates[0].score);
  const sameArea = wanted.isArea && tied.every((item) =>
    isArea(item.place) && distanceKm(candidates[0], item) <= sameAreaKm);
  if (tied.length > 1 && !sameArea) {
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
      label: text(selected.place.displayName) || wanted.name,
    },
  };
}
