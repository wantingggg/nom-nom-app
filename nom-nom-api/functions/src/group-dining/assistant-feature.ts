/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {randomUUID} from "node:crypto";
import {FieldValue, Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

/** Single authoritative switch; absent, malformed or disabled means closed. */
export async function assistantFeatureEpoch(db: Firestore, tx: Transaction): Promise<string> {
  const snapshot = await tx.get(db.collection("systemConfig").doc("groupAssistantSelection"));
  const value = snapshot.data();
  if (value?.enabled !== true || value.schemaVersion !== 1 || typeof value.activationId !== "string" ||
      !/^[A-Za-z0-9_-]{16,100}$/.test(value.activationId)) {
    throw new HttpsError("unavailable", "Assistant group selection is unavailable.");
  }
  return value.activationId;
}

/** Administrative helper only; never expose this function to application clients. */
export async function setAssistantFeatureState(db: Firestore, enabled: boolean): Promise<string> {
  const ref = db.collection("systemConfig").doc("groupAssistantSelection");
  const activationId = randomUUID();
  await db.runTransaction(async (tx) => {
    await tx.get(ref);
    tx.set(ref, {schemaVersion: 1, enabled, activationId, updatedAt: FieldValue.serverTimestamp()});
  });
  return activationId;
}
