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

export function isRecommendationReference(value: unknown): value is RecommendationReference {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const ref = value as Record<string, unknown>;
  const fields = ["kind", "version", "generationId", "messageId", "mainPlaceIds", "alternativePlaceIds"];
  const validId = (id: unknown) => typeof id === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(id);
  return Object.keys(ref).length === fields.length && fields.every((field) => field in ref) &&
    ref.kind === "recommendation_reference" && ref.version === 1 &&
    validId(ref.generationId) && validId(ref.messageId) &&
    Array.isArray(ref.mainPlaceIds) && ref.mainPlaceIds.every(validId) &&
    Array.isArray(ref.alternativePlaceIds) && ref.alternativePlaceIds.every(validId) &&
    ref.mainPlaceIds.length + ref.alternativePlaceIds.length <= 100 &&
    new Set([...ref.mainPlaceIds, ...ref.alternativePlaceIds]).size ===
      ref.mainPlaceIds.length + ref.alternativePlaceIds.length;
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
