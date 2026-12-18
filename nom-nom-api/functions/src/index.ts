import {defineSecret} from "firebase-functions/params";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {onSchedule} from "firebase-functions/v2/scheduler";
import * as logger from "firebase-functions/logger";
import {getApps, initializeApp} from "firebase-admin/app";
import {getAuth} from "firebase-admin/auth";
import {getFirestore} from "firebase-admin/firestore";
import {handleAccountDeletion} from "./account-deletion.js";
import {
  GooglePlacesClient,
  FirestoreHalalVerificationRepository,
} from "./recommendation/index.js";
import {
  GooglePlacesClient as StandardGooglePlacesClient,
  RecommendationProfileError,
  RecommendationRetrievalError,
  RecommendationValidationError,
  orchestrateRecommendation,
} from "./standard-recommendation/index.js";
import {toPublicRecommendationResponse}
  from "./standard-recommendation/public-response.js";
import {photoMetadata} from "./standard-recommendation/photo-metadata.js";
import {handleRestaurantAutocomplete} from "./place-autocomplete.js";
import {handleLocationSearch} from "./location-search.js";
import {googleHistoryDetails} from "./assistant/history-followup.js";
import {
  groupOperation,
  leaveActiveGroupForAccountDeletion,
} from "./group-dining/operations.js";
import {cleanupClosedGroups} from "./group-dining/cleanup.js";
import {cleanupExpiredAssistantSessions} from "./assistant/cleanup.js";
import {generateGroupRecommendations, readGroupRecommendationCards,
  readGroupRecommendationStatus}
  from "./group-dining/recommendations.js";
import {currentGroupPlaces} from "./group-dining/current-places.js";
import {assistantVotingOperation} from "./group-dining/assistant-operations.js";
import {notificationOperation} from "./notifications/operations.js";
import {
  essentialPlaceFields, malformedPlaceDetails, placeDetailsFailure,
} from "./place-details-errors.js";
import {
  AssistantRequestValidationError,
  AssistantSessionConflictError,
  AssistantSessionNotFoundError,
  AssistantTurnFailure,
  FirestoreAssistantSessionRepository,
  VertexAssistantInterpretationTransport,
  DEFAULT_ASSISTANT_LOCATION,
  DEFAULT_ASSISTANT_MODEL,
  VertexAssistantDiagnostic,
  assistantProcessingDiagnostic,
  resolveNamedLocation,
  orchestrateAssistantTurn,
} from "./assistant/index.js";

import {groupVoteOperation, readGroupSelectionStatus, selectGroupRestaurant}
  from "./group-dining/voting.js";

const placesApiKey = defineSecret("PLACES_API_KEY");
const adminApp = getApps()[0] ?? initializeApp();
const adminAuth = getAuth(adminApp);
const firestore = getFirestore(adminApp);
/**
 * Phase 3F historical recommendation references (Place IDs only). Off unless
 * exactly "true"; production activation needs a separate policy decision.
 */
const assistantHistoryReferences =
  process.env.ASSISTANT_HISTORY_REFERENCES_ENABLED === "true";
const assistantSessions = new FirestoreAssistantSessionRepository(
  firestore,
  undefined,
  {historyReferences: assistantHistoryReferences},
);
const halalVerifications = new FirestoreHalalVerificationRepository(firestore);

export const cleanupClosedGroupsV1 = onSchedule(
  {region: "asia-southeast1", schedule: "every 24 hours", maxInstances: 1},
  async () => {
    const report = await cleanupClosedGroups(firestore);
    logger.info("Closed group cleanup finished", report);
  },
);

/**
 * Daily Assistant session cleanup. Destructive only when
 * ASSISTANT_SESSION_CLEANUP_MODE is exactly "delete"; otherwise a dry run
 * that verifies candidates and logs counts without writing anything.
 */
export const cleanupExpiredAssistantSessionsV1 = onSchedule(
  {region: "asia-southeast1", schedule: "every 24 hours", maxInstances: 1,
    timeoutSeconds: 300},
  async () => {
    const dryRun = process.env.ASSISTANT_SESSION_CLEANUP_MODE !== "delete";
    const report = await cleanupExpiredAssistantSessions(firestore, {dryRun});
    logger.info("Assistant session cleanup finished", report);
  },
);

export const groupDiningV1 = onCall({region: "asia-southeast1"}, async (
  request,
) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Please sign in.");
  const rawName = request.auth.token.name;
  const name = typeof rawName === "string" && rawName.trim() ?
    rawName.trim().slice(0, 60) : "Member";
  const sixDigits = process.env.GROUP_INVITATION_SIX_DIGIT_ENABLED === "true";
  const membershipWritesEnabled =
    process.env.GROUP_MEMBERSHIP_WRITES_ENABLED === "true";
  return groupOperation(firestore, request.auth.uid, name, request.data,
    undefined, undefined, sixDigits, membershipWritesEnabled);
});

export const groupVotingV1 = onCall(
  {region: "asia-southeast1", secrets: [placesApiKey]}, async (request) => {
    const uid = request.auth?.uid ?? null;
    if (["assistantContext", "selectAssistant", "revalidateAssistant",
      "readAssistantPlace", "assistantFeature",
    ].includes(request.data?.action)) {
      // Same flag as assistantTurnV1, so stored message references
      // authorize earlier recommendations only when both are enabled.
      return assistantVotingOperation(firestore, uid, request.data,
        true,
        currentGroupPlaces(placesApiKey.value(), halalVerifications),
        {historyReferences: assistantHistoryReferences});
    }
    if (request.data?.action === "status") {
      return readGroupSelectionStatus(firestore, uid, request.data, true);
    }
    if (request.data?.action === "select") {
      return selectGroupRestaurant(firestore, uid, request.data);
    }
    return groupVoteOperation(firestore, uid, request.data, true);
  },
);

export const groupRecommendationsV1 = onCall(
  {region: "asia-southeast1", secrets: [placesApiKey],
    timeoutSeconds: 30, maxInstances: 3},
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in.");
    }
    const data = request.data;
    if (!data || typeof data !== "object" || Array.isArray(data) ||
        typeof data.groupId !== "string") {
      throw new HttpsError("invalid-argument", "Invalid group request.");
    }
    if (data.action === "read") {
      return readGroupRecommendationCards(
        firestore, data.groupId, request.auth.uid,
        currentGroupPlaces(placesApiKey.value(), halalVerifications),
        process.env.GROUP_RECOMMENDATION_SCORE_SNAPSHOTS_ENABLED === "true",
      );
    }
    if (data.action === "status") {
      return readGroupRecommendationStatus(
        firestore, data.groupId, request.auth.uid,
      );
    }
    if (data.action !== "generate") {
      throw new HttpsError("invalid-argument", "Invalid group action.");
    }
    try {
      return await generateGroupRecommendations(
        firestore, data.groupId, request.auth.uid, {
          placesTransport: new StandardGooglePlacesClient(
            placesApiKey.value(), globalThis.fetch,
          ),
          halalVerificationRepository: halalVerifications,
        }, process.env.GROUP_RECOMMENDATION_SCORE_SNAPSHOTS_ENABLED === "true");
    } catch (error) {
      if (error instanceof HttpsError) throw error;
      logger.error("Group recommendation generation failed", {
        code: "group_recommendation_error",
      });
      throw new HttpsError(
        "unavailable", "Group recommendations could not be prepared.",
      );
    }
  },
);

/**
 * Writes only the approved non-sensitive assistant diagnostic fields.
 * @param {VertexAssistantDiagnostic} diagnostic Safe diagnostic payload.
 */
function logAssistantDiagnostic(diagnostic: VertexAssistantDiagnostic): void {
  logger.warn("AI Assistant processing diagnostic", diagnostic);
}
const nearbySearchUrl =
  "https://places.googleapis.com/v1/places:searchNearby";
const textSearchUrl =
  "https://places.googleapis.com/v1/places:searchText";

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
  query?: unknown;
  cuisineIds?: unknown;
  minimumRating?: unknown;
  maxBudget?: unknown;
  strictHalal?: unknown;
}

interface PhotoUrlInput {
  photoName?: unknown;
}

interface RestaurantDetailsInput {
  placeId?: unknown;
}

interface RestaurantAutocompleteInput {
  query?: unknown;
}

export const notificationsV1 = onCall(
  {region: "asia-southeast1", maxInstances: 3, timeoutSeconds: 30},
  (request) => notificationOperation(
    firestore, request.auth?.uid ?? null, request.data,
  ),
);

export const deleteAccountV1 = onCall(
  {
    region: "asia-southeast1",
    maxInstances: 3,
    timeoutSeconds: 30,
  },
  (request) => handleAccountDeletion({
    userId: request.auth?.uid ?? null,
    authTimeSeconds: typeof request.auth?.token.auth_time === "number" ?
      request.auth.token.auth_time : null,
  }, {
    leaveActiveGroup: async (userId) => {
      await leaveActiveGroupForAccountDeletion(firestore, userId);
    },
    deleteUserData: async (userId) => {
      const userDocument = firestore.collection("users").doc(userId);
      await firestore.recursiveDelete(userDocument);
    },
    deleteAuthUser: (userId) => adminAuth.deleteUser(userId),
  }),
);

export const restaurantAutocomplete = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 10,
  },
  (request) => {
    const input = (request.data ?? {}) as RestaurantAutocompleteInput;
    return handleRestaurantAutocomplete({
      authenticated: request.auth != null,
      query: input.query,
    }, {
      apiKey: placesApiKey.value(),
    });
  },
);

export const locationSearchV1 = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 15,
  },
  (request) => handleLocationSearch({
    authenticated: request.auth != null,
    data: request.data,
  }, {
    transport: () => new GooglePlacesClient(placesApiKey.value()),
    onOutcome: (outcome) => {
      // Counts and rule names only, never the location text.
      logger.info("Directory location search", {...outcome});
    },
  }),
);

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
    googleMapsUri?: string;
    authorAttributions?: Array<{displayName?: string; uri?: string}>;
  }>;
  reviews?: Array<{
    name?: string;
    relativePublishTimeDescription?: string;
    text?: {text?: string};
    rating?: number;
    authorAttribution?: {
      displayName?: string;
      uri?: string;
      photoUri?: string;
    };
    googleMapsUri?: string;
  }>;
  primaryType?: string;
  types?: string[];
  nationalPhoneNumber?: string;
  websiteUri?: string;
  googleMapsUri?: string;
  currentOpeningHours?: GoogleOpeningHours;
  regularOpeningHours?: GoogleOpeningHours;
}

interface GoogleOpeningHours {
  openNow?: boolean;
  weekdayDescriptions?: string[];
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

const cuisinePlaceTypes: Record<string, string[]> = {
  local_food: ["malaysian_restaurant"],
  chinese: ["chinese_restaurant"],
  indian: ["indian_restaurant"],
  japanese: ["japanese_restaurant", "sushi_restaurant"],
  korean: ["korean_restaurant"],
  thai: ["thai_restaurant"],
  western: [
    "american_restaurant",
    "hamburger_restaurant",
    "steak_house",
  ],
  indonesian: ["indonesian_restaurant"],
  vietnamese: ["vietnamese_restaurant"],
  italian: ["italian_restaurant"],
  mexican: ["mexican_restaurant"],
  middle_eastern: ["middle_eastern_restaurant"],
  cafe_dessert: [
    "cafe",
    "coffee_shop",
    "bakery",
    "dessert_shop",
    "ice_cream_shop",
  ],
};

const generalFoodTypes = [
  "restaurant",
  "cafe",
  "coffee_shop",
  "bakery",
  "dessert_shop",
];

export const recommendRestaurantsV1 = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 30,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "You must be signed in to request recommendations.",
      );
    }

    try {
      const internal = await orchestrateRecommendation(
        request.auth.uid,
        request.data,
        {
          loadProfile: async (userId) => {
            const snapshot = await firestore.collection("users")
              .doc(userId).get();
            return {exists: snapshot.exists, data: snapshot.data()};
          },
          placesTransport: new StandardGooglePlacesClient(
            placesApiKey.value(),
            globalThis.fetch,
            {
              onDiagnostic: (diagnostic) => {
                logger.warn("Google Places recommendation request issue", {
                  kind: diagnostic.kind,
                  method: diagnostic.method,
                  attempt: diagnostic.attempt,
                  status: diagnostic.status,
                  willRetry: diagnostic.willRetry,
                });
              },
            },
          ),
          halalVerificationRepository: halalVerifications,
        },
      );
      return toPublicRecommendationResponse(internal, true);
    } catch (error) {
      if (error instanceof RecommendationValidationError) {
        throw new HttpsError("invalid-argument", error.message);
      }
      if (error instanceof RecommendationProfileError) {
        throw new HttpsError(
          "failed-precondition",
          "Your saved recommendation preferences need to be updated.",
        );
      }
      if (error instanceof RecommendationRetrievalError) {
        logger.warn("Recommendation candidate retrieval failed", {
          kind: error.kind,
          userId: request.auth.uid,
        });
        const code = error.kind === "rate_limited" ? "resource-exhausted" :
          error.kind === "timeout" ? "deadline-exceeded" : "unavailable";
        throw new HttpsError(code, error.message);
      }
      logger.error("Recommendation orchestration failed", {
        code: "recommendation_internal_error",
      });
      throw new HttpsError(
        "internal",
        "Recommendations could not be prepared. Please try again.",
      );
    }
  },
);

export const assistantTurnV1 = onCall(
  {
    region: "asia-southeast1",
    secrets: [placesApiKey],
    maxInstances: 3,
    timeoutSeconds: 45,
    memory: "512MiB",
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "You must be signed in to use the AI Assistant.",
      );
    }
    const projectId = process.env.GCLOUD_PROJECT ??
      process.env.GOOGLE_CLOUD_PROJECT;
    if (!projectId) {
      logger.error("AI Assistant project configuration is unavailable");
      throw new HttpsError(
        "failed-precondition",
        "The AI Assistant is not configured.",
      );
    }
    try {
      const placesClient = new GooglePlacesClient(
        placesApiKey.value(),
        globalThis.fetch,
      );
      const uid = request.auth.uid;
      const response = await orchestrateAssistantTurn(uid, request.data, {
        transport: new VertexAssistantInterpretationTransport({
          projectId,
          onDiagnostic: logAssistantDiagnostic,
        }),
        interpretationTimeoutMs: 15000,
        onInterpretationValidationFailure: (reasonCode) => {
          logAssistantDiagnostic(assistantProcessingDiagnostic(
            "phase1_validation",
            reasonCode,
            DEFAULT_ASSISTANT_MODEL,
            DEFAULT_ASSISTANT_LOCATION,
            true,
            true,
          ));
        },
        sessions: assistantSessions,
        historyReferences: assistantHistoryReferences,
        history: {
          details: googleHistoryDetails(placesApiKey.value()),
          registry: halalVerifications,
        },
        locationResolver: (query, signal) =>
          resolveNamedLocation(query, placesClient, signal, (outcome) => {
            // Counts and rule names only, never the location text.
            logger.info("Assistant location lookup", {...outcome});
          }),
        recommendation: {
          loadProfile: async (userId) => {
            const snapshot = await firestore.collection("users")
              .doc(userId).get();
            return {exists: snapshot.exists, data: snapshot.data()};
          },
          placesTransport: placesClient,
          halalVerificationRepository: halalVerifications,
        },
      });
      if (response.status === "session_deleted" &&
          response.physicalDeletion === "pending") {
        // Hidden and closed to writes; stored documents await cleanup.
        logger.warn("Assistant chat deletion is pending physical cleanup");
      }
      return response;
    } catch (error) {
      if (error instanceof AssistantRequestValidationError) {
        throw new HttpsError("invalid-argument", error.message);
      }
      if (error instanceof AssistantSessionNotFoundError) {
        throw new HttpsError("not-found", "The chat session was not found.");
      }
      if (error instanceof AssistantSessionConflictError) {
        throw new HttpsError(
          "aborted",
          "This chat changed in another request. Refresh and try again.",
        );
      }
      if (error instanceof AssistantTurnFailure) {
        const code = error.kind === "timeout" ? "deadline-exceeded" :
          error.kind === "profile" ? "failed-precondition" :
            error.kind === "internal" ? "internal" : "unavailable";
        if (error.kind === "internal") {
          logAssistantDiagnostic(assistantProcessingDiagnostic(
            "assistant_internal_processing",
            "internal_failure",
            DEFAULT_ASSISTANT_MODEL,
            DEFAULT_ASSISTANT_LOCATION,
            false,
            false,
          ));
        }
        logger.warn("AI Assistant turn failed", {kind: error.kind});
        throw new HttpsError(code, error.message);
      }
      logger.error("AI Assistant callable failed", {
        code: "assistant_internal_error",
      });
      throw new HttpsError(
        "internal",
        "The AI Assistant could not complete this request.",
      );
    }
  },
);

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

/**
 * Returns a trimmed optional string supplied by the client.
 * @param {unknown} value Value supplied by the client.
 * @param {number} maximumLength Longest accepted string.
 * @return {string} Sanitized string or an empty string.
 */
function optionalString(value: unknown, maximumLength: number): string {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maximumLength);
}

/**
 * Returns supported cuisine ids without trusting arbitrary client values.
 * @param {unknown} value Cuisine ids supplied by the client.
 * @return {string[]} Known cuisine ids.
 */
function supportedCuisineIds(value: unknown): string[] {
  if (!Array.isArray(value)) return [];

  return [...new Set(value)]
    .filter((item): item is string =>
      typeof item === "string" && item in cuisinePlaceTypes,
    )
    .slice(0, 13);
}

/**
 * Converts Google's price level into a conservative MYR ceiling.
 * @param {string | undefined} priceLevel Google Places price level.
 * @return {number | null} Approximate maximum spend or null if unavailable.
 */
function estimatedPriceCeiling(priceLevel?: string): number | null {
  switch (priceLevel) {
  case "PRICE_LEVEL_FREE":
    return 0;
  case "PRICE_LEVEL_INEXPENSIVE":
    return 25;
  case "PRICE_LEVEL_MODERATE":
    return 60;
  case "PRICE_LEVEL_EXPENSIVE":
    return 120;
  case "PRICE_LEVEL_VERY_EXPENSIVE":
    return 250;
  default:
    return null;
  }
}

/**
 * Extracts a numeric amount from a Google Money object.
 * @param {GoogleMoney | undefined} money Google Money value.
 * @return {number | null} Decimal amount or null if unavailable.
 */
function moneyAmount(money?: GoogleMoney): number | null {
  if (!money) return null;
  const units = typeof money.units === "number" ?
    money.units : Number(money.units);
  if (!Number.isFinite(units)) return null;
  return units + (money.nanos ?? 0) / 1_000_000_000;
}

/**
 * Whether a place matches a user's post-search filters.
 * @param {GooglePlace} place Place returned by Google.
 * @param {number | null} minimumRating Minimum accepted Google rating.
 * @param {number | null} maxBudget Maximum preferred spend per person.
 * @param {boolean} strictHalal Require Google's halal restaurant type.
 * @param {string[]} cuisineTypes Google place types for selected cuisines.
 * @param {object | undefined} center Optional hard search radius.
 * @return {boolean} True when the place satisfies every active filter.
 */
function placeMatchesFilters(
  place: GooglePlace,
  minimumRating: number | null,
  maxBudget: number | null,
  strictHalal: boolean,
  cuisineTypes: string[],
  center?: {latitude: number; longitude: number; radius: number},
): boolean {
  if (minimumRating !== null && (place.rating ?? 0) < minimumRating) {
    return false;
  }

  if (maxBudget !== null) {
    const ceiling = moneyAmount(place.priceRange?.endPrice) ??
      estimatedPriceCeiling(place.priceLevel);
    if (ceiling === null || ceiling > maxBudget) return false;
  }

  if (strictHalal && !(place.types ?? []).includes("halal_restaurant")) {
    return false;
  }

  if (
    cuisineTypes.length > 0 &&
    !cuisineTypes.some((type) => (place.types ?? []).includes(type))
  ) {
    return false;
  }

  if (center && place.location) {
    const latitude = place.location.latitude;
    const longitude = place.location.longitude;
    if (typeof latitude !== "number" || typeof longitude !== "number") {
      return false;
    }

    const toRadians = (degrees: number) => degrees * Math.PI / 180;
    const latitudeDelta = toRadians(latitude - center.latitude);
    const longitudeDelta = toRadians(longitude - center.longitude);
    const a = Math.sin(latitudeDelta / 2) ** 2 +
      Math.cos(toRadians(center.latitude)) *
      Math.cos(toRadians(latitude)) *
      Math.sin(longitudeDelta / 2) ** 2;
    const distanceMeters = 6371000 * 2 * Math.atan2(
      Math.sqrt(a),
      Math.sqrt(1 - a),
    );
    if (distanceMeters > center.radius) return false;
  }

  return true;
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

    const query = optionalString(input.query, 100);
    const cuisineIds = supportedCuisineIds(input.cuisineIds);
    const minimumRating = input.minimumRating == null ? null : requireNumber(
      input.minimumRating,
      "minimumRating",
      0,
      5,
    );
    const maxBudget = input.maxBudget == null ? null : requireNumber(
      input.maxBudget,
      "maxBudget",
      0,
      10000,
    );
    const strictHalal = input.strictHalal === true;
    const cuisineTypes = cuisineIds.flatMap(
      (id) => cuisinePlaceTypes[id] ?? [],
    );
    const includedTypes = strictHalal ? ["halal_restaurant"] :
      cuisineTypes.length > 0 ? [...new Set(cuisineTypes)] : generalFoodTypes;

    const textIncludedType = strictHalal ? "halal_restaurant" :
      cuisineTypes.length === 1 ? cuisineTypes[0] : null;
    const requestBody = query ? {
      textQuery: `${query} restaurant`,
      ...(textIncludedType == null ? {} : {
        includedType: textIncludedType,
        strictTypeFiltering: true,
      }),
      pageSize: maxResults,
      languageCode: "en",
      regionCode: "MY",
      locationBias: {
        circle: {
          center: {latitude, longitude},
          radius: radiusMeters,
        },
      },
    } : {
      includedTypes,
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
    };

    const response = await fetch(query ? textSearchUrl : nearbySearchUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": placesApiKey.value(),
        "X-Goog-FieldMask": nearbyFieldMask,
      },
      body: JSON.stringify(requestBody),
    });

    const body = await response.json() as NearbySearchResponse;

    if (!response.ok) {
      logger.error("Places Nearby Search failed", {
        status: response.status,
        code: "places_nearby_http_error",
      });
      throw new HttpsError(
        "internal",
        "Nearby restaurants could not be loaded. Please try again.",
      );
    }

    const restaurants = (body.places ?? [])
      .filter((place) => placeMatchesFilters(
        place,
        minimumRating,
        maxBudget,
        strictHalal,
        cuisineTypes,
        query ? {latitude, longitude, radius: radiusMeters} : undefined,
      ))
      .flatMap((place) => {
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
          photoGoogleMapsUri: photoMetadata(place.photos?.[0]).source,
          photoAttribution:
            place.photos?.[0]?.authorAttributions?.[0]?.displayName ?? null,
          photoAttributions: photoMetadata(place.photos?.[0]).authors,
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
        code: "places_photo_error",
      });
      throw new HttpsError(
        "internal",
        "The restaurant photo could not be loaded.",
      );
    }

    return {photoUrl: body.photoUri};
  },
);

export const restaurantDetails = onCall(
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
        "You must be signed in to load restaurant details.",
      );
    }

    const input = (request.data ?? {}) as RestaurantDetailsInput;
    if (
      typeof input.placeId !== "string" ||
      !/^[A-Za-z0-9_-]{5,300}$/.test(input.placeId)
    ) {
      throw new HttpsError("invalid-argument", "Invalid Google place ID.");
    }

    const detailsUrl = new URL(
      `https://places.googleapis.com/v1/places/${input.placeId}`,
    );
    detailsUrl.searchParams.set("languageCode", "en");
    detailsUrl.searchParams.set("regionCode", "MY");

    const response = await fetch(detailsUrl, {
      headers: {
        "X-Goog-Api-Key": placesApiKey.value(),
        "X-Goog-FieldMask": [
          "id",
          "displayName",
          "formattedAddress",
          "location",
          "rating",
          "userRatingCount",
          "priceLevel",
          "priceRange",
          "photos",
          "primaryType",
          "types",
          "nationalPhoneNumber",
          "websiteUri",
          "googleMapsUri",
          "currentOpeningHours",
          "regularOpeningHours",
          "reviews",
        ].join(","),
      },
    });
    const body: unknown = await response.json().catch(() => null);

    if (!response.ok || typeof body !== "object" || body === null) {
      const failure = placeDetailsFailure(response.status, body);
      logger.error("Places Details request failed", {
        status: response.status,
        code: "places_details_http_error",
        notFound: failure.code === "not-found",
      });
      throw failure;
    }
    const essentials = essentialPlaceFields(body);
    if (!essentials) {
      logger.error("Places Details response was malformed", {
        code: "places_details_malformed",
      });
      throw malformedPlaceDetails();
    }
    const place = body as GooglePlace;

    return {
      id: essentials.id,
      name: essentials.name,
      address: place.formattedAddress ?? "",
      latitude: essentials.latitude,
      longitude: essentials.longitude,
      rating: place.rating ?? null,
      userRatingCount: place.userRatingCount ?? 0,
      priceLevel: place.priceLevel ?? null,
      priceRange: place.priceRange ?? null,
      primaryType: place.primaryType ?? null,
      types: place.types ?? [],
      phoneNumber: place.nationalPhoneNumber ?? null,
      websiteUri: place.websiteUri ?? null,
      googleMapsUri: place.googleMapsUri ?? null,
      openNow: place.currentOpeningHours?.openNow ?? null,
      weekdayDescriptions:
        place.regularOpeningHours?.weekdayDescriptions ?? [],
      photos: (place.photos ?? []).flatMap((photo) => {
        if (!photo.name) return [];
        const attribution = photo.authorAttributions?.[0];
        return [{
          name: photo.name,
          googleMapsUri: photoMetadata(photo).source,
          attributionName: attribution?.displayName ?? null,
          attributionUri: attribution?.uri ?? null,
          attributions: photoMetadata(photo).authors,
        }];
      }),
      reviews: (place.reviews ?? []).map((review) => ({
        id: review.name ?? "",
        authorName: review.authorAttribution?.displayName ?? "Google user",
        authorUri: review.authorAttribution?.uri ?? null,
        authorPhotoUri: review.authorAttribution?.photoUri ?? null,
        rating: review.rating ?? null,
        relativeTime: review.relativePublishTimeDescription ?? "",
        text: review.text?.text ?? "",
        googleMapsUri: review.googleMapsUri ?? null,
      })),
    };
  },
);
