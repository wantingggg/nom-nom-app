/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {FieldPath, Firestore, Query, Timestamp} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {groupNotificationTypes, GroupNotificationType, notificationIdPattern, notificationRetentionMs} from "./events.js";

export const notificationPageSize = 20;
export const markReadLimit = 50;
export const markAllReadPageSize = 100;
export const markAllReadPagesPerCall = 5;
/** The badge only needs to know whether there are more than nine. */
export const unreadCountLimit = 100;
const typeSet = new Set<string>(groupNotificationTypes);
const cursorPattern = /^([0-9]{1,15}):([A-Za-z0-9_-]{1,200})$/;

export interface NotificationItem {
  id: string;
  type: GroupNotificationType;
  groupId: string;
  /** Present only while the caller is still a member of the group. */
  groupName: string | null;
  /** The group is open and the caller is a member, at the time of reading. */
  groupAvailable: boolean;
  source?: "group_recommendation" | "assistant";
  replaced?: boolean;
  createdAt: number;
  read: boolean;
}

function input(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new HttpsError("invalid-argument", "Invalid notification request.");
  return value as Record<string, unknown>;
}

/**
 * Unexpired notifications of the caller only, newest first; expired ones are
 * hidden before TTL removes them. Every query uses this explicit order, so the
 * unread ones (list, count and mark-all) share the single composite index
 * read ASC, createdAt DESC. Without it, Firestore orders an inequality
 * ascending and would require a second index.
 */
function visible(db: Firestore, uid: string, now: number, unreadOnly: boolean): Query {
  const base = db.collection("users").doc(uid).collection("notifications")
    .where("createdAt", ">", Timestamp.fromMillis(now - notificationRetentionMs));
  return (unreadOnly ? base.where("read", "==", false) : base)
    .orderBy("createdAt", "desc").orderBy(FieldPath.documentId(), "desc");
}

async function list(db: Firestore, uid: string, data: Record<string, unknown>, now: number) {
  if (data.filter !== "all" && data.filter !== "unread") throw new HttpsError("invalid-argument", "Invalid notification filter.");
  if (data.cursor !== undefined && data.cursor !== null && (typeof data.cursor !== "string" || !cursorPattern.test(data.cursor))) {
    throw new HttpsError("invalid-argument", "Invalid notification page.");
  }
  let query = visible(db, uid, now, data.filter === "unread");
  const cursor = typeof data.cursor === "string" ? cursorPattern.exec(data.cursor) : null;
  if (cursor) query = query.startAfter(Timestamp.fromMillis(Number(cursor[1])), cursor[2]);
  const page = await query.limit(notificationPageSize + 1).get();
  const docs = page.docs.slice(0, notificationPageSize);
  const groupIds = [...new Set(docs.map((doc) => doc.get("groupId")).filter((id): id is string => typeof id === "string" && /^[A-Za-z0-9_-]{20}$/.test(id)))];
  const groups = new Map<string, {name: string | null; available: boolean}>();
  if (groupIds.length > 0) {
    const refs = groupIds.flatMap((id) => [db.collection("groups").doc(id), db.collection("groups").doc(id).collection("members").doc(uid)]);
    const snapshots = await db.getAll(...refs);
    groupIds.forEach((id, index) => {
      const group = snapshots[index * 2];
      const member = snapshots[index * 2 + 1].exists && group.exists;
      const name = group.get("name");
      groups.set(id, {
        name: member && typeof name === "string" ? name : null,
        available: member && group.get("status") === "open",
      });
    });
  }
  const items: NotificationItem[] = [];
  for (const doc of docs) {
    const value = doc.data();
    const createdAt = value.createdAt;
    if (!typeSet.has(value.type) || typeof value.groupId !== "string" || !(createdAt instanceof Timestamp)) continue;
    const group = groups.get(value.groupId) ?? {name: null, available: false};
    items.push({
      id: doc.id,
      type: value.type,
      groupId: value.groupId,
      groupName: group.name,
      groupAvailable: group.available,
      ...(value.source === "assistant" || value.source === "group_recommendation" ? {source: value.source} : {}),
      ...(typeof value.replaced === "boolean" ? {replaced: value.replaced} : {}),
      createdAt: createdAt.toMillis(),
      read: value.read === true,
    });
  }
  const last = docs[docs.length - 1];
  const lastCreated = last?.get("createdAt");
  return {
    items,
    nextCursor: page.docs.length > notificationPageSize && lastCreated instanceof Timestamp ? `${lastCreated.toMillis()}:${last.id}` : null,
  };
}

async function markRead(db: Firestore, uid: string, data: Record<string, unknown>, now: number) {
  const ids = data.ids;
  if (!Array.isArray(ids) || ids.length === 0 || ids.length > markReadLimit ||
      ids.some((id) => typeof id !== "string" || !notificationIdPattern.test(id))) {
    throw new HttpsError("invalid-argument", "Invalid notifications.");
  }
  const collection = db.collection("users").doc(uid).collection("notifications");
  const refs = [...new Set(ids as string[])].map((id) => collection.doc(id));
  // A transaction, so a notification removed meanwhile is skipped rather than failing the batch.
  return db.runTransaction(async (tx) => {
    const snapshots = await tx.getAll(...refs);
    const unread = snapshots.filter((snapshot) => snapshot.exists && snapshot.get("read") === false);
    unread.forEach((snapshot) => tx.update(snapshot.ref, {read: true, readAt: Timestamp.fromMillis(now)}));
    return {updated: unread.length};
  });
}

async function markAllRead(db: Firestore, uid: string, now: number) {
  let updated = 0;
  for (let page = 0; page < markAllReadPagesPerCall; page++) {
    const count = await db.runTransaction(async (tx) => {
      const snapshot = await tx.get(visible(db, uid, now, true).limit(markAllReadPageSize));
      snapshot.docs.forEach((doc) => tx.update(doc.ref, {read: true, readAt: Timestamp.fromMillis(now)}));
      return snapshot.size;
    });
    updated += count;
    if (count < markAllReadPageSize) return {updated, hasMore: false};
  }
  // The client repeats the call until hasMore is false.
  return {updated, hasMore: true};
}

/** In-app notifications of the signed-in user only. */
export async function notificationOperation(db: Firestore, uid: string | null, value: unknown, now = Date.now()) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  const data = input(value);
  switch (data.action) {
  case "summary": {
    const count = await visible(db, uid, now, true).limit(unreadCountLimit).count().get();
    return {unreadCount: count.data().count};
  }
  case "list": return list(db, uid, data, now);
  case "markRead": return markRead(db, uid, data, now);
  case "markAllRead": return markAllRead(db, uid, now);
  default: throw new HttpsError("invalid-argument", "Invalid notification request.");
  }
}
