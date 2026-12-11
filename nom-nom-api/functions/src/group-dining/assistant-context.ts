/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {isRecommendationReference} from "../assistant/recommendation-reference.js";
import {readAssistantSelectionContextInTransaction} from "./assistant-selection-context.js";
import {AssistantProvenanceOptions} from "./assistant-provenance.js";

/**
 * Returns only the current host's reference.
 * - Without messageId (older clients): fenced to the displayed turn by
 *   sessionRevision and limited to the session's current reference.
 * - With messageId and generationId (Phase 3F.2B): fenced to that exact
 *   message instead; the server resolves its provenance, so an earlier
 *   message is accepted only with history references enabled.
 */
export async function assistantSelectionContext(db: Firestore, uid: string | null, input: unknown, options: AssistantProvenanceOptions = {}) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid request.");
  const data = input as Record<string, unknown>;
  const exact = data.messageId !== undefined || data.generationId !== undefined;
  const validRevision = Number.isSafeInteger(data.sessionRevision) && (data.sessionRevision as number) >= 0;
  if (data.action !== "assistantContext" || typeof data.groupId !== "string" || !/^[A-Za-z0-9_-]{20}$/.test(data.groupId) ||
      typeof data.sessionId !== "string" || !/^[A-Za-z0-9_-]{1,100}$/.test(data.sessionId) ||
      typeof data.placeId !== "string" || !/^[A-Za-z0-9_-]{5,300}$/.test(data.placeId) ||
      (exact ? (typeof data.messageId !== "string" || !/^[A-Za-z0-9_-]{1,100}$/.test(data.messageId) ||
        typeof data.generationId !== "string" || !/^[A-Za-z0-9_-]{1,100}$/.test(data.generationId) ||
        (data.sessionRevision !== undefined && !validRevision)) : !validRevision)) {
    throw new HttpsError("invalid-argument", "Invalid request.");
  }
  const group = db.collection("groups").doc(data.groupId);
  const session = db.collection("users").doc(uid).collection("assistantSessions").doc(data.sessionId);
  return db.runTransaction(async (tx) => {
    const [groupSnap, sessionSnap, selectedSnap, recommendationSnap] = await tx.getAll(group, session, group.collection("voting").doc("current"), group.collection("recommendations").doc("current"));
    const g = groupSnap.data(); const sessionData = sessionSnap.data(); const reference = sessionData?.lastRecommendation;
    let requested: {generationId: string; messageId: string};
    if (exact) {
      requested = {generationId: data.generationId as string, messageId: data.messageId as string};
    } else {
      if (sessionData?.revision !== data.sessionRevision || !isRecommendationReference(reference) ||
          ![...reference.mainPlaceIds, ...reference.alternativePlaceIds].includes(data.placeId as string)) {
        throw new HttpsError("failed-precondition", "Recommendation is unavailable or out of date.");
      }
      requested = {generationId: reference.generationId, messageId: reference.messageId};
    }
    const context = await readAssistantSelectionContextInTransaction(db, tx, uid, {action: "selectAssistant", groupId: data.groupId,
      sessionId: data.sessionId, ...requested, placeId: data.placeId, groupVersion: g?.version}, undefined, options);
    const selected = selectedSnap.data();
    const rec = recommendationSnap.data();
    const validAssistant = selected?.source === "assistant" && selected.activationId === context.activationId &&
      selected.validationState === "valid" && selected.membershipRevision === context.membershipRevision;
    const validGroup = selected && selected.source !== "assistant" && g?.allReady === true && g.readyCount === g.memberCount &&
      selected.groupVersion === g.version && rec?.state === "ready" && rec.groupVersion === g.version &&
      selected.generationId === rec.generationId && Array.isArray(rec.mainPlaceIds) && Array.isArray(rec.alternativePlaceIds) &&
      [...rec.mainPlaceIds, ...rec.alternativePlaceIds].includes(selected.placeId);
    return {generationId: context.recommendationGenerationId, messageId: context.recommendationMessageId, groupVersion: context.groupVersion,
      hasUnknownDietaryRequirements: context.hasUnknownDietaryRequirements,
      confirmed: selected?.state === "confirmed" && Boolean(validAssistant || validGroup)};
  });
}
