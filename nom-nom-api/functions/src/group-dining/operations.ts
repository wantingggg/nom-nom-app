/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {randomBytes} from "node:crypto";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {validateGroupPreferences} from "./contract.js";

const lifetimeMs = 24 * 60 * 60 * 1000;
const maxMembers = 20;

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

function active(group: FirebaseFirestore.DocumentData | undefined, now: number): group is FirebaseFirestore.DocumentData {
  return !!group && group.status === "open" && group.expiresAt instanceof Timestamp && group.expiresAt.toMillis() > now;
}

export async function groupOperation(db: Firestore, uid: string, name: string, input: unknown, now?: number): Promise<Record<string, unknown>> {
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
    const code = randomBytes(16).toString("hex").toUpperCase();
    const ref = db.collection("groups").doc();
    const invite = db.collection("groupInvitations").doc(code);
    const createdAt = Timestamp.fromMillis(clock());
    const expiresAt = Timestamp.fromMillis(createdAt.toMillis() + lifetimeMs);
    await db.runTransaction(async (tx) => {
      if ((await tx.get(invite)).exists) throw new HttpsError("aborted", "Please try creating the group again.");
      tx.create(ref, {name: title, hostUid: uid, hostName: name, location: {latitude: lat, longitude: lng, label}, code,
        status: "open", memberCount: 1, readyCount: 0, allReady: false, version: 1, createdAt, expiresAt});
      tx.create(ref.collection("members").doc(uid), {name, ready: false, version: 0, joinedAt: createdAt});
      tx.create(invite, {groupId: ref.id, expiresAt});
    });
    return {groupId: ref.id};
  }
  if (action === "join") {
    const code = text(data.code, 32).toUpperCase();
    if (!/^[0-9A-F]{32}$/.test(code)) throw new HttpsError("not-found", "Invitation is invalid or expired.");
    const invite = db.collection("groupInvitations").doc(code);
    return db.runTransaction(async (tx) => {
      const invitation = await tx.get(invite);
      const id = invitation.data()?.groupId;
      const inviteExpiry = invitation.data()?.expiresAt;
      if (!invitation.exists || !(inviteExpiry instanceof Timestamp) ||
          inviteExpiry.toMillis() <= clock() || typeof id !== "string" ||
          !/^[A-Za-z0-9_-]{20}$/.test(id)) {
        throw new HttpsError("not-found", "Invitation is invalid or expired.");
      }
      const ref = db.collection("groups").doc(id);
      const [snapshot, member] = await tx.getAll(ref, ref.collection("members").doc(uid));
      const group = snapshot.data();
      if (!active(group, clock()) || group?.code !== code) throw new HttpsError("not-found", "Invitation is invalid or expired.");
      if (member.exists) return {groupId: id};
      if (group.memberCount >= maxMembers) throw new HttpsError("resource-exhausted", "The group is full.");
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
    if (!active(group, clock()) || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    if (action === "preferences") {
      let preferences;
      try {
        preferences = validateGroupPreferences(data.preferences);
      } catch (_) {
        throw new HttpsError("invalid-argument", "Please check your dining preferences.");
      }
      tx.update(memberRef, {preferences, ready: true, version: (member.data()?.version ?? 0) + 1});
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
