/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {ASSISTANT_CLEANUP_GRACE_MS, claimExpiredSession, cleanupExpiredAssistantSessions} from "../src/assistant/cleanup.js";

const now = new Date("2026-11-20T00:00:00Z");

/**
 * A collection-group query fake over [count] candidates that are not user
 * sessions, so each is skipped without a transaction. Records page requests.
 */
function fakeQueue(count: number) {
  const docs = Array.from({length: count}, (_, i) => ({ref: {path: `elsewhere/${i}/assistantSessions/s${i}`}, index: i}));
  const pages: Array<{limit: number; after: number}> = [];
  let writes = 0;
  const query = (limit = 0, after = -1, cutoff?: Timestamp) => ({
    where: (_field: string, _op: string, value: Timestamp) => query(limit, after, value),
    orderBy: () => query(limit, after, cutoff),
    limit: (n: number) => query(n, after, cutoff),
    startAfter: (doc: {index: number}) => query(limit, doc.index, cutoff),
    get: async () => {
      pages.push({limit, after});
      assert.equal(cutoff?.toMillis(), now.getTime() - ASSISTANT_CLEANUP_GRACE_MS);
      const page = docs.slice(after + 1, after + 1 + limit);
      return {docs: page, size: page.length};
    },
  });
  const db = {
    collectionGroup: (name: string) => {
      assert.equal(name, "assistantSessions");
      return query();
    },
    runTransaction: async () => {
      writes++;
      throw new Error("no transaction expected");
    },
  } as unknown as Firestore;
  return {db, pages, writes: () => writes};
}

test("cleanup pages through candidates in bounded batches", async () => {
  const {db, pages, writes} = fakeQueue(7);
  const report = await cleanupExpiredAssistantSessions(db, {dryRun: false, now, batchSize: 3});
  assert.deepEqual(pages, [{limit: 3, after: -1}, {limit: 3, after: 2}, {limit: 3, after: 5}]);
  assert.deepEqual(report, {dryRun: false, inspected: 7, eligible: 0, completed: 0, pending: 0, skipped: 7, failed: 0, stoppedBy: "done"});
  assert.equal(writes(), 0, "non-user documents are never claimed");
});

test("cleanup stops at the per-run session limit", async () => {
  const {db} = fakeQueue(9);
  const report = await cleanupExpiredAssistantSessions(db, {dryRun: false, now, batchSize: 4, maxSessions: 5});
  assert.equal(report.inspected, 5);
  assert.equal(report.stoppedBy, "session_limit");
});

test("cleanup stops starting new sessions once the time budget is spent", async () => {
  const {db} = fakeQueue(9);
  let time = 0;
  const report = await cleanupExpiredAssistantSessions(db, {dryRun: false, now, batchSize: 4, timeBudgetMs: 3_000, clock: () => {
    const current = time;
    time += 1_000;
    return current;
  }});
  // Clock reads: start (0), then 1000 and 2000 allow two sessions; 3000 stops.
  assert.equal(report.inspected, 2);
  assert.equal(report.stoppedBy, "time_budget");
});

test("a dry-run claim only reads, and applies the grace period to server time", async () => {
  const at = (ms: number) => ({
    get: async () => ({exists: true, data: () => ({expiresAt: Timestamp.fromMillis(ms)}), readTime: Timestamp.fromDate(now)}),
  });
  const db = {runTransaction: async () => assert.fail("dry run must not open a transaction")} as unknown as Firestore;
  const ref = (ms: number) => at(ms) as unknown as FirebaseFirestore.DocumentReference;
  assert.equal(await claimExpiredSession(db, ref(now.getTime() - ASSISTANT_CLEANUP_GRACE_MS), now, true), "eligible");
  assert.equal(await claimExpiredSession(db, ref(now.getTime() - ASSISTANT_CLEANUP_GRACE_MS + 1), now, true), "skipped");
  assert.equal(await claimExpiredSession(db, ref(now.getTime() + 86_400_000), now, true), "skipped");
});
