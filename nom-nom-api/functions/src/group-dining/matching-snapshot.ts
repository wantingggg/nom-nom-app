/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {GroupAggregationContract} from "./contract.js";
import {aggregateGroupPreferences} from "./aggregation.js";

export interface MatchingSnapshot {
  groupId: string;
  version: number;
  membershipRevision: number;
  preferences: GroupAggregationContract;
}

/** Read a host-authorized, transactionally consistent snapshot for matching. */
export async function readMatchingSnapshot(
  db: Firestore, groupId: string, hostUid: string,
): Promise<MatchingSnapshot> {
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId)) {
    throw new HttpsError("invalid-argument", "Invalid group.");
  }
  const ref = db.collection("groups").doc(groupId);
  return db.runTransaction(async (tx) => {
    const group = (await tx.get(ref)).data();
    if (group?.status !== "open" || group.hostUid !== hostUid) {
      throw new HttpsError("permission-denied", "Group is unavailable.");
    }
    const members = await tx.get(ref.collection("members"));
    if (members.size < 2) {
      throw new HttpsError("failed-precondition", "At least 2 members are required to generate group recommendations.");
    }
    if (members.size > 20 || members.size !== group.memberCount ||
        group.readyCount !== members.size || group.allReady !== true ||
        !members.docs.some((member) => member.id === hostUid) ||
        members.docs.some((member) => member.get("ready") !== true) ||
        !Number.isSafeInteger(group.version)) {
      throw new HttpsError("failed-precondition", "All group members must be ready.");
    }
    const refs = members.docs.map((member) => ref.collection("privatePreferences").doc(member.id));
    const preferences = await tx.getAll(...refs);
    if (preferences.some((snapshot) => !snapshot.exists)) {
      throw new HttpsError("failed-precondition", "All group members must submit preferences.");
    }
    try {
      return {groupId, version: group.version, membershipRevision: group.membershipRevision ?? 0,
        preferences: aggregateGroupPreferences(group.location, preferences.map((item) => item.data()))};
    } catch (_) {
      throw new HttpsError("failed-precondition", "Group preferences are invalid.");
    }
  });
}
