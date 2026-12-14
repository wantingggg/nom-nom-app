/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {DocumentData, DocumentReference, Firestore, Timestamp, Transaction} from "firebase-admin/firestore";

export const groupNotificationTypes = [
  "member_joined", "member_left", "all_ready", "recommendations_ready",
  "restaurant_selected", "all_voted", "restaurant_confirmed", "group_closed",
] as const;
export type GroupNotificationType = typeof groupNotificationTypes[number];

/** Notifications are hidden after this age and removed by TTL on expiresAt. */
export const notificationRetentionMs = 30 * 24 * 60 * 60 * 1000;
export const notificationIdPattern = /^[A-Za-z0-9_-]{1,200}$/;
const uidPattern = /^[A-Za-z0-9_-]{1,128}$/;

/** Off unless IN_APP_NOTIFICATIONS_ENABLED is exactly "true". */
export function inAppNotificationsEnabled(env: NodeJS.ProcessEnv = process.env): boolean {
  return env.IN_APP_NOTIFICATIONS_ENABLED === "true";
}

export interface GroupNotificationEvent {
  type: GroupNotificationType;
  groupId: string;
  /** Identifies this one occurrence, e.g. the group version or selection ID. */
  key: string;
  source?: "group_recommendation" | "assistant";
  replaced?: boolean;
}

/** Deterministic per occurrence, so retries can never create a second copy. */
export function notificationId(event: GroupNotificationEvent): string {
  const id = `${event.groupId}_${event.type}_${event.key}`;
  if (!notificationIdPattern.test(id)) throw new Error("Invalid notification identifier.");
  return id;
}

export interface PreparedNotifications {
  writes: Array<{ref: DocumentReference; data: DocumentData}>;
}

export const noNotifications: PreparedNotifications = {writes: []};

/**
 * Reads phase: call before the transaction's first write. Skips the actor
 * and anyone who already has this notification, so a retry neither duplicates
 * it nor resets its read status. Stores only application-owned fields.
 */
export async function prepareGroupNotifications(
  db: Firestore, tx: Transaction, recipients: readonly string[], actorUid: string | null,
  event: GroupNotificationEvent, now: number, enabled = inAppNotificationsEnabled(),
): Promise<PreparedNotifications> {
  if (!enabled) return noNotifications;
  const targets = [...new Set(recipients)].filter((uid) => uid !== actorUid && uidPattern.test(uid));
  if (targets.length === 0) return noNotifications;
  const id = notificationId(event);
  const refs = targets.map((uid) => db.collection("users").doc(uid).collection("notifications").doc(id));
  const existing = await tx.getAll(...refs);
  const data: DocumentData = {
    type: event.type,
    groupId: event.groupId,
    ...(event.source === undefined ? {} : {source: event.source}),
    ...(event.replaced === undefined ? {} : {replaced: event.replaced}),
    createdAt: Timestamp.fromMillis(now),
    expiresAt: Timestamp.fromMillis(now + notificationRetentionMs),
    read: false,
    readAt: null,
  };
  return {writes: refs.filter((_, index) => !existing[index].exists).map((ref) => ({ref, data}))};
}

/** Writes phase: commits with the group change, or not at all. */
export function commitGroupNotifications(tx: Transaction, ...prepared: PreparedNotifications[]): void {
  for (const batch of prepared) {
    for (const write of batch.writes) tx.create(write.ref, write.data);
  }
}
