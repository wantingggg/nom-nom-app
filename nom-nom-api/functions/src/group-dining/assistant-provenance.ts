/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {DocumentSnapshot, Timestamp, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {isHistoricalRecommendationPlaces, isRecommendationReference} from "../assistant/recommendation-reference.js";
import {hasDeletionMarker, transactionTime} from "../assistant/session-repository.js";

export interface AssistantProvenanceRequest {
  generationId: string;
  messageId: string;
  placeId: string;
}

export interface AssistantProvenanceOptions {
  /** ASSISTANT_HISTORY_REFERENCES_ENABLED; absent or false means latest-only. */
  historyReferences?: boolean;
}

/** Server-derived provenance; never copied from client data without a stored match. */
export interface AssistantProvenance {
  generationId: string;
  messageId: string;
  source: "current" | "historical";
}

function unavailable(): HttpsError {
  return new HttpsError("failed-precondition", "Assistant recommendation is unavailable or out of date.");
}

/**
 * Resolves the exact Assistant recommendation a Group Dining selection is
 * made from, inside the caller's transaction. `sessionSnapshot` must have
 * been read in that transaction from users/{uid}/assistantSessions/{id}, so
 * ownership comes from the authenticated path, never from client data.
 *
 * Accepted only when the session exists, carries no deletion marker and has
 * not expired at transaction time (Phase 3D), and either
 * - "current": the requested message is the session's current reference
 *   (the pre-3F path); its generation must match exactly; or
 * - "historical" (only with history references enabled): the stored
 *   assistant message with that id is a "recommendation" message whose own
 *   generation and bounded recommendationPlaces both equal the requested
 *   generation, and whose stored lists contain the Place ID.
 * A mismatched client generation is rejected, never replaced.
 */
export async function resolveAssistantProvenance(
  tx: Transaction,
  sessionSnapshot: DocumentSnapshot,
  request: AssistantProvenanceRequest,
  options: AssistantProvenanceOptions,
  requestTime: number,
): Promise<AssistantProvenance> {
  const session = sessionSnapshot.data();
  const expiresAt = session?.expiresAt;
  const now = transactionTime(sessionSnapshot, new Date(requestTime)).getTime();
  if (!session || hasDeletionMarker(session) || !(expiresAt instanceof Timestamp) || expiresAt.toMillis() <= now) {
    throw unavailable();
  }
  const reference = session.lastRecommendation;
  if (isRecommendationReference(reference) && reference.messageId === request.messageId) {
    if (reference.generationId !== request.generationId ||
        ![...reference.mainPlaceIds, ...reference.alternativePlaceIds].includes(request.placeId)) {
      throw unavailable();
    }
    return {generationId: reference.generationId, messageId: reference.messageId, source: "current"};
  }
  if (options.historyReferences !== true) throw unavailable();
  const message = (await tx.get(sessionSnapshot.ref.collection("assistantMessages").doc(request.messageId))).data();
  const places = message?.recommendationPlaces;
  if (!message || message.role !== "assistant" || message.responseKind !== "recommendation" ||
      message.recommendationGenerationId !== request.generationId ||
      !isHistoricalRecommendationPlaces(places) || places.generationId !== request.generationId ||
      ![...places.mainPlaceIds, ...places.alternativePlaceIds].includes(request.placeId)) {
    throw unavailable();
  }
  return {generationId: places.generationId, messageId: request.messageId, source: "historical"};
}
