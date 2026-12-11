/* eslint-disable require-jsdoc, valid-jsdoc, max-len */
import {randomUUID} from "node:crypto";
import {PublicRecommendationResponse} from "../recommendation/index.js";

export interface RecommendationReference {
  kind: "recommendation_reference";
  version: 1;
  generationId: string;
  messageId: string;
  mainPlaceIds: string[];
  alternativePlaceIds: string[];
}

const validId = (id: unknown): id is string => typeof id === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(id);

/** Shared bounds for stored Place ID lists: valid ids, at most 100 in total, none repeated. */
function validPlaceIdLists(main: unknown, alternatives: unknown): boolean {
  return Array.isArray(main) && main.every(validId) &&
    Array.isArray(alternatives) && alternatives.every(validId) &&
    main.length + alternatives.length <= 100 &&
    new Set([...main, ...alternatives]).size === main.length + alternatives.length;
}

export function isRecommendationReference(value: unknown): value is RecommendationReference {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const ref = value as Record<string, unknown>;
  const fields = ["kind", "version", "generationId", "messageId", "mainPlaceIds", "alternativePlaceIds"];
  return Object.keys(ref).length === fields.length && fields.every((field) => field in ref) &&
    ref.kind === "recommendation_reference" && ref.version === 1 &&
    validId(ref.generationId) && validId(ref.messageId) &&
    validPlaceIdLists(ref.mainPlaceIds, ref.alternativePlaceIds);
}

/**
 * Place IDs stored on the one assistant message that produced a recommendation
 * generation (Phase 3F). Only Google Place IDs and their original membership,
 * order and main/alternative grouping; never names, ratings, coordinates,
 * photos, opening hours, scores, ranks or explanation text. The message's own
 * document id is the generation's messageId, so no messageId is repeated here.
 */
export interface HistoricalRecommendationPlaces {
  version: 1;
  generationId: string;
  mainPlaceIds: string[];
  alternativePlaceIds: string[];
}

export function isHistoricalRecommendationPlaces(value: unknown): value is HistoricalRecommendationPlaces {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const places = value as Record<string, unknown>;
  const fields = ["version", "generationId", "mainPlaceIds", "alternativePlaceIds"];
  return Object.keys(places).length === fields.length && fields.every((field) => field in places) &&
    places.version === 1 && validId(places.generationId) &&
    validPlaceIdLists(places.mainPlaceIds, places.alternativePlaceIds);
}

/** The ID-only copy of a validated server-side reference, for its own message. */
export function historicalPlacesFrom(reference: RecommendationReference): HistoricalRecommendationPlaces {
  return {version: 1, generationId: reference.generationId,
    mainPlaceIds: [...reference.mainPlaceIds], alternativePlaceIds: [...reference.alternativePlaceIds]};
}

export function createRecommendationReference(
  recommendation: PublicRecommendationResponse,
): RecommendationReference | null {
  const reference: RecommendationReference = {
    kind: "recommendation_reference",
    version: 1,
    generationId: randomUUID(),
    messageId: randomUUID(),
    mainPlaceIds: recommendation.mainResults.map((item) => item.restaurant.placeId),
    alternativePlaceIds: recommendation.alternatives.map((item) => item.restaurant.placeId),
  };
  return isRecommendationReference(reference) ? reference : null;
}
