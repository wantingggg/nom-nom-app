/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {assistantSelectionContext} from "./assistant-context.js";
import {Firestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {CurrentGroupPlace} from "./current-places.js";
import {selectAssistantRestaurant} from "./assistant-selection.js";
import {revalidateAssistantSelection} from "./assistant-revalidation.js";
import {readAssistantSelectedPlace} from "./assistant-selected-place.js";
import {AssistantProvenanceOptions} from "./assistant-provenance.js";
import {assistantFeatureEpoch} from "./assistant-feature.js";

/**
 * Read-only AI Group Selection state for clients, from the same authoritative
 * document every Assistant selection checks. Reveals only a boolean.
 */
async function assistantFeatureEnabled(db: Firestore): Promise<boolean> {
  try {
    await db.runTransaction((tx) => assistantFeatureEpoch(db, tx), {readOnly: true});
    return true;
  } catch (error) {
    if (error instanceof HttpsError && error.code === "unavailable") return false;
    throw error;
  }
}

/** Assistant actions are explicitly disabled unless the server enables them. */
export async function assistantVotingOperation(
  db: Firestore, uid: string | null, input: unknown, enabled: boolean,
  details: (placeId: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
  options: AssistantProvenanceOptions = {},
) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (input && typeof input === "object" && !Array.isArray(input) && (input as Record<string, unknown>).action === "assistantFeature") {
    // Display only: selection itself still re-checks the feature in its transaction.
    return {enabled: enabled && await assistantFeatureEnabled(db)};
  }
  if (!enabled) throw new HttpsError("unavailable", "Assistant group selection is unavailable.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid request.");
  const data = input as Record<string, unknown>;
  if (data.action === "assistantContext") return assistantSelectionContext(db, uid, data, options);
  if (data.action === "selectAssistant") return selectAssistantRestaurant(db, uid, data, details, options);
  if (typeof data.groupId !== "string" || typeof data.selectionId !== "string") throw new HttpsError("invalid-argument", "Invalid request.");
  if (data.action === "revalidateAssistant") return revalidateAssistantSelection(db, uid, data.groupId, data.selectionId, details);
  if (data.action === "readAssistantPlace") return readAssistantSelectedPlace(db, uid, data.groupId, data.selectionId, details);
  throw new HttpsError("invalid-argument", "Invalid request.");
}
