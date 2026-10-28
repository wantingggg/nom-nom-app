/* eslint-disable valid-jsdoc */
import {
  GoogleMoneyEvidence,
  GoogleOpeningHoursEvidence,
  GooglePriceRangeEvidence,
  RestaurantCandidate,
} from "../contracts.js";

type JsonObject = Record<string, unknown>;

/** Narrows an unknown Google response value to an object. */
function object(value: unknown): JsonObject | null {
  return typeof value === "object" && value !== null && !Array.isArray(value) ?
    value as JsonObject : null;
}

/** Preserves a finite numeric field, otherwise records it as unknown. */
function number(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

/** Preserves a string field, otherwise records it as unknown. */
function string(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value : null;
}

/** Preserves a string array without fabricating an empty category list. */
function strings(value: unknown): string[] | null {
  if (!Array.isArray(value)) return null;
  return value.filter((item): item is string => typeof item === "string");
}

/** Converts a Google Money object while retaining units in its source form. */
function money(value: unknown): GoogleMoneyEvidence | null {
  const raw = object(value);
  if (raw === null) return null;
  return {
    currencyCode: string(raw.currencyCode),
    units: typeof raw.units === "string" || typeof raw.units === "number" ?
      raw.units : null,
    nanos: number(raw.nanos),
  };
}

/** Converts Google price-range evidence without estimating missing bounds. */
function priceRange(value: unknown): GooglePriceRangeEvidence | null {
  const raw = object(value);
  if (raw === null) return null;
  return {
    startPrice: money(raw.startPrice),
    endPrice: money(raw.endPrice),
  };
}

/** Converts available current-opening evidence without assuming closed. */
function openingHours(value: unknown): GoogleOpeningHoursEvidence | null {
  const raw = object(value);
  if (raw === null) return null;
  return {
    openNow: typeof raw.openNow === "boolean" ? raw.openNow : null,
    nextOpenTime: string(raw.nextOpenTime),
    nextCloseTime: string(raw.nextCloseTime),
    weekdayDescriptions: strings(raw.weekdayDescriptions),
  };
}

/** Normalizes one Places API search result into Phase 1 candidate evidence. */
export function normalizeGooglePlace(value: unknown): RestaurantCandidate {
  const raw = object(value) ?? {};
  const location = object(raw.location);
  const displayName = object(raw.displayName);
  return {
    placeId: string(raw.id),
    name: string(displayName?.text),
    latitude: number(location?.latitude),
    longitude: number(location?.longitude),
    primaryType: string(raw.primaryType),
    types: strings(raw.types),
    businessStatus: string(raw.businessStatus),
    rating: number(raw.rating),
    userRatingCount: number(raw.userRatingCount),
    priceRange: priceRange(raw.priceRange),
    priceLevel: string(raw.priceLevel),
    formattedAddress: string(raw.formattedAddress),
    openingHours: openingHours(raw.currentOpeningHours),
  };
}
