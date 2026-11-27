/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {createHash, randomBytes, randomInt} from "node:crypto";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import * as logger from "firebase-functions/logger";
import {validateGroupPreferences} from "./contract.js";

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

export async function groupOperation(db: Firestore, uid: string, name: string, input: unknown, now?: number, generateCode?: () => string, sixDigitEnabled = false): Promise<Record<string, unknown>> {
  const data = object(input);
  const action = data.action;
  const clock = () => now ?? Date.now();
  if (action === "create") {
    const title = text(data.name, 60);
    const location = object(data.location);
    const lat = location.latitude; const lng = location.longitude;
    if (typeof lat !== "number" || !Number.isFinite(lat) || Math.abs(lat) > 90 ||
        typeof lng !== "number" || !Number.isFinite(lng) || Math.abs(lng) > 180) {
      throw new HttpsError("invalid-argument", "Choose a valid shared location.");
    }
    const label = text(location.label, 100);
    const ref = db.collection("groups").doc();
    const createdAt = Timestamp.fromMillis(clock());
    for (let attempt = 0; attempt < 10; attempt++) {
      const code = generateCode ? generateCode() : sixDigitEnabled ? randomInt(1000000).toString().padStart(6, "0") : randomBytes(16).toString("hex").toUpperCase();
      if (!(sixDigitEnabled ? /^[0-9]{6}$/ : /^[A-F0-9]{32}$/).test(code)) throw new Error("Invalid invitation generator.");
      const invite = db.collection("groupInvitations").doc(code);
      const created = await db.runTransaction(async (tx) => {
        if ((await tx.get(invite)).exists) return false;
        tx.create(ref, {name: title, hostUid: uid, hostName: name, location: {latitude: lat, longitude: lng, label}, code,
          status: "open", memberCount: 1, readyCount: 0, allReady: false, version: 1, createdAt});
        tx.create(ref.collection("members").doc(uid), {name, ready: false, version: 0, joinedAt: createdAt});
        tx.create(invite, {groupId: ref.id});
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
    return db.runTransaction(async (tx) => {
      const invitation = await tx.get(invite);
      const id = invitation.data()?.groupId;
      if (!invitation.exists || typeof id !== "string" ||
          !/^[A-Za-z0-9_-]{20}$/.test(id)) {
        throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      }
      const ref = db.collection("groups").doc(id);
      const [snapshot, member] = await tx.getAll(ref, ref.collection("members").doc(uid));
      const group = snapshot.data();
      if (!active(group) || group?.code !== code) throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      if (member.exists) return {groupId: id};
      if (group.memberCount >= maxMembers) throw new HttpsError("not-found", "Invitation is invalid or unavailable.");
      tx.create(member.ref, {name, ready: false, version: 0, joinedAt: Timestamp.fromMillis(clock())});
      tx.update(ref, {memberCount: group.memberCount + 1, allReady: false, version: group.version + 1});
      return {groupId: id};
    });
  }
  const id = groupId(data.groupId);
  const ref = db.collection("groups").doc(id);
  const memberRef = ref.collection("members").doc(uid);
  return db.runTransaction(async (tx) => {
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
      tx.set(ref.collection("privatePreferences").doc(uid), preferences);
      tx.update(memberRef, {ready: true, version: (member.data()?.version ?? 0) + 1});
      const readyCount = group.readyCount + (member.data()?.ready === true ? 0 : 1);
      tx.update(ref, {readyCount, allReady: readyCount === group.memberCount, version: group.version + 1});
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
      return {groupId: id, allReady: group.memberCount > 0 && group.readyCount === group.memberCount, version: group.version};
    }
    if (action === "leave") {
      if (group.hostUid === uid) {
        tx.update(ref, {status: "closed", allReady: false, version: group.version + 1, closedAt: Timestamp.fromMillis(clock())});
        tx.delete(db.collection("groupInvitations").doc(group.code));
      } else {
        tx.delete(memberRef);
        tx.delete(ref.collection("privatePreferences").doc(uid));
        const memberCount = group.memberCount - 1;
        const readyCount = group.readyCount - (member.data()?.ready === true ? 1 : 0);
        tx.update(ref, {memberCount, readyCount, allReady: memberCount > 0 && readyCount === memberCount,
          version: group.version + 1});
      }
      return {groupId: id};
    }
    throw new HttpsError("invalid-argument", "Unsupported group action.");
  });
}
