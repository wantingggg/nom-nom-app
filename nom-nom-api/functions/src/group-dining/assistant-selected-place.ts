/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {CurrentGroupPlace} from "./current-places.js";
import {readGroupSelectionStatus} from "./voting.js";

/** Internal read; not exposed until the full Assistant pathway is verified. */
export async function readAssistantSelectedPlace(
  db: Firestore, uid: string | null, groupId: string, selectionId: string,
  details: (placeId: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId) || !/^[A-Za-z0-9_-]{1,100}$/.test(selectionId)) throw new HttpsError("invalid-argument", "Invalid selection.");
  const read = async () => {
    const status = await readGroupSelectionStatus(db, uid, {action: "status", groupId}, true);
    if (status.state !== "valid" || !status.selection || status.selection.source !== "assistant" ||
        status.selection.selectionId !== selectionId || typeof status.selection.placeId !== "string") {
      throw new HttpsError("failed-precondition", "Selection is unavailable or out of date.");
    }
    return status.selection;
  };
  const initial = await read();
  const controller = new AbortController(); const timer = setTimeout(() => controller.abort(), 8000);
  let place: CurrentGroupPlace | null = null;
  try {
    place = await details(initial.placeId, controller.signal);
  } catch (_) {
    // Return an unavailable detail instead of replacing the selected place.
  } finally {
    clearTimeout(timer);
  }
  const latest = await read();
  if (latest.placeId !== initial.placeId) throw new HttpsError("aborted", "Selection changed. Please try again.");
  const safe = place?.placeId === initial.placeId ? place : null;
  return {selectionId, placeId: initial.placeId, details: safe, detailsStatus: safe ? "current" : "unavailable", source: "assistant"};
}
