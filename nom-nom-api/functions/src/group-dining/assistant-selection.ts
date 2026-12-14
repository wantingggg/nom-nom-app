/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {createHash, randomUUID} from "node:crypto";
import {FieldValue, Firestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {readAssistantSelectionContext, readAssistantSelectionContextInTransaction} from "./assistant-selection-context.js";
import {CurrentGroupPlace} from "./current-places.js";
import {AssistantProvenanceOptions} from "./assistant-provenance.js";
import {commitGroupNotifications, prepareGroupNotifications} from "../notifications/events.js";

/**
 * Internal only: not registered with a callable until source-aware voting,
 * rules, and dietary revalidation are complete. Reads Places outside the
 * transaction and repeats every authoritative context check before writing.
 */
export async function selectAssistantRestaurant(
  db: Firestore, uid: string | null, input: unknown,
  details: (placeId: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
  options: AssistantProvenanceOptions = {},
) {
  const initial = await readAssistantSelectionContext(db, uid, input, undefined, options);
  const data = input as Record<string, unknown>;
  if (typeof data.requestId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(data.requestId) ||
      !(data.expectedSelectionId === null || (typeof data.expectedSelectionId === "string" && /^[A-Za-z0-9_-]{1,100}$/.test(data.expectedSelectionId)))) {
    throw new HttpsError("invalid-argument", "Invalid selection.");
  }
  const id = data.placeId as string;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  let place: CurrentGroupPlace | null;
  try {
    place = await details(id, controller.signal);
  } catch (_) {
    throw new HttpsError("unavailable", "Restaurant validation is unavailable. Please try again.");
  } finally {
    clearTimeout(timer);
  }
  if (!place || place.placeId !== id) throw new HttpsError("unavailable", "Restaurant validation is unavailable. Please try again.");
  if (initial.halalRequired && place.halalStatus !== "officially_verified" && place.halalStatus !== "google_listed_halal") {
    throw new HttpsError("failed-precondition", "Restaurant does not meet the group's known dietary requirements.");
  }
  const group = db.collection("groups").doc(data.groupId as string);
  const selectionRef = group.collection("voting").doc("current");
  const recommendationRef = group.collection("recommendations").doc("current");
  const selectionId = randomUUID();
  const requestFingerprint = createHash("sha256").update(JSON.stringify([data.sessionId, data.generationId, data.messageId, id, data.groupVersion, data.expectedSelectionId])).digest("hex");
  return db.runTransaction(async (tx) => {
    const context = await readAssistantSelectionContextInTransaction(db, tx, uid, input, undefined, options);
    const [selectionSnap, recommendationSnap, groupSnap] = await tx.getAll(selectionRef, recommendationRef, group);
    if (context.activationId !== initial.activationId || context.groupVersion !== initial.groupVersion || context.membershipRevision !== initial.membershipRevision || context.dietaryRevision !== initial.dietaryRevision || context.generationRevision !== initial.generationRevision ||
        context.halalRequired !== initial.halalRequired || context.hasUnknownDietaryRequirements !== initial.hasUnknownDietaryRequirements ||
        context.recommendationGenerationId !== initial.recommendationGenerationId || context.recommendationMessageId !== initial.recommendationMessageId) {
      throw new HttpsError("aborted", "Group or recommendation changed. Please try again.");
    }
    const current = selectionSnap.data();
    const rec = recommendationSnap.data();
    const g = groupSnap.data();
    const validGroupSelection = current && current.source !== "assistant" && g?.allReady === true &&
      g.readyCount === g.memberCount && current.groupVersion === context.groupVersion &&
      rec?.state === "ready" && rec.groupVersion === context.groupVersion && rec.generationId === current.generationId &&
      Array.isArray(rec.mainPlaceIds) && Array.isArray(rec.alternativePlaceIds) &&
      [...rec.mainPlaceIds, ...rec.alternativePlaceIds].includes(current.placeId);
    const validAssistantSelection = current?.source === "assistant" && current.validationState === "valid" &&
      current.membershipRevision === context.membershipRevision && current.activationId === context.activationId;
    const valid = current && (validGroupSelection || validAssistantSelection) && ["voting", "confirmed"].includes(current.state);
    const expected = valid ? current.selectionId : null;
    if (valid && current.requestId === data.requestId) {
      if (current.requestFingerprint !== requestFingerprint) throw new HttpsError("already-exists", "Request ID was already used.");
      return {selectionId: current.selectionId, source: current.source, unchanged: true};
    }
    if (data.expectedSelectionId !== expected) throw new HttpsError("aborted", "Selection changed. Please refresh.");
    if (valid && current.placeId === id) return {selectionId: current.selectionId, source: current.source ?? "group_recommendation", unchanged: true};
    if (valid && current.state === "confirmed") throw new HttpsError("failed-precondition", "Reopen voting before changing the confirmed restaurant.");
    const members = await tx.get(group.collection("members"));
    const notice = await prepareGroupNotifications(db, tx, members.docs.map((member) => member.id), uid,
      {type: "restaurant_selected", groupId: group.id, key: selectionId, source: "assistant", replaced: Boolean(valid)}, Date.now());
    tx.set(selectionRef, {source: "assistant", selectionId, placeId: id, groupVersion: context.groupVersion,
      membershipRevision: context.membershipRevision, activationId: context.activationId,
      validationState: "valid", hasUnknownDietaryRequirements: context.hasUnknownDietaryRequirements,
      state: "voting", votes: {}, votingRound: 0, selectedAt: FieldValue.serverTimestamp(), confirmedAt: null,
      requestId: data.requestId, requestFingerprint});
    commitGroupNotifications(tx, notice);
    return {selectionId, source: "assistant", unchanged: false, hasUnknownDietaryRequirements: context.hasUnknownDietaryRequirements};
  });
}
