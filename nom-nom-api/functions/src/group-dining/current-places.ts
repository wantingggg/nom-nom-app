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
  googleMapsUri: string | null;
  photos: {name: string; googleMapsUri: string; attributions: {displayName: string; uri: string}[]}[];
  halalStatus: "officially_verified" | "google_listed_halal" | "halal_unknown";
}

export function currentGroupPlaces(apiKey: string, registry?: HalalVerificationRepository, fetcher: typeof fetch = fetch) {
  return async (id: string, signal: AbortSignal): Promise<CurrentGroupPlace | null> => {
    if (!/^[A-Za-z0-9_-]{5,300}$/.test(id)) return null;
    const url = new URL(`https://places.googleapis.com/v1/places/${encodeURIComponent(id)}`);
    url.searchParams.set("languageCode", "en");
    url.searchParams.set("regionCode", "MY");
    const response = await fetcher(url, {signal, headers: {"X-Goog-Api-Key": apiKey,
      "X-Goog-FieldMask": "id,displayName,formattedAddress,location,rating,primaryType,types,photos,googleMapsUri"}});
    if (!response.ok) return null;
    const data = await response.json() as {id?: unknown; displayName?: {text?: unknown};
      location?: {latitude?: unknown; longitude?: unknown}; types?: unknown;
      primaryType?: unknown; rating?: unknown; formattedAddress?: unknown;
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
      googleMapsUri: typeof data.googleMapsUri === "string" ? data.googleMapsUri : null, photos,
      halalStatus: official ? "officially_verified" : types.includes("halal_restaurant") ? "google_listed_halal" : "halal_unknown"};
  };
}
