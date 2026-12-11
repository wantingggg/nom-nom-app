/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {assistantFeatureEpoch} from "./assistant-feature.js";
import {AssistantProvenanceOptions, resolveAssistantProvenance} from "./assistant-provenance.js";

/**
 * A private, server-side snapshot. It contains aggregate dietary information only.
 * The caller must re-read and verify this context in its committing transaction;
 * this function alone does not authorize a later write.
 */
export interface AssistantSelectionContext {
  groupVersion: number;
  membershipRevision: number;
  dietaryRevision: number;
  generationRevision: number;
  activationId: string;
  recommendationGenerationId: string;
  recommendationMessageId: string;
  hasUnknownDietaryRequirements: boolean;
  halalRequired: boolean;
}

export async function readAssistantSelectionContext(
  db: Firestore,
  uid: string | null,
  input: unknown,
  now = Date.now(),
  options: AssistantProvenanceOptions = {},
): Promise<AssistantSelectionContext> {
  return db.runTransaction((tx) => readAssistantSelectionContextInTransaction(db, tx, uid, input, now, options));
}

export async function readAssistantSelectionContextInTransaction(
  db: Firestore, tx: Transaction, uid: string | null, input: unknown, now = Date.now(),
  options: AssistantProvenanceOptions = {},
): Promise<AssistantSelectionContext> {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid selection.");
  const data = input as Record<string, unknown>;
  const validId = (value: unknown, length = 300) => typeof value === "string" && new RegExp(`^[A-Za-z0-9_-]{1,${length}}$`).test(value);
  if (data.action !== "selectAssistant" || !validId(data.groupId, 20) || (data.groupId as string).length !== 20 ||
      !validId(data.sessionId, 100) || !validId(data.generationId, 100) || !validId(data.messageId, 100) ||
      !validId(data.placeId) || (data.placeId as string).length < 5 ||
      !Number.isSafeInteger(data.groupVersion) || (data.groupVersion as number) < 0) {
    throw new HttpsError("invalid-argument", "Invalid selection.");
  }
  const group = db.collection("groups").doc(data.groupId as string);
  const session = db.collection("users").doc(uid).collection("assistantSessions").doc(data.sessionId as string);
  {
    const activationId = await assistantFeatureEpoch(db, tx);
    const [groupSnap, memberSnap, sessionSnap, validitySnap] = await tx.getAll(group, group.collection("members").doc(uid), session, group.collection("internal").doc("assistantValidity"));
    const g = groupSnap.data();
    const dietaryRevision = validitySnap.data()?.dietaryRevision ?? 0;
    const generationRevision = validitySnap.data()?.generationRevision ?? 0;
    if (g?.status !== "open" || !memberSnap.exists || g.hostUid !== uid) throw new HttpsError("permission-denied", "Group is unavailable.");
    if (!Number.isSafeInteger(g.memberCount) || g.memberCount < 2 || g.memberCount > 20 || g.version !== data.groupVersion ||
        (g.membershipRevision !== undefined && (!Number.isSafeInteger(g.membershipRevision) || g.membershipRevision < 0)) ||
        !Number.isSafeInteger(dietaryRevision) || dietaryRevision < 0 ||
        !Number.isSafeInteger(generationRevision) || generationRevision < 0) {
      throw new HttpsError("failed-precondition", "Group changed or is unavailable.");
    }
    // Exact message and generation, owned by uid, live at transaction time.
    const provenance = await resolveAssistantProvenance(tx, sessionSnap, {generationId: data.generationId as string,
      messageId: data.messageId as string, placeId: data.placeId as string}, options, now);
    const members = await tx.get(group.collection("members"));
    if (members.size !== g.memberCount || !members.docs.some((member) => member.id === uid)) {
      throw new HttpsError("failed-precondition", "Group membership changed.");
    }
    const prefs = await tx.getAll(...members.docs.map((member) => group.collection("privatePreferences").doc(member.id)));
    let halalRequired = false;
    let hasUnknownDietaryRequirements = false;
    for (const pref of prefs) {
      const requirement = pref.data()?.halalRequired;
      if (requirement === true) halalRequired = true;
      else if (requirement !== false) hasUnknownDietaryRequirements = true;
    }
    return {groupVersion: g.version, membershipRevision: g.membershipRevision ?? 0, dietaryRevision, generationRevision, activationId,
      recommendationGenerationId: provenance.generationId, recommendationMessageId: provenance.messageId,
      halalRequired, hasUnknownDietaryRequirements};
  }
}
