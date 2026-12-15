/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {Firestore, Timestamp} from "firebase-admin/firestore";

const retentionMs = 7 * 24 * 60 * 60 * 1000;

/** Aggregate counts only: no group IDs, names, codes or user IDs. */
export interface ClosedGroupCleanupReport {
  groupsFound: number;
  groupsDeleted: number;
  groupsSkipped: number;
  joinLimitsFound: number;
  joinLimitsDeleted: number;
}

/** Deletes eligible closed groups, retaining the parent until descendants are removed. */
export async function cleanupClosedGroups(
  db: Firestore,
  now = Date.now(),
  deleteCollection: (collection: FirebaseFirestore.CollectionReference) => Promise<unknown> =
  (collection) => db.recursiveDelete(collection),
): Promise<ClosedGroupCleanupReport> {
  const report: ClosedGroupCleanupReport = {groupsFound: 0, groupsDeleted: 0, groupsSkipped: 0, joinLimitsFound: 0, joinLimitsDeleted: 0};
  const cutoff = Timestamp.fromMillis(now - retentionMs);
  const groups = await db.collection("groups").where("closedAt", "<=", cutoff).limit(100).get();
  report.groupsFound = groups.size;
  for (const snapshot of groups.docs) {
    const claimed = await db.runTransaction(async (tx) => {
      const current = await tx.get(snapshot.ref);
      const data = current.data();
      if (!data || !["closed", "deleting"].includes(data.status) || !(data.closedAt instanceof Timestamp) || data.closedAt.toMillis() > cutoff.toMillis()) return false;
      tx.update(snapshot.ref, {status: "deleting"});
      return true;
    });
    if (!claimed) {
      report.groupsSkipped++;
      continue;
    }
    for (const collection of await snapshot.ref.listCollections()) {
      await deleteCollection(collection);
    }
    const deleted = await db.runTransaction(async (tx) => {
      const current = await tx.get(snapshot.ref);
      const data = current.data();
      if (data?.status !== "deleting" || !(data.closedAt instanceof Timestamp) || data.closedAt.toMillis() > cutoff.toMillis()) return false;
      if (typeof data.code === "string" && /^(?:[0-9]{6}|[A-F0-9]{32})$/.test(data.code)) {
        const invite = db.collection("groupInvitations").doc(data.code);
        const invitation = await tx.get(invite);
        if (invitation.data()?.groupId === snapshot.id) tx.delete(invite);
      }
      tx.delete(snapshot.ref);
      return true;
    });
    if (deleted) report.groupsDeleted++;
    else report.groupsSkipped++;
  }
  const expiredLimits = await db.collection("groupJoinLimits")
    .where("expiresAt", "<=", Timestamp.fromMillis(now)).limit(200).get();
  report.joinLimitsFound = expiredLimits.size;
  for (const snapshot of expiredLimits.docs) {
    const deleted = await db.runTransaction(async (tx) => {
      const current = await tx.get(snapshot.ref);
      const expiry = current.get("expiresAt");
      if (!(expiry instanceof Timestamp) || expiry.toMillis() > now) return false;
      tx.delete(snapshot.ref);
      return true;
    });
    if (deleted) report.joinLimitsDeleted++;
  }
  return report;
}
