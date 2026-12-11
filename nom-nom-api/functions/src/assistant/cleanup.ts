/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {DocumentReference, Firestore, QueryDocumentSnapshot, Timestamp} from "firebase-admin/firestore";
import {DeleteCollection, hasDeletionMarker, purgeMarkedSession, transactionTime} from "./session-repository.js";

/** Sessions are cleaned up only once expired for at least this long. */
export const ASSISTANT_CLEANUP_GRACE_MS = 60 * 60 * 1000;

export interface AssistantCleanupOptions {
  /** When true, reads and verifies candidates but writes and deletes nothing. */
  dryRun: boolean;
  now?: Date;
  /** Candidates fetched per query page. */
  batchSize?: number;
  /** Candidates inspected per run, across pages. */
  maxSessions?: number;
  /** Stop starting new sessions after this long (the function timeout is longer). */
  timeBudgetMs?: number;
  /** Measures the time budget only (injectable for tests). */
  clock?: () => number;
  deleteCollection?: DeleteCollection;
}

/** Aggregate counts only: never identifiers or conversation content. */
export interface AssistantCleanupReport {
  dryRun: boolean;
  /** Candidates returned by the expiry query and examined. */
  inspected: number;
  /** Verified in a transaction as expired beyond the grace period or marked for deletion. */
  eligible: number;
  /** Physically deleted (all messages, then the session). */
  completed: number;
  /** Claimed and hidden, but documents remain; retried on a later run. */
  pending: number;
  /** No longer eligible when re-read (renewed, already gone, or not a user session). */
  skipped: number;
  /** Verification or claim failed; left untouched for a later run. */
  failed: number;
  stoppedBy: "done" | "session_limit" | "time_budget";
}

type Verdict = "claimed" | "eligible" | "skipped";

function isUserSession(ref: DocumentReference): boolean {
  const parts = ref.path.split("/");
  return parts.length === 4 && parts[0] === "users" && parts[2] === "assistantSessions";
}

function eligible(data: Record<string, unknown> | undefined, at: Date): boolean {
  if (!data) return false;
  if (hasDeletionMarker(data)) return true;
  return data.expiresAt instanceof Timestamp && data.expiresAt.toMillis() <= at.getTime() - ASSISTANT_CLEANUP_GRACE_MS;
}

/**
 * Re-reads [ref] and, only if it is still expired beyond the grace period or
 * already marked for deletion, claims it in the same transaction: the
 * deletion marker is set (closing it to commits, reads and Group Dining
 * selection) and `expiresAt` moves to the back of the cleanup queue, so a
 * session that keeps failing cannot hold up others on later runs. A stale
 * query result for a renewed session is skipped untouched. Dry runs only read.
 */
export async function claimExpiredSession(db: Firestore, ref: DocumentReference, now: Date, dryRun: boolean): Promise<Verdict> {
  if (dryRun) {
    const snapshot = await ref.get();
    return snapshot.exists && eligible(snapshot.data(), transactionTime(snapshot, now)) ? "eligible" : "skipped";
  }
  return db.runTransaction(async (tx) => {
    const snapshot = await tx.get(ref);
    const data = snapshot.data();
    const at = transactionTime(snapshot, now);
    if (!snapshot.exists || !eligible(data, at)) return "skipped";
    tx.update(ref, {
      ...(hasDeletionMarker(data) ? {} : {deletedAt: Timestamp.fromDate(at)}),
      // Strictly after this run's cutoff (at >= now), so it is not revisited this run.
      expiresAt: Timestamp.fromMillis(at.getTime() - ASSISTANT_CLEANUP_GRACE_MS + 1),
      cleanupClaimedAt: Timestamp.fromDate(at),
    });
    return "claimed";
  });
}

/**
 * Deletes Assistant sessions that expired more than an hour ago, and finishes
 * manual deletions left pending. Each candidate is verified and claimed in a
 * transaction before any message is deleted, then purged with the same logic
 * as manual deletion. Bounded by [batchSize], [maxSessions] and [timeBudgetMs];
 * a failing session is counted and skipped so the run continues.
 */
export async function cleanupExpiredAssistantSessions(db: Firestore, options: AssistantCleanupOptions): Promise<AssistantCleanupReport> {
  const clock = options.clock ?? Date.now;
  const started = clock();
  // [clock] only measures the time budget; expiry always uses real time.
  const now = options.now ?? new Date();
  const batchSize = options.batchSize ?? 50;
  const maxSessions = options.maxSessions ?? 500;
  const timeBudgetMs = options.timeBudgetMs ?? 240_000;
  const deleteCollection = options.deleteCollection ?? ((collection) => db.recursiveDelete(collection));
  const cutoff = Timestamp.fromMillis(now.getTime() - ASSISTANT_CLEANUP_GRACE_MS);
  const report: AssistantCleanupReport = {dryRun: options.dryRun, inspected: 0, eligible: 0, completed: 0, pending: 0, skipped: 0, failed: 0, stoppedBy: "done"};

  let after: QueryDocumentSnapshot | undefined;
  for (;;) {
    let query = db.collectionGroup("assistantSessions").where("expiresAt", "<=", cutoff).orderBy("expiresAt").limit(batchSize);
    if (after) query = query.startAfter(after);
    const page = await query.get();
    for (const candidate of page.docs) {
      if (report.inspected >= maxSessions) {
        report.stoppedBy = "session_limit";
        return report;
      }
      if (clock() - started >= timeBudgetMs) {
        report.stoppedBy = "time_budget";
        return report;
      }
      report.inspected++;
      after = candidate;
      if (!isUserSession(candidate.ref)) {
        report.skipped++;
        continue;
      }
      try {
        const verdict = await claimExpiredSession(db, candidate.ref, now, options.dryRun);
        if (verdict === "skipped") {
          report.skipped++;
          continue;
        }
        report.eligible++;
        if (verdict === "eligible") continue;
        report[await purgeMarkedSession(db, candidate.ref, deleteCollection) === "complete" ? "completed" : "pending"]++;
      } catch (_) {
        report.failed++;
      }
    }
    if (page.size < batchSize) return report;
  }
}
