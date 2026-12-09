/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {CurrentGroupPlace} from "./current-places.js";
import {assistantFeatureEpoch} from "./assistant-feature.js";

type Snapshot = {placeId: string; selectionId: string; activationId: string; dietaryRevision: number; membershipRevision: number; halalRequired: boolean; hasUnknownDietaryRequirements: boolean};

/** Internal only until the callable, rules and source-aware voting are complete. */
export async function revalidateAssistantSelection(
  db: Firestore, uid: string | null, groupId: string, selectionId: string,
  details: (placeId: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
): Promise<{state: "valid" | "invalidated"; hasUnknownDietaryRequirements?: boolean}> {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId) || !/^[A-Za-z0-9_-]{1,100}$/.test(selectionId)) throw new HttpsError("invalid-argument", "Invalid selection.");
  const group = db.collection("groups").doc(groupId);
  const selected = group.collection("voting").doc("current");
  const snapshot = async (tx: Transaction): Promise<Snapshot> => {
    const activationId = await assistantFeatureEpoch(db, tx);
    const [groupDoc, member, selection, validity] = await tx.getAll(group, group.collection("members").doc(uid), selected, group.collection("internal").doc("assistantValidity"));
    const g = groupDoc.data(); const s = selection.data();
    const dietaryRevision = validity.data()?.dietaryRevision ?? 0;
    if (g?.status !== "open" || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    if (!Number.isSafeInteger(g.memberCount) || g.memberCount < 2 || g.memberCount > 20 ||
        !Number.isSafeInteger(dietaryRevision) || dietaryRevision < 0 ||
        !Number.isSafeInteger(g.membershipRevision ?? 0) || (g.membershipRevision ?? 0) < 0 ||
        s?.source !== "assistant" || s.selectionId !== selectionId || s.validationState !== "pending" || s.activationId !== activationId ||
        s.membershipRevision !== (g.membershipRevision ?? 0) || typeof s.placeId !== "string" ||
        !/^[A-Za-z0-9_-]{5,300}$/.test(s.placeId)) {
      throw new HttpsError("failed-precondition", "Selection is unavailable or changed.");
    }
    const members = await tx.get(group.collection("members"));
    if (members.size !== g.memberCount) throw new HttpsError("failed-precondition", "Group membership changed.");
    const preferences = await tx.getAll(...members.docs.map((entry) => group.collection("privatePreferences").doc(entry.id)));
    let halalRequired = false; let hasUnknownDietaryRequirements = false;
    for (const pref of preferences) {
      const value = pref.data()?.halalRequired;
      if (value === true) halalRequired = true;
      else if (value !== false) hasUnknownDietaryRequirements = true;
    }
    return {placeId: s.placeId, selectionId, activationId, dietaryRevision,
      membershipRevision: g.membershipRevision ?? 0, halalRequired, hasUnknownDietaryRequirements};
  };
  const initial = await db.runTransaction(snapshot);
  const controller = new AbortController(); const timer = setTimeout(() => controller.abort(), 8000);
  let place: CurrentGroupPlace | null;
  try {
    place = await details(initial.placeId, controller.signal);
  } catch (_) {
    throw new HttpsError("unavailable", "Restaurant validation is unavailable. Please try again.");
  } finally {
    clearTimeout(timer);
  }
  if (!place || place.placeId !== initial.placeId) throw new HttpsError("unavailable", "Restaurant validation is unavailable. Please try again.");
  const eligible = !initial.halalRequired || place.halalStatus === "google_listed_halal" || place.halalStatus === "officially_verified";
  return db.runTransaction(async (tx) => {
    const current = await snapshot(tx);
    if (current.activationId !== initial.activationId || current.placeId !== initial.placeId || current.dietaryRevision !== initial.dietaryRevision ||
        current.membershipRevision !== initial.membershipRevision || current.halalRequired !== initial.halalRequired ||
        current.hasUnknownDietaryRequirements !== initial.hasUnknownDietaryRequirements) {
      throw new HttpsError("aborted", "Group or selection changed. Please try again.");
    }
    if (!eligible) {
      tx.delete(selected);
      return {state: "invalidated" as const};
    }
    tx.update(selected, {validationState: "valid",
      hasUnknownDietaryRequirements: current.hasUnknownDietaryRequirements});
    return {state: "valid" as const, hasUnknownDietaryRequirements: current.hasUnknownDietaryRequirements};
  });
}
