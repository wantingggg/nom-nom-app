/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {PublicRecommendationResponse, cuisineIds} from "../recommendation/index.js";
import {conversationReplies} from "./conversation-replies.js";
import {isRecommendationReference} from "./recommendation-reference.js";

const allowedCodes = new Set([
  "cuisine_structured_match", "cuisine_name_inference", "cuisine_not_supported",
  "distance_approximate", "budget_likely_within", "budget_possible",
  "budget_price_level_only", "budget_unavailable", "budget_likely_over",
  "google_rating", "google_rating_unavailable", "google_popularity",
  "google_popularity_unavailable", "google_listed_halal",
  "halal_status_unavailable",
]);

function object(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function keys(value: Record<string, unknown>, required: string[], optional: string[] = []): boolean {
  return required.every((key) => Object.prototype.hasOwnProperty.call(value, key)) &&
    Object.keys(value).every((key) => required.includes(key) || optional.includes(key));
}
const finite = (value: unknown): value is number =>
  typeof value === "number" && Number.isFinite(value);
const nullableString = (value: unknown): boolean => value === null || typeof value === "string";
const nullableNumber = (value: unknown): boolean => value === null || finite(value);
const strings = (value: unknown): boolean => Array.isArray(value) && value.every((x) => typeof x === "string");

function money(value: unknown): boolean {
  return value === null || (object(value) && keys(value, [], ["currencyCode", "units", "nanos"]) &&
    (value.currencyCode === undefined || nullableString(value.currencyCode)) &&
    (value.units === undefined || value.units === null || typeof value.units === "string" || finite(value.units)) &&
    (value.nanos === undefined || nullableNumber(value.nanos)));
}

function restaurant(value: unknown): value is Record<string, unknown> {
  if (!object(value) || !keys(value, ["placeId", "name", "formattedAddress", "latitude", "longitude", "primaryType", "types", "businessStatus", "rating", "userRatingCount", "priceRange", "priceLevel", "photoName", "photoAttributions", "openingHours"])) return false;
  if (typeof value.placeId !== "string" || !value.placeId ||
      !["name", "formattedAddress", "primaryType", "businessStatus", "priceLevel", "photoName"].every((key) => nullableString(value[key])) ||
      !finite(value.latitude) || value.latitude < -90 || value.latitude > 90 ||
      !finite(value.longitude) || value.longitude < -180 || value.longitude > 180 ||
      !(value.types === null || strings(value.types)) || !nullableNumber(value.rating) ||
      !nullableNumber(value.userRatingCount) || !Array.isArray(value.photoAttributions) ||
      !value.photoAttributions.every((a) => object(a) && keys(a, ["displayName", "uri"]) && typeof a.displayName === "string" && nullableString(a.uri))) return false;
  if ((finite(value.rating) && (value.rating < 0 || value.rating > 5)) ||
      (finite(value.userRatingCount) && (!Number.isInteger(value.userRatingCount) || value.userRatingCount < 0))) return false;
  if (value.priceRange !== null && !(object(value.priceRange) && keys(value.priceRange, [], ["startPrice", "endPrice"]) &&
      (value.priceRange.startPrice === undefined || money(value.priceRange.startPrice)) &&
      (value.priceRange.endPrice === undefined || money(value.priceRange.endPrice)))) return false;
  if (value.openingHours !== null && !(object(value.openingHours) && keys(value.openingHours, [], ["openNow", "nextOpenTime", "nextCloseTime", "weekdayDescriptions"]) &&
      (value.openingHours.openNow === undefined || value.openingHours.openNow === null || typeof value.openingHours.openNow === "boolean") &&
      (value.openingHours.nextOpenTime === undefined || nullableString(value.openingHours.nextOpenTime)) &&
      (value.openingHours.nextCloseTime === undefined || nullableString(value.openingHours.nextCloseTime)) &&
      (value.openingHours.weekdayDescriptions === undefined || value.openingHours.weekdayDescriptions === null || strings(value.openingHours.weekdayDescriptions)))) return false;
  return true;
}

function evidence(value: unknown, price: boolean): boolean {
  if (!object(value)) return false;
  if (!price) {
    return keys(value, ["cuisineId", "score", "kind", "matchedValue"]) &&
      cuisineIds.some((id) => id === value.cuisineId) && finite(value.score) && [0, 8, 10].includes(value.score) &&
      ["structured_type", "name_keyword", "none"].includes(String(value.kind)) && nullableString(value.matchedValue);
  }
  return keys(value, ["classification", "source", "budgetMyr", "lowerMyr", "upperMyr", "currencyCode", "confidence", "note"]) &&
    ["likely_within_budget", "possibly_within_budget", "likely_over_budget", "price_level_only", "price_unavailable"].includes(String(value.classification)) &&
    ["myr_price_range", "google_price_level", "none"].includes(String(value.source)) && finite(value.budgetMyr) &&
    nullableNumber(value.lowerMyr) && nullableNumber(value.upperMyr) && nullableString(value.currencyCode) &&
    ["high", "low", "unknown"].includes(String(value.confidence)) && typeof value.note === "string";
}

function knownExplanation(code: string, text: string, source: string): boolean {
  const fixed: Record<string, [string, string[]]> = {
    budget_likely_within: ["Google's approximate MYR price evidence is within the budget.", ["myr_price_range"]],
    budget_possible: ["Google's approximate MYR price range overlaps the budget.", ["myr_price_range"]],
    budget_price_level_only: ["Only Google's general price level is available; budget suitability is uncertain.", ["google_price_level"]],
    budget_likely_over: ["Google's approximate MYR price evidence is above the budget.", ["myr_price_range"]],
    budget_unavailable: ["Google price information is unavailable.", ["none"]],
    google_rating_unavailable: ["No Google rating is available.", ["none"]],
    google_popularity_unavailable: ["Google review count is unavailable.", ["none"]],
    google_listed_halal: ["Google-listed Halal; this is not JAKIM certification.", ["google_places_type"]],
    halal_status_unavailable: ["Halal status is unavailable from Google Places.", ["none"]],
  };
  if (fixed[code] !== undefined) return fixed[code][0] === text && fixed[code][1].includes(source);
  if (code === "google_rating") return source === "google_places_rating" && /^Google rating: \d+(?:\.\d)? out of 5\.$/.test(text);
  if (code === "google_popularity") return source === "google_places_user_rating_count" && /^\d+ Google ratings?\.$/.test(text);
  if (code === "distance_approximate") return source === "calculated_haversine" && /^\d+(?:\.\d)? km away by approximate straight-line distance\.$/.test(text);
  if (code === "cuisine_structured_match") return source === "google_places_type" && /^Google lists the category "[a-z0-9 ]+", which supports the [A-Za-z &/]+ preference\.$/.test(text);
  if (code === "cuisine_name_inference") return source === "curated_name_keyword" && /^The restaurant name contains the approved [A-Za-z &/]+ keyword "[a-z0-9 -]+"\.$/.test(text);
  return false;
}

/** Treat unsupported or official evidence as requiring a fresh search. */
export function safeStoredRecommendation(value: unknown): {
  recommendation: PublicRecommendationResponse | null;
  refreshRequired: boolean;
} {
  if (value === null || value === undefined) {
    return {recommendation: null, refreshRequired: false};
  }
  const reject = {recommendation: null, refreshRequired: true};
  if (isRecommendationReference(value)) return reject;
  if (!object(value) || !keys(value, ["status", "origin", "mainResults", "alternatives", "counts", "exclusionReasons", "retrievalWarnings", "error"]) || !Array.isArray(value.mainResults) ||
      !Array.isArray(value.alternatives) || !object(value.origin) ||
      !object(value.counts) || !object(value.exclusionReasons) ||
      !keys(value.origin, ["source", "latitude", "longitude"], ["label"]) ||
      !["gps", "selected_area", "map_position"].includes(String(value.origin.source)) ||
      !finite(value.origin.latitude) || value.origin.latitude < -90 || value.origin.latitude > 90 ||
      !finite(value.origin.longitude) || value.origin.longitude < -180 || value.origin.longitude > 180 ||
      !(value.origin.label === undefined || typeof value.origin.label === "string") ||
      !keys(value.counts, ["received", "eligible", "main", "alternatives", "excluded"]) ||
      !Object.values(value.counts).every((x) => Number.isInteger(x) && (x as number) >= 0) ||
      !Object.keys(value.exclusionReasons).every((x) => ["missing_place_id", "missing_coordinates", "unsupported_food_service_type", "business_closed", "cuisine_mismatch", "distance_exceeded", "rating_missing_or_below_minimum", "halal_evidence_missing", "opening_status_unknown", "not_open_now", "budget_not_supported"].includes(x)) ||
      !Object.values(value.exclusionReasons).every((x) => Number.isInteger(x) && (x as number) >= 0) ||
      !strings(value.retrievalWarnings) || !(value.retrievalWarnings as string[]).every((x) => ["google_nearby_radius_capped", "google_listed_halal_not_jakim_certification", "halal_type_discovery_not_exhaustive", "halal_verification_unavailable"].includes(x)) ||
      !["ranked", "unranked", "no_eligible_candidates", "priority_conflict",
        "ahp_solver_failure", "ahp_validation_failure"].includes(String(value.status)) ||
      !(value.error === null || (object(value.error) && keys(value.error, ["code", "message"]) && ["priority_conflict", "solver_failure", "validation_failure"].includes(String(value.error.code)) && typeof value.error.message === "string"))) return reject;
  const failure = ["priority_conflict", "ahp_solver_failure", "ahp_validation_failure"].includes(String(value.status));
  if (failure !== (value.error !== null) ||
      (value.status === "no_eligible_candidates" && (value.mainResults.length > 0 || value.alternatives.length > 0)) ||
      value.mainResults.some((item) => !object(item) || item.budgetGroup !== "main") ||
      value.alternatives.some((item) => !object(item) || item.budgetGroup !== "alternative")) return reject;
  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch (_) {
    return reject;
  }
  const safeText = serialized.split(
    "Google-listed Halal; this is not JAKIM certification.",
  ).join("").split("halal_verification_unavailable").join("")
    .split("google_listed_halal_not_jakim_certification").join("");
  if (/official|verif|certif|reviewer|gs:\/\/|\/Users\//i.test(safeText)) {
    return reject;
  }
  for (const item of [...value.mainResults, ...value.alternatives]) {
    if (!object(item) || !keys(item, ["restaurant", "cuisineEvidence", "priceAssessments", "distanceKm", "halalStatus", "budgetGroup", "topsisRank", "displayPosition", "relativeCloseness", "explanations", "caveats"]) || !restaurant(item.restaurant) ||
        (item.halalStatus !== "google_listed_halal" &&
         item.halalStatus !== "halal_unknown") ||
        !Array.isArray(item.explanations) || !Array.isArray(item.caveats) ||
        !Array.isArray(item.cuisineEvidence) || !Array.isArray(item.priceAssessments) ||
        !item.cuisineEvidence.every((x) => evidence(x, false)) ||
        !item.priceAssessments.every((x) => evidence(x, true)) ||
        !item.caveats.every((x) => ["rating_unavailable", "review_count_unavailable", "price_unavailable", "opening_hours_unavailable", "halal_status_unavailable"].includes(x)) ||
        !["main", "alternative"].includes(String(item.budgetGroup)) ||
        !Number.isInteger(item.displayPosition) || (item.displayPosition as number) < 1 ||
        !nullableNumber(item.distanceKm) || !nullableNumber(item.relativeCloseness) ||
        (finite(item.distanceKm) && item.distanceKm < 0) ||
        (finite(item.relativeCloseness) && (item.relativeCloseness < 0 || item.relativeCloseness > 1)) ||
        !(item.topsisRank === null || (Number.isInteger(item.topsisRank) && (item.topsisRank as number) >= 1))) {
      return reject;
    }
    const googleHalal = item.restaurant.primaryType === "halal_restaurant" ||
      (Array.isArray(item.restaurant.types) && item.restaurant.types.includes("halal_restaurant"));
    if ((item.halalStatus === "google_listed_halal") !== googleHalal ||
        (item.halalStatus === "halal_unknown") !== item.caveats.includes("halal_status_unavailable")) return reject;
    for (const explanation of item.explanations) {
      if (!object(explanation) || !keys(explanation, ["code", "text", "evidenceSource"]) || typeof explanation.code !== "string" ||
          !allowedCodes.has(explanation.code) ||
          typeof explanation.text !== "string" ||
          typeof explanation.evidenceSource !== "string" ||
          !knownExplanation(explanation.code, explanation.text, explanation.evidenceSource) ||
          (/certif|verif/i.test(explanation.text) &&
           explanation.text !== "Google-listed Halal; this is not JAKIM certification." &&
           explanation.text !== "Halal status is unavailable from Google Places.") ||
          (explanation.code === "google_listed_halal" &&
           (item.halalStatus !== "google_listed_halal" ||
            explanation.evidenceSource !== "google_places_type")) ||
          (explanation.code === "halal_status_unavailable" &&
           (item.halalStatus !== "halal_unknown" ||
            explanation.evidenceSource !== "none"))) return reject;
    }
    const halalCodes = item.explanations.filter((e: Record<string, unknown>) =>
      e.code === "google_listed_halal" || e.code === "halal_status_unavailable");
    if (halalCodes.length !== 1) return reject;
  }
  return {recommendation: value as unknown as PublicRecommendationResponse,
    refreshRequired: false};
}

/** Preserve only known fixed assistant history messages; never alter user text. */
export function safeHistoryText(role: string, text: string): string {
  if (role === "user") return text;
  const safe = new Set([
    "Restaurant recommendations are ready.",
    "No restaurants matched the mandatory requirements.",
    "The requested priorities conflict.",
    "New chat created.", "Chats loaded.", "Chat loaded.", "Chat deleted.",
    "How Nom Nom ranks restaurants", "Evidence limitation",
    "What the Match value means",
    "More information was requested.", "An explanation was provided.",
    "A request could not be completed.",
    "Earlier recommendations were reviewed.",
    "More restaurant recommendations are ready.",
    ...Object.values(conversationReplies),
  ]);
  return safe.has(text) ? text : "Earlier assistant message unavailable.";
}
