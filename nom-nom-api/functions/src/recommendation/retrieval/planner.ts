/* eslint-disable valid-jsdoc */
import {
  cuisineDisplayNames,
  cuisineTypeRegistry,
} from "../cuisine.js";
import {CuisineId, InterpretedPreferences} from "../contracts.js";
import {
  RecommendationRetrievalRequest,
  RetrievalConfig,
  RetrievalStrategy,
} from "./contracts.js";

export const defaultRetrievalConfig: RetrievalConfig = {
  defaultDiscoveryRadiusMeters: 5000,
  maximumDiscoveryRadiusMeters: 50000,
  directoryMaximumCalls: 1,
  aiMaximumCalls: 3,
  targetUniqueCandidates: 15,
  resultsPerCall: 20,
};

export const googleNearbyRadiusCapMeters = 50000;
export const textSearchMetroBiasRadiusMeters = 25000;
const earthRadiusMeters = 6371000;

export interface DiscoveryRadiusDecision {
  requestedRadiusMeters: number;
  appliedRadiusMeters: number;
  radiusWasCapped: boolean;
}

/** Returns unique values while preserving their first occurrence. */
function unique<T>(values: T[]): T[] {
  return [...new Set(values)];
}

/** Converts hard cuisine requirements into Google Table A type hints. */
function hardCuisineTypes(preferences: InterpretedPreferences): string[] {
  const cuisineIds = preferences.hard.cuisineRequirements.flatMap(
    (requirement) => requirement.cuisineIds,
  );
  return unique(cuisineIds.flatMap(
    (id: CuisineId) => [...cuisineTypeRegistry[id]],
  )).slice(0, 50);
}

/** Uses soft cuisines for discovery without creating eligibility rules. */
function softCuisineTypes(preferences: InterpretedPreferences): string[] {
  return unique((preferences.soft.cuisineIds?.value ?? []).flatMap(
    (id: CuisineId) => [...cuisineTypeRegistry[id]],
  )).slice(0, 50);
}

/** Returns explicit conversational cuisines without Profile fallbacks. */
export function conversationalCuisineIds(
  preferences: InterpretedPreferences,
): CuisineId[] {
  const soft = preferences.soft.cuisineIds;
  const softIds = soft?.sources.includes("chatbot") ? soft.value : [];
  const hardIds = preferences.hard.cuisineRequirements
    .filter((requirement) => requirement.source === "chatbot")
    .flatMap((requirement) => requirement.cuisineIds);
  return unique<CuisineId>([...softIds, ...hardIds]);
}

const genericFoodWords = new Set([
  "a", "an", "and", "any", "cuisine", "cuisines", "food", "foods", "halal",
  "or", "place", "places", "restaurant", "restaurants", "some", "the",
]);

/** Splits text into lower-case words. */
function words(value: string): string[] {
  return value.toLocaleLowerCase("en").split(/[^\p{L}\p{N}]+/u)
    .filter((word) => word.length > 0);
}

/**
 * Returns the chat's search phrase when it asks for something narrower than
 * its cuisines. "Japanese food" adds nothing to Japanese, but "dessert" is
 * narrower than "cafe or dessert", and "bingsu" is narrower still.
 */
export function specificFoodQuery(
  request: Pick<RecommendationRetrievalRequest, "preferences" | "searchQuery">,
): string | null {
  const query = request.searchQuery?.trim();
  if (!query) return null;
  const specific = words(query).filter((word) => !genericFoodWords.has(word));
  const concepts = conversationalCuisineIds(request.preferences).flatMap(
    (id) => cuisineDisplayNames[id].split(" or ").map(words),
  );
  if (concepts.length === 0) return query;
  const repeatsCuisines = specific.length === 0 || (
    specific.every((word) => concepts.some((name) => name.includes(word))) &&
    concepts.every((name) => name.some((word) => specific.includes(word)))
  );
  return repeatsCuisines ? null : query;
}

/** Builds a bounded discovery query; matching still uses Google evidence. */
function cuisineTextQuery(
  ids: CuisineId[],
  halalRequired: boolean,
): string | null {
  if (ids.length === 0) return null;
  const cuisines = ids.map((id) => cuisineDisplayNames[id]);
  const prefix = halalRequired ? "Halal " : "";
  return `${prefix}${cuisines.join(" or ")} restaurants`;
}

/** Bounds a local discovery circle with a Google Text Search rectangle. */
function localSearchRectangle(
  latitude: number,
  longitude: number,
  radiusMeters: number,
) {
  const latitudeDelta = radiusMeters / earthRadiusMeters * 180 / Math.PI;
  const longitudeScale = Math.max(
    Math.cos(latitude * Math.PI / 180),
    0.000001,
  );
  const longitudeDelta = latitudeDelta / longitudeScale;
  return {
    low: {
      latitude: Math.max(-90, latitude - latitudeDelta),
      longitude: Math.max(-180, longitude - longitudeDelta),
    },
    high: {
      latitude: Math.min(90, latitude + latitudeDelta),
      longitude: Math.min(180, longitude + longitudeDelta),
    },
  };
}

/**
 * Computes retrieval coverage without converting a soft distance into a filter.
 */
export function discoveryRadiusMeters(
  preferences: InterpretedPreferences,
  config: RetrievalConfig = defaultRetrievalConfig,
): number {
  return discoveryRadiusDecision(preferences, config).appliedRadiusMeters;
}

/** Returns both requested coverage and the API-compatible applied radius. */
export function discoveryRadiusDecision(
  preferences: InterpretedPreferences,
  config: RetrievalConfig = defaultRetrievalConfig,
): DiscoveryRadiusDecision {
  const hardDistance = preferences.hard.maximumDistanceKm?.value;
  const softDistance = preferences.soft.preferredDistanceKm?.value ?? 0;
  const requestedRadiusMeters = hardDistance !== undefined ?
    hardDistance * 1000 :
    Math.max(config.defaultDiscoveryRadiusMeters, softDistance * 1000);
  const appliedRadiusMeters = Math.min(
    requestedRadiusMeters,
    config.maximumDiscoveryRadiusMeters,
    googleNearbyRadiusCapMeters,
  );
  return {
    requestedRadiusMeters,
    appliedRadiusMeters,
    radiusWasCapped: appliedRadiusMeters < requestedRadiusMeters,
  };
}

/**
 * Chooses type hints without combining Halal and cuisine as an accidental AND.
 */
function includedTypes(preferences: InterpretedPreferences): string[] {
  if (preferences.hard.halalRequired) return ["halal_restaurant"];
  const hardTypes = hardCuisineTypes(preferences);
  if (hardTypes.length > 0) return hardTypes;
  const softTypes = softCuisineTypes(preferences);
  return softTypes.length > 0 ? softTypes : ["restaurant", "cafe"];
}

/** Creates one Directory strategy or bounded complementary AI strategies. */
export function planRetrieval(
  request: RecommendationRetrievalRequest,
  config: RetrievalConfig = defaultRetrievalConfig,
): RetrievalStrategy[] {
  const origin = request.preferences.origin;
  const radius = discoveryRadiusMeters(request.preferences, config);
  const textRadius = request.preferences.hard.maximumDistanceKm === null ?
    Math.max(radius, textSearchMetroBiasRadiusMeters) : radius;
  const types = includedTypes(request.preferences);
  const maximumCalls = request.mode === "directory" ?
    config.directoryMaximumCalls : config.aiMaximumCalls;
  const query = request.mode === "directory" ?
    request.searchQuery?.trim() : specificFoodQuery(request) ?? undefined;
  const conversationalCuisines = conversationalCuisineIds(
    request.preferences,
  );
  const textIncludedType = request.preferences.hard.halalRequired ?
    "halal_restaurant" : types.length === 1 ? types[0] : undefined;
  const common = {
    languageCode: request.languageCode,
    regionCode: request.regionCode,
  };

  const cuisineQuery = cuisineTextQuery(
    conversationalCuisines,
    request.preferences.hard.halalRequired,
  );
  const cuisineLocation = origin.label?.trim();
  const locatedCuisineQuery = cuisineQuery === null ? null :
    cuisineLocation == null || cuisineLocation.length === 0 ? cuisineQuery :
      `${cuisineQuery} near ${cuisineLocation}`;
  const cuisineTextStrategy: RetrievalStrategy | null = cuisineQuery === null ?
    null : {
      id: "text-cuisine",
      kind: "text",
      textBody: {
        textQuery: locatedCuisineQuery as string,
        pageSize: Math.min(20, config.resultsPerCall),
        locationRestriction: {
          rectangle: localSearchRectangle(
            origin.latitude,
            origin.longitude,
            radius,
          ),
        },
        ...(request.preferences.hard.halalRequired ? {
          includedType: "halal_restaurant",
          strictTypeFiltering: true,
        } : {}),
        ...common,
      },
      localRadiusMeters: radius,
    };

  const cuisineTypes = unique([
    ...hardCuisineTypes(request.preferences),
    ...softCuisineTypes(request.preferences),
  ]);
  const mandatoryHalalWithCuisine =
    request.preferences.hard.halalRequired && cuisineTypes.length > 0;

  const textStrategy: RetrievalStrategy | null = query ? {
    id: "text-query",
    kind: "text",
    textBody: {
      textQuery: query,
      pageSize: Math.min(20, config.resultsPerCall),
      locationBias: {
        circle: {
          center: {latitude: origin.latitude, longitude: origin.longitude},
          radius: textRadius,
        },
      },
      ...(textIncludedType === undefined ? {} : {
        includedType: textIncludedType,
        strictTypeFiltering: true,
      }),
      ...common,
    },
  } : null;

  const nearby = (
    rank: "DISTANCE" | "POPULARITY",
    typeOverride?: string[],
  ): RetrievalStrategy => ({
    id: `nearby-${rank.toLocaleLowerCase("en")}`,
    kind: "nearby",
    nearbyBody: {
      includedTypes: typeOverride ?? types,
      maxResultCount: Math.min(20, config.resultsPerCall),
      locationRestriction: {
        circle: {
          center: {latitude: origin.latitude, longitude: origin.longitude},
          radius,
        },
      },
      rankPreference: rank,
      ...common,
    },
  });

  if (request.mode === "ai" && textStrategy?.textBody !== undefined) {
    // The named food comes first, inside the chosen area. Wider searches run
    // only while too few eligible places were found, so they cannot dilute it.
    const hardTypes = hardCuisineTypes(request.preferences);
    const foodType = request.preferences.hard.halalRequired ?
      "halal_restaurant" : hardTypes.length === 1 ? hardTypes[0] : undefined;
    const foodBody = {
      textQuery: query as string,
      pageSize: Math.min(20, config.resultsPerCall),
      ...(foodType === undefined ? {} : {
        includedType: foodType,
        strictTypeFiltering: true,
      }),
      ...common,
    };
    const food: RetrievalStrategy = {
      id: "text-food",
      kind: "text",
      textBody: {
        ...foodBody,
        locationRestriction: {
          rectangle: localSearchRectangle(
            origin.latitude,
            origin.longitude,
            radius,
          ),
        },
      },
      localRadiusMeters: radius,
    };
    const foodNearby: RetrievalStrategy | null = textRadius > radius ? {
      id: "text-food-wider",
      kind: "text",
      textBody: {
        ...foodBody,
        locationBias: textStrategy.textBody.locationBias,
      },
      onlyIfTooFew: true,
    } : null;
    const broaderText = cuisineTextStrategy === null ? null :
      {...cuisineTextStrategy, onlyIfTooFew: true, broader: true};
    // Nearby Search has no further pages, so it cannot add more options.
    const broaderNearby = request.additional === true ? null : {
      ...nearby(
        "DISTANCE",
        mandatoryHalalWithCuisine ? cuisineTypes : undefined,
      ),
      onlyIfTooFew: true,
      broader: true,
    };
    // Typed Nearby Search can also find officially verified Halal places that
    // Google does not list as Halal, so it goes first when Halal is required.
    const broader = request.preferences.hard.halalRequired ?
      [broaderNearby, broaderText] : [broaderText, broaderNearby];
    return [food, foodNearby, ...broader].filter(
      (value): value is RetrievalStrategy => value !== null,
    );
  }

  if (request.additional === true) {
    // Nearby Search has no further pages and would repeat the first results,
    // so continue with Text Search pages under the same area and filters.
    if (cuisineTextStrategy !== null) return [cuisineTextStrategy];
    const halal = request.preferences.hard.halalRequired;
    const savedCuisines = request.preferences.soft.cuisineIds?.value ?? [];
    return [{
      id: "text-additional",
      kind: "text",
      textBody: {
        textQuery: cuisineTextQuery(savedCuisines, halal) ??
          (halal ? "Halal restaurants" : "restaurants"),
        pageSize: Math.min(20, config.resultsPerCall),
        locationRestriction: {
          rectangle: localSearchRectangle(
            origin.latitude,
            origin.longitude,
            radius,
          ),
        },
        ...(halal ? {
          includedType: "halal_restaurant",
          strictTypeFiltering: true,
        } : {}),
        ...common,
      },
      localRadiusMeters: radius,
    }];
  }

  if (request.mode === "directory") {
    return [textStrategy ?? nearby("DISTANCE")].slice(0, maximumCalls);
  }

  return [
    ...(cuisineTextStrategy === null ? [] : [cuisineTextStrategy]),
    nearby("DISTANCE", mandatoryHalalWithCuisine ? cuisineTypes : undefined),
    nearby("POPULARITY", mandatoryHalalWithCuisine ?
      ["halal_restaurant"] : undefined),
  ].slice(0, maximumCalls);
}
