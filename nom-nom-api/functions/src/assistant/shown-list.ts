/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {PublicRecommendationItem, PublicRecommendationResponse} from "../recommendation/index.js";
import {CurrentPlace, HistoryDependencies, ringgit} from "./history-followup.js";
import {
  AssistantConversationState,
  AssistantFirstDisplay,
  AssistantFollowup,
  AssistantGroundedExplanation,
  AssistantMoreResults,
  ComparisonMetric,
  ShownBatch,
  ShownListSegment,
  ShownListState,
  ShownReference,
} from "./contracts.js";
import {RecommendationReference} from "./recommendation-reference.js";

/** Cards per response; the app shows the same number. */
export const batchSize = 5;
/** Fresh Google lookups allowed for one question about a reopened list. */
export const maximumLookups = 5;
/** More than one further search and every widening up to 50 km can add. */
const maximumEarlierSegments = 8;

/** Ordered Place IDs of one separately ranked search, as far as shown. */
export interface ListSegment {
  generationId: string;
  placeIds: string[];
  batchSizes: number[];
}

export interface ShownEntry {
  /** 1-based position in everything shown for this search. */
  position: number;
  placeId: string;
  segment: number;
  batch: number;
}

export function referencePlaceIds(reference: RecommendationReference): string[] {
  return [...reference.mainPlaceIds, ...reference.alternativePlaceIds];
}

/** Shown positions from storage, or null when they cannot be trusted. */
function storedShown(value: {shown?: unknown; batchSizes?: unknown} | undefined, total: number): {shown: number[]; batchSizes: number[]} | null {
  const shown = value?.shown;
  const sizes = value?.batchSizes;
  if (!Array.isArray(shown) || !Array.isArray(sizes) || new Set(shown).size !== shown.length ||
      !shown.every((position) => Number.isSafeInteger(position) && position >= 0 && position < total) ||
      !sizes.every((size) => Number.isSafeInteger(size) && size > 0) ||
      sizes.reduce((sum, size) => sum + size, 0) !== shown.length) return null;
  return {shown: [...shown], batchSizes: [...sizes]};
}

/**
 * The shown part of the current reference. State from another generation (an
 * older backend, or a changed reference) counts as the first batch only.
 */
export function shownListFor(
  reference: RecommendationReference,
  state: AssistantConversationState,
): ShownListState {
  const total = referencePlaceIds(reference).length;
  const stored = state.shownList;
  const valid = stored?.generationId === reference.generationId ? storedShown(stored, total) : null;
  if (stored === undefined || valid === null) return firstShown(reference);
  const previous = Array.isArray(stored.previous) ? stored.previous.filter((item) =>
    typeof item?.messageId === "string" && typeof item.generationId === "string" &&
    storedShown(item, 100) !== null).slice(-maximumEarlierSegments) : [];
  return {
    generationId: reference.generationId,
    ...valid,
    ...(stored.extraSearchUsed === true ? {extraSearchUsed: true as const} : {}),
    ...(previous.length > 0 ? {previous} : {}),
  };
}

/** The first batch of a new reference: `display`, or simply its first five. */
export function firstShown(
  reference: RecommendationReference,
  display?: AssistantFirstDisplay,
): ShownListState {
  const total = referencePlaceIds(reference).length;
  const shown = display === undefined ?
    Array.from({length: Math.min(batchSize, total)}, (_, index) => index) :
    [...display.answer, ...display.list].sort((left, right) => left - right);
  return {generationId: reference.generationId, shown, batchSizes: shown.length > 0 ? [shown.length] : []};
}

export function earlierSegments(
  reference: RecommendationReference,
  list: ShownListState,
): ShownListSegment[] {
  return [...list.previous ?? [], {
    messageId: reference.messageId,
    generationId: reference.generationId,
    shown: list.shown,
    batchSizes: list.batchSizes,
  }].slice(-maximumEarlierSegments);
}

/** Numbers everything shown, oldest first; each search starts a new batch. */
export function shownEntries(segments: ListSegment[]): ShownEntry[] {
  const entries: ShownEntry[] = [];
  let batch = 0;
  segments.forEach((segment, index) => {
    let start = 0;
    for (const size of segment.batchSizes) {
      batch += 1;
      for (const placeId of segment.placeIds.slice(start, start + size)) {
        entries.push({position: entries.length + 1, placeId, segment: index, batch});
      }
      start += size;
    }
  });
  return entries;
}

/** 1-based places of `positions` within the main and alternative groups. */
export function groupRanks(
  reference: RecommendationReference,
  positions: number[],
): {main: number[]; alternative: number[]} {
  const split = reference.mainPlaceIds.length;
  return {
    main: positions.filter((position) => position < split).map((position) => position + 1),
    alternative: positions.filter((position) => position >= split).map((position) => position - split + 1),
  };
}

/**
 * The next restaurants of the current reference that were not shown yet, in
 * their original order, or null when all were. At most one batch.
 */
export function nextBatch(
  reference: RecommendationReference,
  shown: number[],
  requested = batchSize,
): AssistantMoreResults | null {
  const seen = new Set(shown);
  const positions = referencePlaceIds(reference).map((_, index) => index)
    .filter((position) => !seen.has(position)).slice(0, Math.min(requested, batchSize));
  if (positions.length === 0) return null;
  const ranks = groupRanks(reference, positions);
  return {
    positions,
    generationId: reference.generationId,
    mainPlaceIds: ranks.main.map((rank) => reference.mainPlaceIds[rank - 1]),
    alternativePlaceIds: ranks.alternative.map((rank) => reference.alternativePlaceIds[rank - 1]),
    mainRanks: ranks.main,
    alternativeRanks: ranks.alternative,
  };
}

function inBatch(entries: ShownEntry[], batch: ShownBatch | undefined): ShownEntry[] {
  if (batch === undefined) return entries;
  const last = entries[entries.length - 1]?.batch ?? 0;
  const wanted = batch === "latest" ? last : batch === "previous" ? last - 1 : batch;
  return entries.filter((entry) => entry.batch === wanted);
}

export type ResolvedReferences =
  | {entries: ShownEntry[]; names: string[]}
  | {problem: string};

/** Resolves positions only; names need details the server does not keep. */
export function resolveReferences(
  entries: ShownEntry[],
  followup: Pick<AssistantFollowup, "scope" | "references">,
): ResolvedReferences {
  const scoped = followup.scope === "latest_batch" ? inBatch(entries, "latest") :
    followup.scope === "previous_batch" ? inBatch(entries, "previous") : entries;
  if (scoped.length === 0) {
    return {problem: "I don't see an earlier batch in this list. Which restaurants do you mean?"};
  }
  if (followup.references.length === 0) return {entries: scoped, names: []};
  const chosen = new Map<string, ShownEntry>();
  const names: string[] = [];
  for (const reference of followup.references) {
    if (reference.kind === "name") {
      names.push(reference.text);
      continue;
    }
    const pool = reference.batch === undefined ? scoped : inBatch(entries, reference.batch);
    const picked = pickFrom(pool, reference);
    if (picked === null) {
      return {problem: pool.length === 0 ?
        "I can't find that batch in this list. Which restaurants do you mean?" :
        `I've only shown ${pool.length} restaurant${pool.length === 1 ? "" : "s"} there, so I can't find that position. Which one do you mean?`};
    }
    for (const entry of picked) chosen.set(entry.placeId, entry);
  }
  return {entries: [...chosen.values()], names};
}

function pickFrom(
  pool: ShownEntry[],
  reference: Exclude<ShownReference, {kind: "name"}>,
): ShownEntry[] | null {
  if (reference.kind === "range") {
    if (reference.count > pool.length) return null;
    return reference.from === "start" ? pool.slice(0, reference.count) :
      pool.slice(-reference.count);
  }
  const entry = reference.from === "start" ? pool[reference.index - 1] :
    pool[pool.length - reference.index];
  return entry === undefined ? null : [entry];
}

function normalizedName(value: string): string {
  return value.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
}

async function lookUp(
  ids: string[],
  history: HistoryDependencies,
): Promise<Map<string, CurrentPlace>> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), history.timeoutMs ?? 5000);
  const expired = new Promise<null>((resolve) => {
    controller.signal.addEventListener("abort", () => resolve(null), {once: true});
  });
  try {
    const places = await Promise.all(ids.map((id) => Promise.race([
      history.details(id, controller.signal).catch(() => null), expired,
    ])));
    return new Map(places.flatMap((place, index) =>
      place !== null && place.id === ids[index] ? [[place.id, place] as const] : []));
  } finally {
    clearTimeout(timer);
  }
}

const priceLevels = [
  "PRICE_LEVEL_FREE", "PRICE_LEVEL_INEXPENSIVE", "PRICE_LEVEL_MODERATE",
  "PRICE_LEVEL_EXPENSIVE", "PRICE_LEVEL_VERY_EXPENSIVE",
];
const priceLevelNames = ["free", "inexpensive", "moderate", "expensive", "very expensive"];

function distanceKm(
  from: {latitude: number; longitude: number},
  to: {latitude: number; longitude: number},
): number {
  const radians = (degrees: number) => degrees * Math.PI / 180;
  const a = Math.sin(radians(to.latitude - from.latitude) / 2) ** 2 +
    Math.cos(radians(from.latitude)) * Math.cos(radians(to.latitude)) *
    Math.sin(radians(to.longitude - from.longitude) / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.min(1, Math.sqrt(a)));
}

function joined(names: string[]): string {
  return names.length < 2 ? names.join("") :
    `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}`;
}

interface Measure {
  /** Sorts first when smaller. Elements compare in turn. */
  key: number[];
  label: string;
}

function best<T>(
  places: T[],
  measure: (place: T) => Measure | null,
): {winners: T[]; label: string; measured: T[]} | null {
  const measured = places.flatMap((place) => {
    const value = measure(place);
    return value === null ? [] : [{place, value}];
  });
  if (measured.length === 0) return null;
  const order = (left: Measure, right: Measure) => {
    for (let i = 0; i < left.key.length; i++) {
      if (left.key[i] !== right.key[i]) return left.key[i] - right.key[i];
    }
    return 0;
  };
  const sorted = [...measured].sort((left, right) => order(left.value, right.value));
  return {
    winners: sorted.filter((item) => order(item.value, sorted[0].value) === 0)
      .map((item) => item.place),
    label: sorted[0].value.label,
    measured: sorted.map((item) => item.place),
  };
}

const reviews = (place: CurrentPlace): Measure | null => place.userRatingCount === undefined ?
  null : {key: [-place.userRatingCount], label: `${place.userRatingCount.toLocaleString("en")} Google reviews`};
const rating = (place: CurrentPlace): Measure | null => place.rating === undefined ?
  null : {key: [-place.rating], label: `${place.rating.toFixed(1)} stars on Google`};
const rmPrice = (place: CurrentPlace): Measure | null => place.priceRangeMyr === undefined ? null : {
  key: [place.priceRangeMyr.start, place.priceRangeMyr.end ?? Number.MAX_SAFE_INTEGER],
  label: place.priceRangeMyr.end === undefined ? `from about RM${place.priceRangeMyr.start}` :
    `about RM${place.priceRangeMyr.start}–${place.priceRangeMyr.end}`,
};
const levelPrice = (place: CurrentPlace): Measure | null => {
  const level = priceLevels.indexOf(place.priceLevel ?? "");
  return level < 0 ? null : {key: [level], label: `Google price level: ${priceLevelNames[level]}`};
};

function missing(places: CurrentPlace[], measured: CurrentPlace[], what: string): string[] {
  const without = places.filter((place) => !measured.includes(place)).map((place) => place.name);
  return without.length === 0 ? [] : [`I left out ${joined(without)}, because ${what}.`];
}

function ranked(
  places: CurrentPlace[],
  measure: (place: CurrentPlace) => Measure | null,
  claim: string,
  unavailable: string,
): string[] {
  const result = best(places, measure);
  if (result === null) return [`I can't tell yet, because ${unavailable} for any of them.`];
  if (result.measured.length === 1 && places.length > 1) {
    return [`Only ${result.winners[0].name} has this information (${result.label}), so I can't compare them yet.`];
  }
  return [
    result.winners.length > 1 ? `${joined(result.winners.map((place) => place.name))} are tied (${result.label}).` :
      `${result.winners[0].name} ${claim} (${result.label}).`,
    ...missing(places, result.measured, unavailable),
  ];
}

/** Google's RM ranges and general price levels are never compared together. */
function comparesRinggit(places: CurrentPlace[]): boolean {
  const inRinggit = places.filter((place) => rmPrice(place) !== null).length;
  const byLevel = places.filter((place) => levelPrice(place) !== null).length;
  return inRinggit >= 2 || byLevel < 2 && inRinggit > 0;
}

function cheapest(places: CurrentPlace[]): string[] {
  const useRinggit = comparesRinggit(places);
  return ranked(places, useRinggit ? rmPrice : levelPrice, "looks the cheapest",
    useRinggit ? "Google has no RM price range" : "Google has no price information");
}

function facts(place: CurrentPlace, currentLocation?: {latitude: number; longitude: number}): string {
  const price = place.priceRangeMyr;
  const level = priceLevels.indexOf(place.priceLevel ?? "");
  return [
    place.name,
    `Google rating: ${place.rating === undefined ? "Unavailable" : `${place.rating.toFixed(1)} stars`}`,
    `Google reviews: ${place.userRatingCount?.toLocaleString("en") ?? "Unavailable"}`,
    price === undefined && level >= 0 ? `Google price level: ${priceLevelNames[level]}` :
      `Estimated price: ${price === undefined ? "Unavailable" : price.end === undefined ? `from RM${price.start}` : `RM${price.start}–${price.end}`}`,
    ...(currentLocation && place.location ?
      [`Distance: ${distanceKm(currentLocation, place.location).toFixed(1)} km from you, in a straight line`] : []),
  ].join("\n");
}

function placeOf(item: PublicRecommendationItem): CurrentPlace {
  const {restaurant} = item;
  const start = ringgit(restaurant.priceRange?.startPrice);
  const end = ringgit(restaurant.priceRange?.endPrice);
  return {
    id: restaurant.placeId, name: "", types: [],
    ...(restaurant.rating === null ? {} : {rating: restaurant.rating}),
    ...(restaurant.userRatingCount === null ? {} : {userRatingCount: restaurant.userRatingCount}),
    ...(restaurant.priceLevel === null ? {} : {priceLevel: restaurant.priceLevel}),
    ...(start === undefined ? {} : {priceRangeMyr: {start, ...(end === undefined ? {} : {end})}}),
  };
}

/**
 * What a new search shows first. A search that asked one question is answered
 * from every match, so its answer may come from below the first five; it then
 * takes one of the five places instead of returning in a later batch.
 */
export function firstDisplay(
  recommendation: PublicRecommendationResponse,
  metric?: ComparisonMetric,
  requested = batchSize,
): AssistantFirstDisplay {
  const items = [...recommendation.mainResults, ...recommendation.alternatives];
  const measured = items.map((item, position) => ({item, position, place: placeOf(item)}));
  const useRinggit = comparesRinggit(measured.map((entry) => entry.place));
  const result = best(measured, ({item, place}) =>
    metric === "most_reviews" ? reviews(place) :
      metric === "highest_rating" ? rating(place) :
        metric === "cheapest" ? (useRinggit ? rmPrice : levelPrice)(place) :
          metric === "nearest" && item.distanceKm !== null ? {key: [Math.round(item.distanceKm * 10)], label: ""} :
            metric === "best_match" && item.topsisRank !== null ? {key: [item.topsisRank], label: ""} : null);
  const size = Math.min(requested, batchSize);
  const winners = (result?.winners ?? []).map((entry) => entry.position)
    .sort((left, right) => left - right).slice(0, size);
  const others = measured.map((entry) => entry.position).filter((position) => !winners.includes(position));
  return {
    answer: winners.filter((position) => position >= size),
    list: [...winners.filter((position) => position < size), ...others.slice(0, size - winners.length)]
      .sort((left, right) => left - right),
  };
}

export type FreshAnswer =
  | {explanation: AssistantGroundedExplanation}
  | {problem: string};

/**
 * Compares a list whose details the app no longer holds. Uses current Google
 * details for at most `maximumLookups` restaurants and the saved order; never
 * an earlier Match score, distance or reason.
 */
export async function compareWithFreshDetails(
  segments: ListSegment[],
  followup: AssistantFollowup,
  history: HistoryDependencies,
  currentLocation?: {latitude: number; longitude: number},
): Promise<FreshAnswer> {
  const all = shownEntries(segments);
  const resolved = resolveReferences(all, followup);
  if ("problem" in resolved) return resolved;
  let selected = resolved.entries;
  const places = new Map<string, CurrentPlace>();
  if (resolved.names.length > 0) {
    if (all.length > maximumLookups) {
      return {problem: "That list is a bit long for me to match names safely. Could you use positions instead, such as the second and fourth?"};
    }
    for (const [id, place] of await lookUp(all.map((entry) => entry.placeId), history)) places.set(id, place);
    if (places.size < all.length) return {problem: "Some restaurant details are unavailable right now, so I can't be sure about that name. Could you use its position in the list?"};
    for (const name of resolved.names) {
      const wanted = normalizedName(name);
      const matches = all.filter((entry) => wanted.length > 1 &&
        normalizedName(places.get(entry.placeId)?.name ?? "").includes(wanted));
      if (matches.length !== 1) {
        return {problem: matches.length === 0 ? `I can't find "${name}" in the restaurants I showed you. Which one do you mean?` :
          `More than one restaurant matches "${name}". Could you use its position in the list?`};
      }
      if (!selected.includes(matches[0])) selected = [...selected, matches[0]];
    }
  }
  const metric = followup.metric ?? "overview";
  if (metric === "nearest" && currentLocation === undefined || metric === "nearest" && followup.distanceFrom === "search_area") {
    return {problem: followup.distanceFrom === "search_area" ?
      "Saved chats don't keep the point I searched from, so I can't measure from there any more. I can check which is nearest to you, or we can start a new search there." :
      "I don't have a reliable current location, so I can't tell which is nearest to you. Could you check your location access, or pick an area for a new search?"};
  }
  const total = selected.length;
  if (metric === "best_match") {
    // The saved order is Nom Nom's own; its first entry needs one lookup.
    selected = segments.flatMap((_, index) => selected
      .filter((entry) => entry.segment === index)
      .sort((left, right) => left.position - right.position).slice(0, 1));
  }
  selected = selected.slice(0, maximumLookups);
  const needed = selected.map((entry) => entry.placeId).filter((id) => !places.has(id));
  for (const [id, place] of await lookUp(needed, history)) places.set(id, place);
  const found = selected.flatMap((entry) => {
    const place = places.get(entry.placeId);
    return place === undefined ? [] : [place];
  });
  if (found.length === 0) return {problem: "Sorry, I couldn't load the restaurant details just now. Please try again in a moment."};
  const points = metric === "best_match" ? found.length === 1 ?
    [`${found[0].name} came first in Nom Nom's original order${total > 1 ? ` of the ${total} restaurants compared` : ""}.`] :
    [...found.map((place, index) => `${place.name} came first in ${index === 0 ? "the original search" : "a later search"}.`),
      "Those searches were ranked separately, so their order can't be compared."] :
    metric === "most_reviews" ? ranked(found, reviews, "has the most reviews", "Google has no review count") :
      metric === "highest_rating" ? ranked(found, rating, "has the highest rating", "Google has no rating") :
        metric === "cheapest" ? cheapest(found) :
          metric === "nearest" ? ranked(found, (place) => {
            if (currentLocation === undefined || place.location === undefined) return null;
            const km = distanceKm(currentLocation, place.location);
            return {key: [Math.round(km * 10)], label: `${km.toFixed(1)} km in a straight line from your current location`};
          }, "is the nearest to you", "its position is unavailable") :
            found.map((place) => facts(place, currentLocation));
  if (found.length < selected.length) {
    points.push(`Current details were unavailable for ${selected.length - found.length} of them.`);
  }
  if (metric !== "best_match" && total > selected.length) {
    points.push(`In an earlier chat I can check ${maximumLookups} places at a time, so this covers ${selected.length} of the ${total} you asked about.`);
  }
  points.push(metric === "best_match" ? "The original Match scores aren't kept once a chat is reopened." :
    "These are current Google details, so they may differ from when I first suggested these places.");
  return {explanation: {
    kind: "comparison",
    title: metric === "overview" ? "Let's take a closer look" : "Here's what I found",
    points,
    placeId: null,
  }};
}
