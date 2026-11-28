/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {photoMetadata} from "../standard-recommendation/photo-metadata.js";
import {validateOfficialHalalVerification, HalalVerificationRepository} from "../recommendation/halal-verification.js";

export interface CurrentGroupPlace {
  placeId: string;
  name: string;
  address: string | null;
  latitude: number;
  longitude: number;
  types: string[];
  rating: number | null;
  userRatingCount?: number | null;
  priceLevel?: string | null;
  priceRange?: {startPrice: GroupMoney | null; endPrice: GroupMoney | null} | null;
  googleMapsUri: string | null;
  photos: {name: string; googleMapsUri: string; attributions: {displayName: string; uri: string}[]}[];
  halalStatus: "officially_verified" | "google_listed_halal" | "halal_unknown";
}

type GroupMoney = {currencyCode: string; units: string; nanos: number};

function money(value: unknown): GroupMoney | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const data = value as Record<string, unknown>;
  const units = typeof data.units === "string" ? data.units : typeof data.units === "number" && Number.isSafeInteger(data.units) ? String(data.units) : null;
  const nanos = data.nanos === undefined ? 0 : data.nanos;
  if (typeof data.currencyCode !== "string" || !/^[A-Z]{3}$/.test(data.currencyCode) ||
      units === null || !/^\d{1,12}$/.test(units) || typeof nanos !== "number" || !Number.isInteger(nanos) || nanos < 0 || nanos >= 1e9) return null;
  return {currencyCode: data.currencyCode, units, nanos};
}

function priceRange(value: unknown): CurrentGroupPlace["priceRange"] {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const data = value as Record<string, unknown>;
  const startPrice = money(data.startPrice); const endPrice = money(data.endPrice);
  if (!startPrice && !endPrice || startPrice && endPrice && startPrice.currencyCode !== endPrice.currencyCode) return null;
  return {startPrice, endPrice};
}

export function currentGroupPlaces(apiKey: string, registry?: HalalVerificationRepository, fetcher: typeof fetch = fetch) {
  return async (id: string, signal: AbortSignal): Promise<CurrentGroupPlace | null> => {
    if (!/^[A-Za-z0-9_-]{5,300}$/.test(id)) return null;
    const url = new URL(`https://places.googleapis.com/v1/places/${encodeURIComponent(id)}`);
    url.searchParams.set("languageCode", "en");
    url.searchParams.set("regionCode", "MY");
    const response = await fetcher(url, {signal, headers: {"X-Goog-Api-Key": apiKey,
      "X-Goog-FieldMask": "id,displayName,formattedAddress,location,rating,userRatingCount,priceLevel,priceRange,primaryType,types,photos,googleMapsUri"}});
    if (!response.ok) return null;
    const data = await response.json() as {id?: unknown; displayName?: {text?: unknown};
      location?: {latitude?: unknown; longitude?: unknown}; types?: unknown;
      primaryType?: unknown; rating?: unknown; userRatingCount?: unknown; priceLevel?: unknown; priceRange?: unknown; formattedAddress?: unknown;
      googleMapsUri?: unknown; photos?: unknown};
    if (data.id !== id || typeof data.displayName?.text !== "string" || !data.displayName.text.trim() ||
        typeof data.location?.latitude !== "number" || !Number.isFinite(data.location.latitude) || Math.abs(data.location.latitude) > 90 ||
        typeof data.location?.longitude !== "number" || !Number.isFinite(data.location.longitude) || Math.abs(data.location.longitude) > 180) return null;
    const types: string[] = Array.isArray(data.types) ? data.types.filter((value: unknown): value is string => typeof value === "string") : [];
    if (typeof data.primaryType === "string") types.push(data.primaryType);
    let official = false;
    if (registry) {
      try {
        const records = await registry.loadByPlaceIds([id]);
        official = validateOfficialHalalVerification(id, records.get(id), new Date()) !== null;
      } catch (_) {
        // Missing evidence is not certification.
      }
    }
    const photos = (Array.isArray(data.photos) ? data.photos : []).flatMap((value: unknown) => {
      const metadata = photoMetadata(value);
      const photo = value as {name?: unknown};
      return typeof photo?.name === "string" && metadata.source && metadata.authors.length > 0 ?
        [{name: photo.name, googleMapsUri: metadata.source, attributions: metadata.authors}] : [];
    });
    return {placeId: id, name: data.displayName.text, address: typeof data.formattedAddress === "string" ? data.formattedAddress : null,
      latitude: data.location.latitude, longitude: data.location.longitude, types: [...new Set(types)],
      rating: typeof data.rating === "number" && Number.isFinite(data.rating) && data.rating >= 0 && data.rating <= 5 ? data.rating : null,
      userRatingCount: typeof data.userRatingCount === "number" && Number.isSafeInteger(data.userRatingCount) && data.userRatingCount >= 0 ? data.userRatingCount : null,
      priceLevel: typeof data.priceLevel === "string" && ["PRICE_LEVEL_FREE", "PRICE_LEVEL_INEXPENSIVE", "PRICE_LEVEL_MODERATE", "PRICE_LEVEL_EXPENSIVE", "PRICE_LEVEL_VERY_EXPENSIVE"].includes(data.priceLevel) ? data.priceLevel : null,
      priceRange: priceRange(data.priceRange),
      googleMapsUri: typeof data.googleMapsUri === "string" ? data.googleMapsUri : null, photos,
      halalStatus: official ? "officially_verified" : types.includes("halal_restaurant") ? "google_listed_halal" : "halal_unknown"};
  };
}
