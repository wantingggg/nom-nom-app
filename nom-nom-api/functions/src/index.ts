import {defineSecret} from "firebase-functions/params";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";

const placesApiKey = defineSecret("PLACES_API_KEY");
const nearbySearchUrl =
  "https://places.googleapis.com/v1/places:searchNearby";

const nearbyFieldMask = [
  "places.id",
  "places.displayName",
  "places.formattedAddress",
  "places.location",
  "places.rating",
  "places.userRatingCount",
  "places.priceLevel",
  "places.priceRange",
  "places.photos",
  "places.primaryType",
  "places.types",
].join(",");

interface NearbySearchInput {
  latitude?: unknown;
  longitude?: unknown;
  radiusMeters?: unknown;
  maxResults?: unknown;
}

interface PhotoUrlInput {
  photoName?: unknown;
}

interface GooglePlace {
  id?: string;
  displayName?: {text?: string};
  formattedAddress?: string;
  location?: {latitude?: number; longitude?: number};
  rating?: number;
  userRatingCount?: number;
  priceLevel?: string;
  priceRange?: {
    startPrice?: GoogleMoney;
    endPrice?: GoogleMoney;
  };
  photos?: Array<{
    name?: string;
    authorAttributions?: Array<{displayName?: string}>;
  }>;
  primaryType?: string;
  types?: string[];
}

interface GoogleMoney {
  currencyCode?: string;
  units?: string | number;
  nanos?: number;
}

interface NearbySearchResponse {
  places?: GooglePlace[];
  error?: {message?: string; status?: string};
}

/**
 * Validates a numeric callable parameter.
 * @param {unknown} value Value supplied by the client.
 * @param {string} field Parameter name used in validation messages.
 * @param {number} minimum Lowest accepted value.
 * @param {number} maximum Highest accepted value.
 * @return {number} The validated numeric value.
 */
function requireNumber(
  value: unknown,
  field: string,
  minimum: number,
  maximum: number,
): number {
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new HttpsError("invalid-argument", `${field} must be a number.`);
  }

  if (value < minimum || value > maximum) {
    throw new HttpsError(
      "invalid-argument",
      `${field} must be between ${minimum} and ${maximum}.`,
    );
  }

  return value;
}

export const nearbyRestaurants = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 15,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "You must be signed in to search for restaurants.",
      );
    }

    const input = (request.data ?? {}) as NearbySearchInput;
    const latitude = requireNumber(input.latitude, "latitude", -90, 90);
    const longitude = requireNumber(input.longitude, "longitude", -180, 180);
    const radiusMeters = requireNumber(
      input.radiusMeters ?? 3000,
      "radiusMeters",
      100,
      50000,
    );
    const maxResults = requireNumber(
      input.maxResults ?? 20,
      "maxResults",
      1,
      20,
    );

    if (!Number.isInteger(maxResults)) {
      throw new HttpsError(
        "invalid-argument",
        "maxResults must be a whole number.",
      );
    }

    const response = await fetch(nearbySearchUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": placesApiKey.value(),
        "X-Goog-FieldMask": nearbyFieldMask,
      },
      body: JSON.stringify({
        includedTypes: [
          "restaurant",
          "cafe",
          "coffee_shop",
          "bakery",
          "dessert_shop",
        ],
        maxResultCount: maxResults,
        rankPreference: "DISTANCE",
        languageCode: "en",
        regionCode: "MY",
        locationRestriction: {
          circle: {
            center: {latitude, longitude},
            radius: radiusMeters,
          },
        },
      }),
    });

    const body = await response.json() as NearbySearchResponse;

    if (!response.ok) {
      logger.error("Places Nearby Search failed", {
        status: response.status,
        placesStatus: body.error?.status,
        message: body.error?.message,
      });
      throw new HttpsError(
        "internal",
        "Nearby restaurants could not be loaded. Please try again.",
      );
    }

    const restaurants = (body.places ?? []).flatMap((place) => {
      const placeLatitude = place.location?.latitude;
      const placeLongitude = place.location?.longitude;

      if (
        !place.id ||
        !place.displayName?.text ||
        typeof placeLatitude !== "number" ||
        typeof placeLongitude !== "number"
      ) {
        return [];
      }

      return [{
        id: place.id,
        name: place.displayName.text,
        address: place.formattedAddress ?? "",
        latitude: placeLatitude,
        longitude: placeLongitude,
        rating: place.rating ?? null,
        userRatingCount: place.userRatingCount ?? 0,
        priceLevel: place.priceLevel ?? null,
        priceRange: place.priceRange ?? null,
        photoName: place.photos?.[0]?.name ?? null,
        photoAttribution:
          place.photos?.[0]?.authorAttributions?.[0]?.displayName ?? null,
        primaryType: place.primaryType ?? null,
        types: place.types ?? [],
      }];
    });

    return {restaurants};
  },
);

export const restaurantPhotoUrl = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "You must be signed in to load restaurant photos.",
      );
    }

    const input = (request.data ?? {}) as PhotoUrlInput;
    if (
      typeof input.photoName !== "string" ||
      !/^places\/[^/]+\/photos\/[^/]+$/.test(input.photoName)
    ) {
      throw new HttpsError("invalid-argument", "Invalid photo resource name.");
    }

    const mediaUrl = new URL(
      `https://places.googleapis.com/v1/${input.photoName}/media`,
    );
    mediaUrl.searchParams.set("maxWidthPx", "800");
    mediaUrl.searchParams.set("maxHeightPx", "800");
    mediaUrl.searchParams.set("skipHttpRedirect", "true");

    const response = await fetch(mediaUrl, {
      headers: {"X-Goog-Api-Key": placesApiKey.value()},
    });
    const body = await response.json() as {
      photoUri?: string;
      error?: {message?: string; status?: string};
    };

    if (!response.ok || !body.photoUri) {
      logger.error("Places Photo request failed", {
        status: response.status,
        placesStatus: body.error?.status,
        message: body.error?.message,
      });
      throw new HttpsError(
        "internal",
        "The restaurant photo could not be loaded.",
      );
    }

    return {photoUrl: body.photoUri};
  },
);
