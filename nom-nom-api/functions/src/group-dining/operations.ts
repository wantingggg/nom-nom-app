/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {createHash, randomBytes, randomInt} from "node:crypto";
import {FieldPath, FieldValue, Firestore, Timestamp, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";
import {validateGroupPreferences} from "./contract.js";
import {commitGroupNotifications, noNotifications, prepareGroupNotifications} from "../notifications/events.js";

const maxMembers = 20;
const joinWindowMs = 15 * 60 * 1000;

async function reserveJoinAttempt(db: Firestore, uid: string, now: number): Promise<void> {
  const bucket = Math.floor(now / joinWindowMs);
  const user = createHash("sha256").update(uid).digest("hex");
  const refs = [db.collection("groupJoinLimits").doc(`user_${user}`), db.collection("groupJoinLimits").doc("global")];
  const allowed = await db.runTransaction(async (tx) => {
    const docs = await tx.getAll(...refs);
    const counts = docs.map((doc) => doc.data()?.bucket === bucket ? doc.data()?.count ?? 0 : 0);
    if (counts[0] >= 5 || counts[1] >= 100) return false;
    refs.forEach((ref, i) => tx.set(ref, {bucket, count: counts[i] + 1, expiresAt: Timestamp.fromMillis((bucket + 1) * joinWindowMs + 24 * 60 * 60 * 1000)}));
    return true;
  });
  if (!allowed) {
    logger.warn("Group join rate limit reached", {event: "group_join_throttled"});
    throw new HttpsError("resource-exhausted", "Please wait before trying again.");
  }
}

function text(value: unknown, max: number): string {
  if (typeof value !== "string" || !value.trim() || value.trim().length > max) {
    throw new HttpsError("invalid-argument", "Please check the group details.");
  }
  return value.trim();
}

function object(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new HttpsError("invalid-argument", "Invalid group request.");
  }
  return value as Record<string, unknown>;
}

function groupId(value: unknown): string {
  const id = text(value, 30);
  if (!/^[A-Za-z0-9_-]{20}$/.test(id)) throw new HttpsError("invalid-argument", "Invalid group.");
  return id;
}

function active(group: FirebaseFirestore.DocumentData | undefined): group is FirebaseFirestore.DocumentData {
  return !!group && group.status === "open";
}

// Legacy membership documents are keyed by UID and have no queryable UID field.
// Bound reconciliation and fail closed rather than overlook a membership.
async function candidateGroups(db: Firestore): Promise<FirebaseFirestore.DocumentReference[]> {
  const groups = await db.collection("groups").where("status", "==", "open").limit(201).get();
  if (groups.size > 200) throw new HttpsError("failed-precondition", "Group membership requires reconciliation.");
  return groups.docs.map((group) => group.ref);
}

async function activeMembership(db: Firestore, tx: Transaction, uid: string, groups: FirebaseFirestore.DocumentReference[]): Promise<string | null> {
  const lock = db.collection("groupActiveMemberships").doc(uid);
  const marker = await tx.get(lock);
  const refs = groups.map((group) => group.collection("members").doc(uid));
  const members = refs.length ? await tx.getAll(...refs) : [];
  const memberGroups = members.filter((member) => member.exists).map((member) => member.ref.parent.parent).filter((ref): ref is FirebaseFirestore.DocumentReference => !!ref);
  // Include the lock target even when a group was created after the initial scan.
  const markedId = marker.data()?.groupId;
  if (typeof markedId === "string" && !memberGroups.some((ref) => ref.id === markedId)) {
    const markedRef = db.collection("groups").doc(markedId);
    if ((await tx.get(markedRef.collection("members").doc(uid))).exists) memberGroups.push(markedRef);
  }
  const current = memberGroups.length ? await tx.getAll(...memberGroups) : [];
  const ids = current.filter((group) => active(group.data())).map((group) => group.id);
  if (ids.length > 1) throw new HttpsError("failed-precondition", "Multiple active groups require reconciliation.");
  // Reading the lock serializes new create/join operations even for new accounts.
  return ids[0] ?? null;
}

/**
 * The "leave" transaction body, shared by the callable and account deletion.
 * A host leaving closes the group; a member leaving updates counts and
 * readiness. With accountDeletion, it also removes what a normal leave keeps
 * until closed-group cleanup: the host's member record, private preferences
 * and name, and a departing member's entries in the current votes.
 */
async function leaveGroup(db: Firestore, tx: Transaction, uid: string, ref: FirebaseFirestore.DocumentReference, now: number, accountDeletion: boolean): Promise<void> {
  const id = ref.id;
  const memberRef = ref.collection("members").doc(uid);
  const votingRef = ref.collection("voting").doc("current");
  const preferencesRef = ref.collection("privatePreferences").doc(uid);
  const membership = db.collection("groupActiveMemberships").doc(uid);
  const [snapshot, member] = await tx.getAll(ref, memberRef);
  const voting = await tx.get(votingRef);
  const group = snapshot.data();
  if (!active(group) || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
  const nextVersion = String(group.version + 1);
  let notices = [noNotifications];
  if (group.hostUid === uid) {
    const members = await tx.get(ref.collection("members"));
    notices = [await prepareGroupNotifications(db, tx, members.docs.map((doc) => doc.id), uid,
      {type: "group_closed", groupId: id, key: nextVersion}, now)];
  } else {
    const remaining = group.memberCount - 1;
    const remainingReady = group.readyCount - (member.data()?.ready === true ? 1 : 0);
    notices = [await prepareGroupNotifications(db, tx, [group.hostUid], uid,
      {type: "member_left", groupId: id, key: nextVersion}, now)];
    // A not-ready member leaving can make everyone else ready.
    if (group.allReady !== true && remaining >= 2 && remainingReady === remaining) {
      notices.push(await prepareGroupNotifications(db, tx, [group.hostUid], uid,
        {type: "all_ready", groupId: id, key: nextVersion}, now));
    }
  }
  tx.delete(membership);
  if (group.hostUid === uid) {
    tx.update(ref, {status: "closed", allReady: false, version: group.version + 1, closedAt: Timestamp.fromMillis(now),
      ...(accountDeletion ? {hostName: FieldValue.delete()} : {})});
    tx.delete(db.collection("groupInvitations").doc(group.code));
    tx.delete(ref.collection("recommendations").doc("current"));
    tx.delete(votingRef);
    if (accountDeletion) {
      tx.delete(memberRef);
      tx.delete(preferencesRef);
    }
  } else {
    if (voting.data()?.source === "assistant") {
      tx.delete(votingRef);
    } else if (accountDeletion && voting.exists) {
      // The membership change already makes this selection stale; this only
      // removes the departed account's ballot data.
      tx.update(votingRef, new FieldPath("votes", uid), FieldValue.delete(),
        new FieldPath("voteRevisions", uid), FieldValue.delete(),
        new FieldPath("voteRequests", uid), FieldValue.delete());
    }
    tx.delete(memberRef);
    tx.delete(preferencesRef);
    const memberCount = group.memberCount - 1;
    const readyCount = group.readyCount - (member.data()?.ready === true ? 1 : 0);
    tx.update(ref, {memberCount, readyCount, allReady: memberCount > 0 && readyCount === memberCount,
      version: group.version + 1, membershipRevision: (group.membershipRevision ?? 0) + 1});
  }
  commitGroupNotifications(tx, ...notices);
}

/**
 * Account deletion: finds the active group with the same server-authoritative
 * lookup as the "active" action and leaves it in the same transaction. Throws,
 * and so blocks deletion, whenever membership cannot be resolved. Idempotent:
 * once the user has left, a retry finds no active group and changes nothing
 * but the (already removed) membership lock.
 */
export async function leaveActiveGroupForAccountDeletion(db: Firestore, uid: string, now = Date.now()): Promise<{groupId: string | null}> {
  const groups = await candidateGroups(db);
  return db.runTransaction(async (tx) => {
    const id = await activeMembership(db, tx, uid, groups);
    if (!id) {
      tx.delete(db.collection("groupActiveMemberships").doc(uid));
      return {groupId: null};
    }
    await leaveGroup(db, tx, uid, db.collection("groups").doc(id), now, true);
    return {groupId: id};
  });
}

export async function groupOperation(db: Firestore, uid: string, name: string, input: unknown, now?: number, generateCode?: () => string, sixDigitEnabled = false, membershipWritesEnabled = true): Promise<Record<string, unknown>> {
  const data = object(input);
  const action = data.action;
  if (!membershipWritesEnabled && (action === "create" || action === "join")) {
    throw new HttpsError("unavailable", "Creating and joining groups is temporarily unavailable.");
  }
  const clock = () => now ?? Date.now();
  const membership = db.collection("groupActiveMemberships").doc(uid);
  if (action === "active") {
    const groups = await candidateGroups(db);
    return db.runTransaction(async (tx) => {
      const id = await activeMembership(db, tx, uid, groups);
      if (id) tx.set(membership, {groupId: id});
      else tx.delete(membership);
      return {groupId: id};
    });
  }
  if (action === "create") {
    const title = text(data.name, 60);
    const location = object(data.location);
    const lat = location.latitude; const lng = location.longitude;
    if (typeof lat !== "number" || !Number.isFinite(lat) || Math.abs(lat) > 90 ||
        typeof lng !== "number" || !Number.isFinite(lng) || Math.abs(lng) > 180) {
      throw new HttpsError("invalid-argument", "Choose a valid shared location.");
    }
    const label = text(location.label, 100);
    const groups = await candidateGroups(db);
    const ref = db.collection("groups").doc();
    const createdAt = Timestamp.fromMillis(clock());
    for (let attempt = 0; attempt < 10; attempt++) {
      const code = generateCode ? generateCode() : sixDigitEnabled ? randomInt(1000000).toString().padStart(6, "0") : randomBytes(16).toString("hex").toUpperCase();
      if (!(sixDigitEnabled ? /^[0-9]{6}$/ : /^[A-F0-9]{32}$/).test(code)) throw new Error("Invalid invitation generator.");
      const invite = db.collection("groupInvitations").doc(code);
      const created = await db.runTransaction(async (tx) => {
        const existing = await activeMembership(db, tx, uid, groups);
        if ((await tx.get(invite)).exists) return false;
        if (existing) throw new HttpsError("failed-precondition", "Leave your active group first.");
        tx.create(ref, {name: title, hostUid: uid, hostName: name, location: {latitude: lat, longitude: lng, label}, code,
          status: "open", memberCount: 1, readyCount: 0, allReady: false, version: 1, createdAt});
        tx.create(ref.collection("members").doc(uid), {name, ready: false, version: 0, joinedAt: createdAt});
        tx.create(invite, {groupId: ref.id});
        tx.set(membership, {groupId: ref.id});
        return true;
      });
      if (created) return {groupId: ref.id};
    }
    throw new HttpsError("resource-exhausted", "Unable to create a group right now.");
  }
  if (action === "join") {
    await reserveJoinAttempt(db, uid, clock());
    const code = typeof data.code === "string" ? data.code.trim().toUpperCase() : "";
    if (!/^(?:[0-9]{6}|[0-9A-F]{32})$/.test(code)) throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
    const invite = db.collection("groupInvitations").doc(code);
    const groups = await candidateGroups(db);
    return db.runTransaction(async (tx) => {
      const existing = await activeMembership(db, tx, uid, groups);
      const invitation = await tx.get(invite);
      const id = invitation.data()?.groupId;
      if (!invitation.exists || typeof id !== "string" ||
          !/^[A-Za-z0-9_-]{20}$/.test(id)) {
        throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      }
      const ref = db.collection("groups").doc(id);
      const votingRef = ref.collection("voting").doc("current");
      const [snapshot, member, voting] = await tx.getAll(ref, ref.collection("members").doc(uid), votingRef);
      const group = snapshot.data();
      if (!active(group) || group?.code !== code) throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      if (existing && existing !== id) throw new HttpsError("failed-precondition", "Leave your active group first.");
      if (member.exists) {
        tx.set(membership, {groupId: id});
        return {groupId: id};
      }
      if (group.memberCount >= maxMembers) throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      const joined = await prepareGroupNotifications(db, tx, [group.hostUid], uid,
        {type: "member_joined", groupId: id, key: String(group.version + 1)}, clock());
      if (voting.data()?.source === "assistant") tx.delete(votingRef);
      tx.create(member.ref, {name, ready: false, version: 0, joinedAt: Timestamp.fromMillis(clock())});
      tx.set(membership, {groupId: id});
      tx.update(ref, {memberCount: group.memberCount + 1, allReady: false, version: group.version + 1,
        membershipRevision: (group.membershipRevision ?? 0) + 1});
      commitGroupNotifications(tx, joined);
      return {groupId: id};
    });
  }
  const id = groupId(data.groupId);
  const ref = db.collection("groups").doc(id);
  const memberRef = ref.collection("members").doc(uid);
  if (action === "leave") {
    return db.runTransaction(async (tx) => {
      await leaveGroup(db, tx, uid, ref, clock(), false);
      return {groupId: id};
    });
  }
  return db.runTransaction(async (tx) => {
    const votingRef = ref.collection("voting").doc("current");
    const [snapshot, member] = await tx.getAll(ref, memberRef);
    const group = snapshot.data();
    if (!active(group) || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    if (action === "preferences") {
      let preferences;
      try {
        preferences = validateGroupPreferences(data.preferences);
      } catch (_) {
        throw new HttpsError("invalid-argument", "Please check your dining preferences.");
      }
      const preferencesRef = ref.collection("privatePreferences").doc(uid);
      const validityRef = ref.collection("internal").doc("assistantValidity");
      const [previousPreferences, selection, validity] = await tx.getAll(preferencesRef, votingRef, validityRef);
      const previousHalal = previousPreferences.data()?.halalRequired;
      const halalChanged = previousHalal !== preferences.halalRequired;
      const revision = validity.data()?.dietaryRevision ?? 0;
      if (!Number.isSafeInteger(revision) || revision < 0) throw new HttpsError("failed-precondition", "Dietary context is unavailable.");
      const readyCount = group.readyCount + (member.data()?.ready === true ? 0 : 1);
      // Only the change that makes every member ready, never later edits.
      const allReady = group.allReady !== true && group.memberCount >= 2 && readyCount === group.memberCount ?
        await prepareGroupNotifications(db, tx, [group.hostUid], uid,
          {type: "all_ready", groupId: id, key: String(group.version + 1)}, clock()) : noNotifications;
      if (halalChanged && selection.data()?.source === "assistant") {
        tx.update(votingRef, {validationState: "pending"});
      }
      if (halalChanged) tx.set(validityRef, {dietaryRevision: revision + 1}, {merge: true});
      tx.set(preferencesRef, preferences);
      tx.update(memberRef, {ready: true, version: (member.data()?.version ?? 0) + 1});
      tx.update(ref, {readyCount, allReady: readyCount === group.memberCount, version: group.version + 1});
      commitGroupNotifications(tx, allReady);
      return {groupId: id};
    }
    if (action === "unready") {
      const readyCount = group.readyCount - (member.data()?.ready === true ? 1 : 0);
      tx.update(memberRef, {ready: false, version: (member.data()?.version ?? 0) + 1});
      tx.update(ref, {readyCount, allReady: false, version: group.version + 1});
      return {groupId: id};
    }
    if (action === "matchingEligibility") {
      if (group.hostUid !== uid) throw new HttpsError("permission-denied", "Only the host can start matching.");
      return {groupId: id, allReady: group.memberCount >= 2 && group.readyCount === group.memberCount, version: group.version};
    }
    throw new HttpsError("invalid-argument", "Unsupported group action.");
  });
}
