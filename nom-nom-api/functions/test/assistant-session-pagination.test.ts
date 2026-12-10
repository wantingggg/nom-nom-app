/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {decodeSessionCursor, FirestoreAssistantSessionRepository, InvalidSessionCursorError} from "../src/assistant/session-repository.js";

const now = new Date("2026-12-10T00:00:00Z");
const uid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
function row(n: number, expired = false) {
  return {id: uid(n), data: () => ({revision: 0, state: {}, createdAt: Timestamp.fromMillis(1000), updatedAt: Timestamp.fromMillis(1000), expiresAt: Timestamp.fromMillis(now.getTime() + (expired ? -1 : 1000))})};
}
function fakeDb(users: Record<string, ReturnType<typeof row>[]>) {
  const scope: string[] = [];
  const firestore = {collection: () => ({doc: (user: string) => ({collection: () => {
    scope.push(user);
    let after: string | undefined;
    const query = {
      orderBy: () => query,
      limit: () => query,
      startAfter: (_time: Timestamp, id: string) => {
        after = id; return query;
      },
      get: async () => {
        const all = [...(users[user] ?? [])].sort((a, b) => b.id.localeCompare(a.id));
        const docs = all.filter((d) => !after || d.id < after).slice(0, 40);
        return {docs, size: docs.length, empty: docs.length === 0};
      },
    };
    return query;
  }})})} as unknown as Firestore;
  return {firestore, scope};
}

test("pages stable ties, skips expired chats and stays in the requested user scope", async () => {
  const rows = Array.from({length: 47}, (_, i) => row(i + 1, i % 7 === 0));
  const {firestore, scope} = fakeDb({alice: rows, bob: [row(999)]});
  const repo = new FirestoreAssistantSessionRepository(firestore);
  const first = await repo.listPage("alice", now);
  assert.equal(first.sessions.length, 20);
  assert.ok(first.nextCursor);
  const second = await repo.listPage("alice", now, first.nextCursor!);
  assert.equal(second.nextCursor, null);
  const ids = [...first.sessions, ...second.sessions].map((s) => s.sessionId);
  assert.equal(ids.length, rows.filter((r) => r.data().expiresAt.toMillis() > now.getTime()).length);
  assert.equal(new Set(ids).size, ids.length);
  assert.deepEqual(ids, [...ids].sort().reverse());
  assert.ok(scope.every((u) => u === "alice"));
  assert.ok(!ids.includes(uid(999)));
});

test("bounded expiry scan supplies a continuation when old live chats may remain", async () => {
  const rows = [...Array.from({length: 201}, (_, i) => row(i + 2, true)), row(1)];
  const repo = new FirestoreAssistantSessionRepository(fakeDb({alice: rows}).firestore);
  const first = await repo.listPage("alice", now);
  assert.equal(first.sessions.length, 0);
  assert.ok(first.nextCursor);
  const second = await repo.listPage("alice", now, first.nextCursor!);
  assert.deepEqual(second.sessions.map((s) => s.sessionId), [uid(1)]);
  assert.equal(second.nextCursor, null);
});

test("malformed pagination cursors are rejected", () => {
  for (const value of ["", "???", Buffer.from(JSON.stringify([1, 0, 0, "bad/id"])).toString("base64url"), Buffer.from(JSON.stringify([1, 0, -1, uid(1)])).toString("base64url")]) {
    assert.throws(() => decodeSessionCursor(value), InvalidSessionCursorError);
  }
});

test("page request validation rejects unsupported and malformed cursors", async () => {
  const {validateAssistantTurnRequest} = await import("../src/assistant/orchestrator.js");
  assert.deepEqual(validateAssistantTurnRequest({action: "list_chats_page"}), {action: "list_chats_page"});
  assert.throws(() => validateAssistantTurnRequest({action: "list_chats_page", cursor: "???"}));
  assert.throws(() => validateAssistantTurnRequest({action: "list_chats_page", cursor: 42}));
  assert.throws(() => validateAssistantTurnRequest({action: "list_chats_page", uid: "other"}));
});

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
test("Firestore emulator pages ties and filters expired conversations", {skip: !emulator}, async () => {
  if (emulator !== "127.0.0.1:18285" || process.env.GCLOUD_PROJECT !== "demo-nomnom-group-phase1") {
    throw new Error("This test only runs against the isolated demo emulator.");
  }
  const db = new Firestore({projectId: "demo-nomnom-group-phase1"});
  const owner = db.collection("users").doc("session-page-test-owner");
  const collection = owner.collection("assistantSessions");
  try {
    const batch = db.batch();
    for (let n = 1; n <= 26; n++) batch.set(collection.doc(uid(n)), row(n, n % 6 === 0).data());
    await batch.commit();
    const repository = new FirestoreAssistantSessionRepository(db);
    const first = await repository.listPage(owner.id, now);
    assert.equal(first.sessions.length, 20);
    assert.ok(first.nextCursor);
    const second = await repository.listPage(owner.id, now, first.nextCursor!);
    assert.equal(second.sessions.length, 2);
    assert.equal(second.nextCursor, null);
    assert.equal(new Set([...first.sessions, ...second.sessions].map((s) => s.sessionId)).size, 22);
  } finally {
    await db.recursiveDelete(owner);
    await db.terminate();
  }
});
