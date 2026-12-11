/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {after, before, beforeEach, test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantSessionNotFoundError,
  FirestoreAssistantSessionRepository,
} from "../src/assistant/session-repository.js";
import {
  ASSISTANT_CLEANUP_GRACE_MS,
  AssistantCleanupOptions,
  claimExpiredSession,
  cleanupExpiredAssistantSessions,
} from "../src/assistant/cleanup.js";
import {cleanupClosedGroups} from "../src/group-dining/cleanup.js";

// The cleanup query spans the whole database, so these tests use their own
// emulator project: other suites' sessions can never be cleaned up mid-test.
const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const projectId = "demo-nomnom-assistant-cleanup";
const day = 86_400_000;
const hour = 3_600_000;
let db: Firestore;
let repository: FirestoreAssistantSessionRepository;

before(() => {
  if (skip) return;
  if (emulator !== "127.0.0.1:18285" || process.env.GCLOUD_PROJECT !== "demo-nomnom-group-phase1") {
    throw new Error("This test only runs against the isolated demo emulator.");
  }
  db = new Firestore({projectId});
  repository = new FirestoreAssistantSessionRepository(db);
});

beforeEach(async () => {
  if (skip) return;
  await db.recursiveDelete(db.collection("users"));
  await db.recursiveDelete(db.collection("groups"));
  await db.recursiveDelete(db.collection("elsewhere"));
});

after(async () => {
  if (skip) return;
  await db.recursiveDelete(db.collection("users"));
  await db.recursiveDelete(db.collection("groups"));
  await db.terminate();
});

const ref = (userId: string, sessionId: string) => db.collection("users").doc(userId).collection("assistantSessions").doc(sessionId);
const messageCount = async (userId: string, sessionId: string) => (await ref(userId, sessionId).collection("assistantMessages").count().get()).data().count;
const allMessages = async () => (await db.collectionGroup("assistantMessages").count().get()).data().count;
const exists = async (userId: string, sessionId: string) => (await ref(userId, sessionId).get()).exists;
const run = (options: Partial<AssistantCleanupOptions> = {}) => cleanupExpiredAssistantSessions(db, {dryRun: false, ...options});

function commitValue(revision: number) {
  return {expectedRevision: revision, state: {schemaVersion: 1 as const, revision, soft: {}, hard: {}, ahpPriorities: []},
    lastRecommendation: null, userMessage: `user ${revision + 1}`, assistantMessage: `assistant ${revision + 1}`,
    responseKind: "clarification", now: new Date()};
}

/** A session with [turns] committed turns whose expiry is then set to [expiresAtMs]. */
async function session(userId: string, turns: number, expiresAtMs?: number): Promise<string> {
  const created = await repository.create(userId, new Date());
  for (let revision = 0; revision < turns; revision++) await repository.commit(userId, created.sessionId, commitValue(revision));
  if (expiresAtMs !== undefined) await ref(userId, created.sessionId).update({expiresAt: Timestamp.fromMillis(expiresAtMs)});
  return created.sessionId;
}

/** Every document's path, data and update time in this project, for zero-mutation checks. */
async function databaseState(): Promise<string> {
  const rows: string[] = [];
  for (const group of ["assistantSessions", "assistantMessages"]) {
    for (const doc of (await db.collectionGroup(group).get()).docs) {
      rows.push(`${doc.ref.path} ${doc.updateTime.toMillis()} ${JSON.stringify(doc.data())}`);
    }
  }
  return rows.sort().join("\n");
}

test("only sessions expired beyond the grace period are deleted, messages first", {skip}, async () => {
  const expired = await session("alice", 3, Date.now() - 2 * hour);
  const inGrace = await session("alice", 2, Date.now() - 30 * 60_000);
  const active = await session("bob", 2);
  const report = await run();
  assert.deepEqual(report, {dryRun: false, inspected: 1, eligible: 1, completed: 1, pending: 0, skipped: 0, failed: 0, stoppedBy: "done"});
  assert.equal(await exists("alice", expired), false);
  assert.equal(await messageCount("alice", expired), 0);
  assert.equal(await messageCount("alice", inGrace), 4);
  assert.equal(await messageCount("bob", active), 4);
  assert.equal(await allMessages(), 8);
});

test("dry run verifies and counts but writes and deletes nothing", {skip}, async () => {
  await session("alice", 2, Date.now() - 2 * day);
  await session("alice", 1, Date.now() - 3 * hour);
  await session("bob", 1);
  const pending = await session("bob", 2);
  assert.equal(await new FirestoreAssistantSessionRepository(db, async () => {
    throw new Error("interrupted");
  }).delete("bob", pending, new Date()), "pending");
  const before = await databaseState();
  const report = await run({dryRun: true, now: new Date(Date.now() + 2 * hour)});
  assert.deepEqual(report, {dryRun: true, inspected: 3, eligible: 3, completed: 0, pending: 0, skipped: 0, failed: 0, stoppedBy: "done"});
  assert.equal(await databaseState(), before);
});

test("a pending manual deletion is recovered once past the grace period", {skip}, async () => {
  const sessionId = await session("alice", 3);
  const failing = new FirestoreAssistantSessionRepository(db, async (collection) => {
    const some = await collection.limit(2).get();
    await Promise.all(some.docs.map((doc) => doc.ref.delete()));
    throw new Error("partial failure");
  });
  assert.equal(await failing.delete("alice", sessionId, new Date()), "pending");
  assert.equal(await messageCount("alice", sessionId), 4);

  assert.equal((await run()).inspected, 0, "a fresh manual deletion is inside the grace period");
  const report = await run({now: new Date(Date.now() + 2 * hour)});
  assert.equal(report.completed, 1);
  assert.equal(await exists("alice", sessionId), false);
  assert.equal(await allMessages(), 0);
});

test("a stale candidate that is active when re-read is skipped untouched", {skip}, async () => {
  const sessionId = await session("alice", 1);
  const before = await databaseState();
  assert.equal(await claimExpiredSession(db, ref("alice", sessionId), new Date(), false), "skipped");
  assert.equal(await claimExpiredSession(db, ref("alice", "missing-session"), new Date(), false), "skipped");
  assert.equal(await databaseState(), before);
});

test("an expired session cannot be renewed while cleanup runs; active chats keep working", {skip}, async () => {
  const expired = await session("alice", 2, Date.now() - 2 * hour);
  const active = await session("bob", 1);
  const [cleanup, lateCommit, activeCommit] = await Promise.allSettled([
    run(),
    repository.commit("alice", expired, commitValue(2)),
    repository.commit("bob", active, commitValue(1)),
  ]);
  assert.equal(cleanup.status, "fulfilled");
  assert.ok(lateCommit.status === "rejected" && lateCommit.reason instanceof AssistantSessionNotFoundError);
  assert.equal(activeCommit.status, "fulfilled");
  assert.equal(await exists("alice", expired), false);
  assert.equal(await messageCount("bob", active), 4);
  assert.equal(await allMessages(), 4, "no orphan messages");
});

test("simultaneous manual deletion and cleanup leave no orphans", {skip}, async () => {
  for (let round = 0; round < 5; round++) {
    const sessionId = await session("alice", 2, Date.now() - 2 * hour);
    const [manual, scheduled] = await Promise.allSettled([repository.delete("alice", sessionId, new Date()), run()]);
    assert.equal(scheduled.status, "fulfilled");
    assert.ok(manual.status === "fulfilled" && ["complete", "not_found"].includes(manual.value), JSON.stringify(manual));
    assert.equal(await exists("alice", sessionId), false);
    assert.equal(await allMessages(), 0, "no orphan messages");
  }
});

test("a partly failed cleanup keeps the claimed parent, requeues it and a later run completes", {skip}, async () => {
  const sessionId = await session("alice", 3, Date.now() - 2 * day);
  const report = await run({deleteCollection: async (collection) => {
    const some = await collection.limit(3).get();
    await Promise.all(some.docs.map((doc) => doc.ref.delete()));
    throw new Error("partial failure");
  }});
  assert.deepEqual([report.eligible, report.pending, report.completed], [1, 1, 0]);
  const parent = await ref("alice", sessionId).get();
  assert.ok(parent.get("deletedAt") instanceof Timestamp, "claimed and closed");
  assert.ok(parent.get("cleanupClaimedAt") instanceof Timestamp);
  assert.ok((parent.get("expiresAt") as Timestamp).toMillis() > Date.now() - ASSISTANT_CLEANUP_GRACE_MS - 60_000, "moved to the back of the queue");
  assert.equal(await messageCount("alice", sessionId), 3, "remaining messages stay reachable under the parent");
  await assert.rejects(repository.commit("alice", sessionId, commitValue(3)), AssistantSessionNotFoundError);

  // Still eligible on the next run, just behind older candidates.
  assert.equal((await run({now: new Date(Date.now() + 2 * hour)})).completed, 1);
  assert.equal(await exists("alice", sessionId), false);
  assert.equal(await allMessages(), 0);
});

test("an interrupted claim (marked, nothing deleted) is finished by the next run", {skip}, async () => {
  const sessionId = await session("alice", 2, Date.now() - 2 * day);
  assert.equal(await claimExpiredSession(db, ref("alice", sessionId), new Date(), false), "claimed");
  assert.equal(await messageCount("alice", sessionId), 4);
  assert.equal((await run({now: new Date(Date.now() + 2 * hour)})).completed, 1);
  assert.equal(await allMessages(), 0);
});

test("repeated runs are idempotent", {skip}, async () => {
  await session("alice", 2, Date.now() - 2 * day);
  await session("bob", 1);
  assert.equal((await run()).completed, 1);
  const before = await databaseState();
  assert.deepEqual(await run(), {dryRun: false, inspected: 0, eligible: 0, completed: 0, pending: 0, skipped: 0, failed: 0, stoppedBy: "done"});
  assert.equal(await databaseState(), before);
});

test("batch and session limits bound a run; the rest is processed next time", {skip}, async () => {
  for (let i = 0; i < 7; i++) await session(`user-${i}`, 1, Date.now() - (10 - i) * day);
  const first = await run({batchSize: 3, maxSessions: 5});
  assert.deepEqual([first.inspected, first.completed, first.stoppedBy], [5, 5, "session_limit"]);
  const second = await run({batchSize: 3, maxSessions: 5});
  assert.deepEqual([second.inspected, second.completed, second.stoppedBy], [2, 2, "done"]);
  assert.equal(await allMessages(), 0);
});

test("the time budget stops a run cleanly; the rest is processed next time", {skip}, async () => {
  for (let i = 0; i < 4; i++) await session(`user-${i}`, 1, Date.now() - (10 - i) * day);
  let ticks = 0;
  const first = await run({timeBudgetMs: 2, clock: () => ticks++});
  assert.deepEqual([first.inspected, first.completed, first.stoppedBy], [1, 1, "time_budget"]);
  assert.equal((await run()).completed, 3);
});

test("a repeatedly failing session does not block other expired sessions", {skip}, async () => {
  const stuck = await session("alice", 1, Date.now() - 10 * day);
  const next = await session("bob", 1, Date.now() - 5 * day);
  const failStuck = async (collection: FirebaseFirestore.CollectionReference) => {
    if (collection.parent?.id === stuck) throw new Error("always fails");
    await db.recursiveDelete(collection);
  };
  // One session per run: the failing one is tried first, then requeued behind the other.
  const later = new Date(Date.now() + 2 * hour);
  assert.equal((await run({maxSessions: 1, deleteCollection: failStuck})).pending, 1);
  assert.equal((await run({maxSessions: 1, deleteCollection: failStuck, now: later})).completed, 1);
  assert.equal(await exists("bob", next), false);
  assert.equal(await exists("alice", stuck), true);
});

test("documents outside users/{uid}/assistantSessions are never touched", {skip}, async () => {
  const stray = db.collection("elsewhere").doc("x").collection("assistantSessions").doc("y");
  await stray.set({expiresAt: Timestamp.fromMillis(Date.now() - 2 * day)});
  await stray.collection("assistantMessages").doc("m").set({text: "keep"});
  const report = await run();
  assert.deepEqual([report.inspected, report.skipped, report.completed], [1, 1, 0]);
  assert.equal((await stray.get()).exists, true);
  assert.equal((await stray.collection("assistantMessages").doc("m").get()).exists, true);
});

test("Assistant cleanup and closed-group cleanup do not touch each other's data", {skip}, async () => {
  const oldClosed = db.collection("groups").doc("old-closed");
  await oldClosed.set({status: "closed", closedAt: Timestamp.fromMillis(Date.now() - 10 * day)});
  await oldClosed.collection("members").doc("m").set({ready: true});
  const open = db.collection("groups").doc("open-group");
  await open.set({status: "open", expiresAt: Timestamp.fromMillis(Date.now() - 10 * day)});
  const expired = await session("alice", 1, Date.now() - 2 * day);
  const active = await session("alice", 1);

  await cleanupClosedGroups(db);
  assert.equal((await oldClosed.get()).exists, false);
  assert.equal(await messageCount("alice", expired), 2, "group cleanup leaves Assistant sessions alone");
  assert.equal(await exists("alice", expired), true);

  await run();
  assert.equal((await open.get()).exists, true, "Assistant cleanup leaves groups alone");
  assert.equal(await exists("alice", expired), false);
  assert.equal(await messageCount("alice", active), 2);
});

test("an active chat keeps messages older than 30 days", {skip}, async () => {
  const sessionId = await session("alice", 3);
  const old = Date.now() - 45 * day;
  for (const doc of (await ref("alice", sessionId).collection("assistantMessages").get()).docs) {
    await doc.ref.update({createdAt: Timestamp.fromMillis(old), expiresAt: Timestamp.fromMillis(old + 30 * day)});
  }
  const report = await run({now: new Date(Date.now() + 2 * hour)});
  assert.equal(report.inspected, 0);
  assert.equal(await messageCount("alice", sessionId), 6);
});

/** Every stored message belongs to an existing session (no orphans). */
async function assertNoOrphans(): Promise<void> {
  for (const message of (await db.collectionGroup("assistantMessages").get()).docs) {
    const parent = message.ref.parent.parent;
    assert.ok(parent && (await parent.get()).exists, "orphan message found");
  }
}

test("overlapping cleanup executions on the same sessions are safe and consistent", {skip}, async () => {
  for (let round = 0; round < 4; round++) {
    await db.recursiveDelete(db.collection("users"));
    const expired = [await session("alice", 2, Date.now() - 2 * day), await session("bob", 3, Date.now() - 3 * hour)];
    const active = await session("carol", 2);
    const inGrace = await session("dave", 1, Date.now() - 10 * 60_000);
    const [first, second] = await Promise.allSettled([run({batchSize: 1}), run({batchSize: 1})]);
    assert.ok(first.status === "fulfilled" && second.status === "fulfilled", "no unexpected errors");
    for (const report of [first.value, second.value]) {
      assert.deepEqual([report.failed, report.pending, report.stoppedBy], [0, 0, "done"]);
      assert.equal(report.eligible, report.completed);
    }
    assert.ok(first.value.completed + second.value.completed >= 2, "every expired session was completed by at least one run");
    assert.equal(await exists("alice", expired[0]), false);
    assert.equal(await exists("bob", expired[1]), false);
    assert.equal(await messageCount("carol", active), 4, "active session untouched");
    assert.equal(await messageCount("dave", inGrace), 2, "session within grace untouched");
    await assertNoOrphans();
    assert.equal(await allMessages(), 6);
  }
});

test("a second execution can claim and purge a session mid-purge by the first", {skip}, async () => {
  const sessionId = await session("alice", 3, Date.now() - 2 * day);
  let nested: Awaited<ReturnType<typeof run>> | undefined;
  const first = await run({deleteCollection: async (collection) => {
    // A later execution overlaps while the first is deleting children.
    nested = await run({now: new Date(Date.now() + 2 * hour)});
    await db.recursiveDelete(collection);
  }});
  assert.deepEqual([nested?.eligible, nested?.completed, nested?.failed], [1, 1, 0]);
  assert.deepEqual([first.eligible, first.completed, first.failed, first.pending], [1, 1, 0, 0], "the purge is idempotent");
  assert.equal(await exists("alice", sessionId), false);
  await assertNoOrphans();
  assert.equal(await allMessages(), 0);
});

test("repeated claims keep the original deletion marker", {skip}, async () => {
  const sessionId = await session("alice", 1, Date.now() - 2 * day);
  assert.equal(await claimExpiredSession(db, ref("alice", sessionId), new Date(), false), "claimed");
  const marker = (await ref("alice", sessionId).get()).get("deletedAt") as Timestamp;
  assert.equal(await claimExpiredSession(db, ref("alice", sessionId), new Date(Date.now() + 2 * hour), false), "claimed");
  assert.ok(((await ref("alice", sessionId).get()).get("deletedAt") as Timestamp).isEqual(marker));
  assert.equal(await messageCount("alice", sessionId), 2, "claiming alone deletes nothing");
});

test("overlapping executions with failed child deletions leave a recoverable parent (deterministic)", {skip}, async () => {
  const deleteSome = async (collection: FirebaseFirestore.CollectionReference, count: number) => {
    const some = await collection.limit(count).get();
    await Promise.all(some.docs.map((doc) => doc.ref.delete()));
  };
  const sessionId = await session("alice", 3, Date.now() - 2 * day);
  const active = await session("bob", 1);
  const later = new Date(Date.now() + 2 * hour);
  const failures: string[] = [];
  let second: Awaited<ReturnType<typeof run>> | undefined;

  // The second execution starts inside the first one's purge, so the overlap
  // and both injected failures are guaranteed to happen, in this order.
  const first = await run({deleteCollection: async (collection) => {
    await deleteSome(collection, 2);
    failures.push("first");
    second = await run({now: later, deleteCollection: async (inner) => {
      await deleteSome(inner, 2);
      failures.push("second");
      throw new Error("second partial failure");
    }});
    throw new Error("first partial failure");
  }});

  assert.deepEqual(failures, ["first", "second"], "both injected failures ran");
  assert.deepEqual([first.eligible, first.pending, first.completed, first.failed], [1, 1, 0, 0]);
  assert.deepEqual([second?.eligible, second?.pending, second?.completed, second?.failed], [1, 1, 0, 0]);

  // Incomplete deletion: the parent is kept, marked, closed and still holds the rest.
  const parent = await ref("alice", sessionId).get();
  assert.equal(parent.exists, true);
  assert.ok(parent.get("deletedAt") instanceof Timestamp);
  assert.equal(await messageCount("alice", sessionId), 2);
  await assert.rejects(repository.commit("alice", sessionId, commitValue(3)), AssistantSessionNotFoundError);
  await assertNoOrphans();

  // A later healthy destructive run (past the second claim's requeue) finishes it.
  const recovery = await run({now: new Date(later.getTime() + 2 * hour)});
  assert.deepEqual([recovery.completed, recovery.pending, recovery.failed], [1, 0, 0]);
  assert.equal(await exists("alice", sessionId), false);
  assert.equal(await messageCount("bob", active), 2, "active session untouched");
  await assertNoOrphans();
  assert.equal(await allMessages(), 2);
});

test("a failing execution overlapped by a successful one ends consistent (deterministic)", {skip}, async () => {
  const sessionId = await session("alice", 2, Date.now() - 2 * day);
  let failed = false;
  let second: Awaited<ReturnType<typeof run>> | undefined;
  const first = await run({deleteCollection: async () => {
    // The overlapping execution purges the session completely first.
    second = await run({now: new Date(Date.now() + 2 * hour)});
    failed = true;
    throw new Error("first execution fails after the overlap");
  }});
  assert.equal(failed, true, "the injected failure ran");
  assert.deepEqual([second?.completed, second?.failed], [1, 0]);
  // The failing execution reports its own purge as unfinished; nothing is left behind.
  assert.deepEqual([first.pending, first.completed, first.failed], [1, 0, 0]);
  assert.equal(await exists("alice", sessionId), false);
  await assertNoOrphans();
  assert.equal(await allMessages(), 0);
  assert.equal((await run({now: new Date(Date.now() + 4 * hour)})).inspected, 0, "nothing left to recover");
});
