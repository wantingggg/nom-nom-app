/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {validateOfficialHalalVerification, HalalVerificationRepository} from "../recommendation/halal-verification.js";
import {RecommendationReference} from "./recommendation-reference.js";

export type HistoryTarget = {ordinal: number} | {name: string; intentAmbiguous?: boolean};
export interface CurrentPlace { id: string; name: string; types: string[]; rating?: number; priceLevel?: string;
  userRatingCount?: number; priceRangeMyr?: {start: number; end?: number}; location?: {latitude: number; longitude: number} }
export interface HistoryDependencies {
  details: (id: string, signal: AbortSignal) => Promise<CurrentPlace | null>;
  registry?: HalalVerificationRepository;
  timeoutMs?: number;
}

/** Recognize explicit questions only; other messages go through the normal interpreter. */
export function parseHistoryQuestion(message: string): HistoryTarget | null {
  const text = message.trim().replace(/[?.!]+$/, "").trim();
  const ordinalFollowup = text.match(/^(?:tell me more about|can you tell me more about|what about|why did you recommend|is)\s+the\s+(first|second)\s+restaurant(?:\s+you recommended earlier|\s+officially halal[- ]certified)?(?:[?.!]|$)/i);
  if (ordinalFollowup) {
    return {ordinal: ordinalFollowup[1].toLowerCase() === "first" ? 1 : 2};
  }
  if (/\b(other|another|instead|cheaper|different|recommendations|restaurants near)\b/i.test(text)) return null;
  if (/\bmore\b/i.test(text) && !/^tell me more about\s/i.test(text)) return null;
  const match = text.match(/^(?:why (?:did you |was |is )?(?:recommend(?:ed)? )?|tell me (?:more )?about |what about )(.+?)(?: recommended)?$/i) ??
    text.match(/^is (.+?) (?:still )?(?:officially )?halal(?: verified)?$/i);
  if (!match) return null;
  const target = match[1].replace(/^the\s+/i, "").trim();
  const ordinal = target.match(/^(first|second|third|fourth|fifth|\d+(?:st|nd|rd|th))(?:\s+(?:one|restaurant|option))?$/i);
  if (ordinal) {
    const word = ordinal[1].toLowerCase();
    const index = ({first: 1, second: 2, third: 3, fourth: 4, fifth: 5} as Record<string, number>)[word] ?? parseInt(word, 10);
    return Number.isSafeInteger(index) && index > 0 ? {ordinal: index} : null;
  }
  if (/^(?:this|that|it|the restaurant|restaurant)$/i.test(target) || target.length < 2 || target.length > 120) return null;
  return /^what about\s/i.test(text) ? {name: target, intentAmbiguous: true} : {name: target};
}

/**
 * The target the backend can answer without the interpreter: a position, or a
 * named Halal check. Any other wording ("What about Korean food?") only looks
 * like a restaurant name, so the interpreter decides.
 */
export function directHistoryTarget(message: string): HistoryTarget | null {
  const target = parseHistoryQuestion(message);
  return target === null || "ordinal" in target || /^\s*is\s/i.test(message) ? target : null;
}

export function ringgit(value: unknown): number | undefined {
  const money = value as {currencyCode?: unknown; units?: unknown; nanos?: unknown} | null | undefined;
  if (typeof money !== "object" || money === null || money.currencyCode !== "MYR") return undefined;
  const amount = Number(money.units ?? 0) + Number(money.nanos ?? 0) / 1e9;
  return Number.isFinite(amount) && amount >= 0 ? amount : undefined;
}

/** Transient facts for comparisons; invalid values are left out. */
function comparisonFacts(place: {userRatingCount?: unknown; priceRange?: unknown; location?: unknown}): Partial<CurrentPlace> {
  const range = place.priceRange as {startPrice?: unknown; endPrice?: unknown} | null | undefined;
  const start = ringgit(range?.startPrice);
  const end = ringgit(range?.endPrice);
  const point = place.location as {latitude?: unknown; longitude?: unknown} | null | undefined;
  return {
    ...(Number.isSafeInteger(place.userRatingCount) && place.userRatingCount as number >= 0 ?
      {userRatingCount: place.userRatingCount as number} : {}),
    ...(start === undefined ? {} : {priceRangeMyr: {start, ...(end === undefined ? {} : {end})}}),
    ...(typeof point?.latitude === "number" && Math.abs(point.latitude) <= 90 &&
      typeof point.longitude === "number" && Math.abs(point.longitude) <= 180 ?
      {location: {latitude: point.latitude, longitude: point.longitude}} : {}),
  };
}

export function googleHistoryDetails(apiKey: string, fetcher: typeof fetch = fetch): HistoryDependencies["details"] {
  return async (id, signal) => {
    const response = await fetcher(`https://places.googleapis.com/v1/places/${encodeURIComponent(id)}?languageCode=en&regionCode=MY`, {
      headers: {"X-Goog-Api-Key": apiKey, "X-Goog-FieldMask": "id,displayName,types,primaryType,rating,priceLevel,userRatingCount,priceRange,location"}, signal,
    });
    if (!response.ok) return null;
    const place = await response.json() as {id?: unknown; displayName?: {text?: unknown}; types?: unknown; primaryType?: unknown; rating?: unknown; priceLevel?: unknown; userRatingCount?: unknown; priceRange?: unknown; location?: unknown};
    if (place.id !== id || typeof place.displayName?.text !== "string" || !place.displayName.text.trim() ||
        (place.types !== undefined && (!Array.isArray(place.types) || !place.types.every((x: unknown) => typeof x === "string"))) ||
        (place.primaryType !== undefined && typeof place.primaryType !== "string")) return null;
    return {id, name: place.displayName.text.replace(/\s+/g, " ").trim(), types: [...(Array.isArray(place.types) ? place.types as string[] : []),
      ...(typeof place.primaryType === "string" ? [place.primaryType] : [])],
    ...(typeof place.rating === "number" && Number.isFinite(place.rating) && place.rating >= 0 && place.rating <= 5 ? {rating: place.rating} : {}),
    ...(typeof place.priceLevel === "string" && ["PRICE_LEVEL_FREE", "PRICE_LEVEL_INEXPENSIVE", "PRICE_LEVEL_MODERATE", "PRICE_LEVEL_EXPENSIVE", "PRICE_LEVEL_VERY_EXPENSIVE"].includes(place.priceLevel) ? {priceLevel: place.priceLevel} : {}),
    ...comparisonFacts(place)};
  };
}

/** Current provider facts are not historical ranking evidence. */
export function currentPlaceFacts(place: CurrentPlace): string[] {
  const cuisines = new Map(Object.entries({japanese_restaurant: "Japanese", korean_restaurant: "Korean", chinese_restaurant: "Chinese", indian_restaurant: "Indian", italian_restaurant: "Italian", thai_restaurant: "Thai", vietnamese_restaurant: "Vietnamese", malaysian_restaurant: "Malaysian"}));
  const labels = [...new Set(place.types.map((type) => cuisines.get(type)).filter((label): label is string => label !== undefined))];
  const prices = new Map(Object.entries({PRICE_LEVEL_FREE: "free", PRICE_LEVEL_INEXPENSIVE: "inexpensive", PRICE_LEVEL_MODERATE: "moderate", PRICE_LEVEL_EXPENSIVE: "expensive", PRICE_LEVEL_VERY_EXPENSIVE: "very expensive"}));
  return [
    ...(labels.length ? [`Google lists it as ${labels.join(" and ")}.`] : []),
    ...(typeof place.rating === "number" && Number.isFinite(place.rating) && place.rating >= 0 && place.rating <= 5 ? [`Its current Google rating is ${place.rating.toFixed(1)} out of 5.`] : []),
    ...(place.priceLevel && prices.has(place.priceLevel) ? [`Google currently lists its price category as ${prices.get(place.priceLevel)}.`] : []),
  ];
}

async function deadline<T>(operation: (signal: AbortSignal) => Promise<T>, ms: number): Promise<T> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([operation(controller.signal), new Promise<never>((_, reject) => {
      timer = setTimeout(() => {
        controller.abort(); reject(new Error("timeout"));
      }, ms);
    })]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/** Returns current facts only; never exposes registry fields or historical scores. */
export async function answerHistoryQuestion(
  reference: RecommendationReference, target: HistoryTarget, dependencies: HistoryDependencies, now: Date,
): Promise<{place?: CurrentPlace; official: boolean; google: boolean; registryUnavailable: boolean; problem?: string}> {
  const ids = [...reference.mainPlaceIds, ...reference.alternativePlaceIds];
  if ("name" in target && ids.length > 5) return {official: false, google: false, registryUnavailable: false, problem: "That list is a bit long for me to match a name safely. Could you tell me its position instead?"};
  const selected = "ordinal" in target ? ids.slice(target.ordinal - 1, target.ordinal) : ids.slice(0, 5);
  if (!selected.length) return {official: false, google: false, registryUnavailable: false, problem: "I couldn't find that position in your latest recommendations. Which one do you mean?"};
  let results: (CurrentPlace | null)[];
  try {
    results = await deadline((signal) => Promise.all(selected.map((id) => dependencies.details(id, signal))), dependencies.timeoutMs ?? 5000);
  } catch (_) {
    return {official: false, google: false, registryUnavailable: false, problem: "Sorry, I couldn't load the restaurant details just now. Please try again in a moment."};
  }
  if (results.some((place, index) => place === null || place.id !== selected[index])) return {official: false, google: false, registryUnavailable: false, problem: "Some restaurant details are unavailable right now, so I can't be sure which one you mean."};
  const normalize = (text: string) => text.toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
  if ("name" in target && normalize(target.name).length < 2) return {official: false, google: false, registryUnavailable: false, problem: "Could you tell me the restaurant's position in the list?"};
  const matches = (results as CurrentPlace[]).filter((place) => !("name" in target) || normalize(place.name).includes(normalize(target.name)));
  if (matches.length !== 1) return {official: false, google: false, registryUnavailable: false, problem: "I couldn't tell which restaurant you mean. Could you use its position in the list?"};
  const place = matches[0];
  let official = false;
  let registryUnavailable = dependencies.registry === undefined;
  if (dependencies.registry) {
    const registry = dependencies.registry;
    try {
      const records = await deadline(() => registry.loadByPlaceIds([place.id]), 2000);
      official = validateOfficialHalalVerification(place.id, records.get(place.id), now) !== null;
    } catch (_) {
      registryUnavailable = true;
    }
  }
  return {place, official, google: place.types.includes("halal_restaurant"), registryUnavailable};
}
