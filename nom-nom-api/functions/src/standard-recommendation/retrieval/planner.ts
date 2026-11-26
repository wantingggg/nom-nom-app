/* eslint-disable valid-jsdoc */
import {cuisineTypeRegistry} from "../cuisine.js";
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

export interface DiscoveryRadiusDecision {
  requestedRadiusMeters: number;
  appliedRadiusMeters: number;
  radiusWasCapped: boolean;
}

/** Returns unique values while preserving their first occurrence. */
function unique(values: string[]): string[] {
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
  const cuisineTypes = hardCuisineTypes(preferences);
  return cuisineTypes.length > 0 ? cuisineTypes : ["restaurant", "cafe"];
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
  const query = request.searchQuery?.trim();
  const textIncludedType = request.preferences.hard.halalRequired ?
    "halal_restaurant" : types.length === 1 ? types[0] : undefined;
  const common = {
    languageCode: request.languageCode,
    regionCode: request.regionCode,
  };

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

  const nearby = (rank: "DISTANCE" | "POPULARITY"): RetrievalStrategy => ({
    id: `nearby-${rank.toLocaleLowerCase("en")}`,
    kind: "nearby",
    nearbyBody: {
      includedTypes: types,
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

  if (request.mode === "directory") {
    return [textStrategy ?? nearby("DISTANCE")].slice(0, maximumCalls);
  }

  return [
    ...(textStrategy === null ? [] : [textStrategy]),
    nearby("DISTANCE"),
    nearby("POPULARITY"),
  ].slice(0, maximumCalls);
}
