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

/** Counts and rule names only: never the location text or a place. */
export interface LocationResolutionDiagnostic {
  status: NamedLocationResolution["status"];
  basis: "known_area" | "exact_name" | "area_component" | "initials" |
    "partial_name" | "none";
  resultCount: number;
}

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

/** Types of the smaller areas Google names inside a place's address. */
const neighbourhoodTypes = new Set([
  "sublocality", "sublocality_level_1", "sublocality_level_2", "neighborhood",
]);

/**
 * General words for a kind of place, with the Google types that prove it.
 * Google may name the "SS15 LRT station" only "SS 15", like the neighbourhood,
 * so the word must be checked against the type.
 */
const placeKinds = [
  {
    words: ["lrt", "mrt", "ktm", "monorail"],
    types: ["tram_stop", "light_rail_station", "subway_station",
      "train_station", "transit_station"],
    excluded: ["bus_stop", "bus_station"],
  },
  {
    words: ["station", "stesen"],
    types: ["transit_station", "tram_stop", "light_rail_station",
      "subway_station", "train_station", "bus_station", "bus_stop"],
    excluded: [],
  },
  {words: ["mall", "megamall"], types: ["shopping_mall"], excluded: []},
  {
    words: ["university", "universiti", "college", "kolej"],
    types: ["university"],
    excluded: [],
  },
  {
    words: ["airport"],
    types: ["airport", "international_airport"],
    excluded: [],
  },
  {words: ["hospital"], types: ["hospital", "general_hospital"], excluded: []},
];
const kindWords = new Set(placeKinds.flatMap((kind) => kind.words));
/** Words a short form usually leaves out, as in "1U". */
const descriptorWords = new Set([
  ...kindWords, "shopping", "centre", "center", "complex", "plaza",
]);
const connectingWords = new Set(["of", "and", "the", "dan"]);

function words(value: string): string[] {
  return normalized(value).split(" ").filter((word) => word.length > 0);
}

/**
 * Joins words so "SS15", "SS 15" and "SS-15" are equal. Two numbers stay
 * apart: "SS 1/5" is not "SS15".
 */
function joined(parts: readonly string[]): string {
  return parts.reduce((text, part) => text +
    (/\d$/.test(text) && /^\d/.test(part) ? " " : "") + part, "");
}

function key(value: string): string {
  return joined(words(value));
}

/** True when whole words of the text equal the phrase: never SS 2 in SS 20. */
function hasPhrase(text: string, phrase: string, unfinished = false): boolean {
  const parts = words(text);
  return phrase.length > 0 && parts.some((_, start) =>
    parts.slice(start).some((__, offset) => {
      const run = joined(parts.slice(start, start + offset + 1));
      // "Sunway Uni" is the start of "Sunway University".
      return run === phrase || (unfinished && phrase.length >= 5 &&
        run.startsWith(phrase) && /[a-z]$/.test(phrase) &&
        /^[a-z]+$/.test(run.slice(phrase.length)));
    }));
}

function digits(value: string): string {
  return (value.match(/\d+/g) ?? []).join(" ");
}

interface RequestedPlace {
  name: string;
  key: string;
  /** Kinds named by the user, such as a station; empty for a plain name. */
  kinds: typeof placeKinds;
  /** The name without those words. */
  core: string;
  /** A neighbourhood code of letters and a number, such as "USJ 10". */
  isCode: boolean;
}

function requestedPlace(name: string): RequestedPlace {
  const parts = words(name);
  const core = joined(parts.filter((word) =>
    !kindWords.has(word) && !connectingWords.has(word)));
  const whole = joined(parts);
  return {
    name,
    key: whole,
    kinds: core.length === 0 ? [] : placeKinds.filter((kind) =>
      kind.words.some((word) => parts.includes(word))),
    core,
    isCode: /^[a-z]{1,3}\d{1,3}[a-z]?$/.test(whole),
  };
}

function isRequestedKind(
  place: Record<string, unknown>,
  wanted: RequestedPlace,
): boolean {
  const types: unknown[] = Array.isArray(place.types) ? place.types : [];
  return wanted.kinds.length > 0 && wanted.kinds.every((kind) =>
    kind.types.some((type) => types.includes(type)) &&
    !kind.excluded.some((type) => types.includes(type)));
}

function relevance(
  place: Record<string, unknown>,
  wanted: RequestedPlace,
): number {
  if (wanted.key.length === 0) return 0;
  const name = text(place.displayName);
  const address = text(place.formattedAddress);
  if (key(name) === wanted.key) return 4;
  // "Malacca City" is the known area Melaka under another spelling.
  const known = canonicalLocation(name);
  if (known.isArea && key(known.name) === wanted.key) return 4;
  const requestedKind = isRequestedKind(place, wanted);
  if (requestedKind) {
    if (requestedPlace(name).core === wanted.core) return 4;
    if (hasPhrase(name, wanted.core)) return 3;
  }
  const plain = normalized(name);
  const asked = normalized(wanted.name);
  const typos = allowedTypos(Math.min(plain.length, asked.length));
  // A different number is a different place, not a spelling mistake.
  const misspelled = typos > 0 && digits(plain) === digits(asked) &&
    editDistance(plain, asked) <= typos;
  // The area around a station is not the station the user asked for.
  if (wanted.kinds.length > 0 && isArea(place)) return misspelled ? 2 : 0;
  if (hasPhrase(name, wanted.key)) return 3;
  if (hasPhrase(name, wanted.key, true) || hasPhrase(address, wanted.key) ||
      misspelled) return 2;
  if (wanted.kinds.length > 0 && !requestedKind) return 0;
  // A number stays with the word before it: "SS 2" is one part.
  const parts = words(wanted.name).reduce<string[]>((list, word) =>
    /^\d/.test(word) && list.length > 0 ?
      [...list.slice(0, -1), joined([list[list.length - 1], word])] :
      [...list, word], []).filter((part) => part.length > 1);
  return parts.length > 0 && parts.every((part) =>
    hasPhrase(name, part) || hasPhrase(address, part)) ? 1 : 0;
}

interface AddressArea {
  name: string;
  /** The town and state, which separate areas that share a name. */
  parent: string;
}

/** The neighbourhood in Google's own address that is exactly the one asked. */
function namedNeighbourhood(
  place: Record<string, unknown>,
  wanted: RequestedPlace,
): AddressArea | null {
  if (wanted.kinds.length > 0 || !Array.isArray(place.addressComponents)) {
    return null;
  }
  const components = place.addressComponents.flatMap((value) => {
    const component = record(value);
    return component === null ? [] : [{
      name: text(component.longText),
      types: Array.isArray(component.types) ? component.types : [],
    }];
  });
  const area = components.find((component) =>
    component.types.some((type) => neighbourhoodTypes.has(type)) &&
    key(component.name) === wanted.key);
  return area === undefined ? null : {
    name: area.name,
    parent: ["locality", "administrative_area_level_1"].map((type) => key(
      components.find((item) => item.types.includes(type))?.name ?? "",
    )).join("|"),
  };
}

/** The short form as plain letters ("K.L.C.C." is "klcc"), or null. */
function shortForm(wanted: RequestedPlace): string | null {
  const parts = words(wanted.name);
  return (parts.length === 1 || parts.every((part) => part.length === 1)) &&
    /^\d{0,2}[a-z]{1,5}$/.test(wanted.key) && wanted.key.length >= 2 ?
    wanted.key : null;
}

function hasInitials(name: string, short: string): boolean {
  const all = words(name);
  const main = all.filter((word) => !connectingWords.has(word));
  const trimmed = [...main];
  while (trimmed.length > 0 &&
      descriptorWords.has(trimmed[trimmed.length - 1])) trimmed.pop();
  return all.length > 1 && [all, main, trimmed].some((parts) =>
    parts.map((word) => /^\d/.test(word) ? word : word[0]).join("") === short);
}

interface LocationMatch {
  place: Record<string, unknown>;
  placeId: string;
  latitude: number;
  longitude: number;
  score: number;
}

type Selection = {
  basis: LocationResolutionDiagnostic["basis"];
  match: LocationMatch | null;
  label?: string;
  ambiguous?: boolean;
  /** Every equally good reading, for a screen where the user chooses. */
  options: LocationMatch[];
};

/** One candidate is an answer; several must be settled by the user. */
function only(
  matches: LocationMatch[],
  basis: LocationResolutionDiagnostic["basis"],
): Selection {
  return {
    basis,
    match: matches.length === 1 ? matches[0] : null,
    ambiguous: matches.length > 1,
    options: matches,
  };
}

function bestScored(matches: LocationMatch[]): LocationMatch[] {
  const best = Math.max(0, ...matches.map((match) => match.score));
  return best === 0 ? [] : matches.filter((match) => match.score === best);
}

/** A town or area from the existing list, under its full name. */
function selectKnownArea(
  found: LocationMatch[],
  corrected: boolean,
): Selection {
  // A known town or area must never resolve to a business that merely has the
  // name in its title or address ("PJ" is not a hotel).
  const matches = found.filter((match) => match.score > 0);
  const areas = matches.filter((match) => isArea(match.place));
  const tied = bestScored(areas.length > 0 ? areas : corrected ?
    matches.filter((match) => match.score === 4) : matches);
  const sameArea = tied.length > 1 && tied.every((match) =>
    isArea(match.place) && distanceKm(tied[0], match) <= sameAreaKm);
  return only(sameArea ? [tied[0]] : tied, "known_area");
}

/** Any other name: the strongest kind of Google evidence decides. */
function selectNamedPlace(
  found: LocationMatch[],
  wanted: RequestedPlace,
): Selection {
  const exact = found.filter((match) => match.score === 4);
  const exactAreas = exact.filter((match) => isArea(match.place));
  if (exactAreas.length > 0 && wanted.kinds.length === 0) {
    return only(exactAreas, "exact_name");
  }
  if (exact.length > 0 && !wanted.isCode) return only(exact, "exact_name");

  // Google has no entry for some neighbourhoods but names them in addresses.
  const inside = found.flatMap((match) => {
    const area = namedNeighbourhood(match.place, wanted);
    return area === null ? [] : [{match, area}];
  });
  if (inside.length > 0) {
    const oneArea = inside.every((item) =>
      item.area.parent === inside[0].area.parent);
    return {
      basis: "area_component",
      match: oneArea ? inside[0].match : null,
      label: inside[0].area.name,
      ambiguous: !oneArea,
      // One entry for each town that has an area with this name.
      options: inside.filter((item, index) => index === inside.findIndex(
        (other) => other.area.parent === item.area.parent,
      )).map((item) => item.match),
    };
  }

  // Only Google's first answer may explain a short form, and only when its
  // initials agree and no other result is an equally good reading.
  const short = shortForm(wanted);
  const top = found[0];
  if (short !== null && top !== undefined &&
      hasInitials(text(top.place.displayName), short)) {
    const topIsArea = isArea(top.place);
    const others = found.slice(1).filter((match) =>
      match.score >= 3 || hasInitials(text(match.place.displayName), short));
    const rivals = topIsArea ?
      others.filter((match) => isArea(match.place)) : others;
    // Two letters fit too many names unless Google found one area only.
    if (!/^[a-z]{2}$/.test(short) || (topIsArea && found.length === 1)) {
      return only([top, ...rivals], "initials");
    }
  }

  // A code must be an area: a bank in USJ 10 is not USJ 10.
  return only(bestScored(wanted.isCode ?
    found.filter((match) => isArea(match.place)) : found), "partial_name");
}

/** One lookup and its judged results, shared by the Assistant and search. */
async function lookUpLocation(
  query: string,
  transport: PlacesTransport,
  signal?: AbortSignal,
  onOutcome?: (diagnostic: LocationResolutionDiagnostic) => void,
): Promise<{
  known: ReturnType<typeof canonicalLocation>;
  wanted: RequestedPlace;
  found: LocationMatch[];
  selection: Selection;
}> {
  const known = canonicalLocation(query);
  const wanted = requestedPlace(known.name);
  // One spelling for every way of typing a code, so all give one answer.
  const searchText = wanted.isCode ? wanted.key.toUpperCase() : known.name;
  const response = await transport.searchText({
    textQuery: `${searchText}, Malaysia`,
    pageSize: 5,
    languageCode: "en",
    regionCode: "MY",
  }, locationResolutionFieldMask, signal);
  const places = response.places ?? [];
  const found = places.flatMap((value): LocationMatch[] => {
    const place = record(value);
    const location = record(place?.location);
    const latitude = location?.latitude;
    const longitude = location?.longitude;
    const placeId = typeof place?.id === "string" ? place.id.trim() : "";
    if (place === null || placeId.length === 0 ||
        typeof latitude !== "number" || !Number.isFinite(latitude) ||
        typeof longitude !== "number" || !Number.isFinite(longitude) ||
        !isMalaysia(place)) return [];
    return [{place, placeId, latitude, longitude,
      score: relevance(place, wanted)}];
  });
  const selection = known.isArea ?
    selectKnownArea(found, normalized(known.name) !== normalized(query)) :
    selectNamedPlace(found, wanted);
  const status = selection.match !== null ? "resolved" :
    selection.ambiguous === true ? "ambiguous" : "not_found";
  onOutcome?.({
    status,
    basis: status === "not_found" ? "none" : selection.basis,
    resultCount: places.length,
  });
  return {known, wanted, found, selection};
}

/**
 * Resolves one explicitly named Malaysian location without a GPS fallback.
 * Always one lookup: short forms and misspellings only change its text.
 */
export async function resolveNamedLocation(
  query: string,
  transport: PlacesTransport,
  signal?: AbortSignal,
  onOutcome?: (diagnostic: LocationResolutionDiagnostic) => void,
): Promise<NamedLocationResolution> {
  const {known, selection} =
    await lookUpLocation(query, transport, signal, onOutcome);
  const {match} = selection;
  if (match === null) {
    return {status: selection.ambiguous === true ? "ambiguous" : "not_found"};
  }
  return {
    status: "resolved",
    placeId: match.placeId,
    origin: {
      source: "selected_area",
      latitude: match.latitude,
      longitude: match.longitude,
      label: selection.label ?? (text(match.place.displayName) || known.name),
    },
  };
}

export interface NamedLocationOption {
  name: string;
  /** The town and state, or null when Google gives neither. */
  town: string | null;
  latitude: number;
  longitude: number;
}

/** The town and state in a place's address, without repeating its name. */
function townOf(place: Record<string, unknown>, name: string): string | null {
  const components = Array.isArray(place.addressComponents) ?
    place.addressComponents.map(record) : [];
  const named = (type: string): string => text(components.find((component) =>
    Array.isArray(component?.types) &&
    component.types.includes(type))?.longText);
  const town = [
    named("locality"), named("administrative_area_level_2"),
    named("sublocality_level_1"),
  ].find((value) => value.length > 0 && key(value) !== key(name)) ?? "";
  const state = named("administrative_area_level_1");
  // "Federal Territory of Kuala Lumpur" adds nothing to "Kuala Lumpur".
  const parts = [town, hasPhrase(state, key(town)) ||
    key(state) === key(name) ? "" : state].filter((part) => part.length > 0);
  return parts.length === 0 ? null : parts.join(", ");
}

/**
 * Lists the Malaysian places one name could mean, best first, so the user can
 * choose. Uses the same single lookup and rules as resolveNamedLocation.
 */
export async function searchNamedLocations(
  query: string,
  transport: PlacesTransport,
  signal?: AbortSignal,
  onOutcome?: (diagnostic: LocationResolutionDiagnostic) => void,
): Promise<NamedLocationOption[]> {
  const {known, wanted, found, selection} =
    await lookUpLocation(query, transport, signal, onOutcome);
  // Other places with the name are worth offering, but not for a listed town
  // or an area code, where they are only businesses inside it.
  const others = known.isArea || wanted.isCode ? [] :
    found.filter((match) => match.score >= 3);
  return [...new Set([...selection.options, ...others])].map((match) => {
    const name = selection.options.includes(match) &&
      selection.label !== undefined ? selection.label :
      text(match.place.displayName) || known.name;
    return {
      name,
      town: townOf(match.place, name),
      latitude: match.latitude,
      longitude: match.longitude,
    };
  });
}
