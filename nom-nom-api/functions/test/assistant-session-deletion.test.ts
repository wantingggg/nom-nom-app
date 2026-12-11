/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantSessionNotFoundError,
  FirestoreAssistantSessionRepository,
  isSessionAvailable,
} from "../src/assistant/session-repository.js";

const now = new Date("2026-11-20T00:00:00Z");

test("a session is available only before expiry and without a deletion marker", () => {
  const expiresAt = new Date(now.getTime() + 1);
  assert.equal(isSessionAvailable({expiresAt}, now), true);
  assert.equal(isSessionAvailable({expiresAt: now}, now), false);
  assert.equal(isSessionAvailable({expiresAt, deletedAt: now}, now), false);
});

/** A one-document transaction fake whose reads report [serverTime]. */
function fakeRepository(stored: Record<string, unknown>, serverTime: Date) {
  const writes: string[] = [];
  const messages = {doc: (id?: string) => ({id: id ?? `generated-${writes.length}`})};
  const session = {collection: () => messages};
  const firestore = {
    collection: () => ({doc: () => ({collection: () => ({doc: () => session})})}),
    runTransaction: async (run: (transaction: unknown) => Promise<unknown>) => run({
      get: async () => ({exists: true, data: () => stored, readTime: Timestamp.fromDate(serverTime)}),
      update: () => writes.push("update"),
      create: () => writes.push("create"),
    }),
  } as unknown as Firestore;
  return {repository: new FirestoreAssistantSessionRepository(firestore), writes};
}

const commit = (requestTime: Date) => ({expectedRevision: 0, state: {schemaVersion: 1 as const, revision: 0, soft: {}, hard: {}, ahpPriorities: []},
  lastRecommendation: null, userMessage: "hello", assistantMessage: "ready", responseKind: "clarification", now: requestTime});

const session = (extra: Record<string, unknown>) => ({revision: 0, state: {}, lastRecommendation: null,
  createdAt: now, updatedAt: now, ...extra});

test("commit succeeds when the server reads it immediately before expiry", async () => {
  const expiresAt = new Date(now.getTime() + 1_000);
  const {repository, writes} = fakeRepository(session({expiresAt}), new Date(expiresAt.getTime() - 1));
  const committed = await repository.commit("user", "session", commit(now));
  assert.equal(committed.revision, 1);
  assert.deepEqual(writes, ["update", "create", "create"]);
});

test("commit is rejected when the session expired during the request", async () => {
  // The request started before expiry; the transaction runs after it.
  const expiresAt = new Date(now.getTime() + 1_000);
  const {repository, writes} = fakeRepository(session({expiresAt}), new Date(expiresAt.getTime() + 1));
  await assert.rejects(repository.commit("user", "session", commit(now)), AssistantSessionNotFoundError);
  assert.deepEqual(writes, []);
});

test("commit is rejected for a session marked for deletion, even a malformed marker", async () => {
  const expiresAt = new Date(now.getTime() + 86_400_000);
  for (const deletedAt of [Timestamp.fromDate(now), "malformed"]) {
    const {repository, writes} = fakeRepository(session({expiresAt, deletedAt}), now);
    await assert.rejects(repository.commit("user", "session", commit(now)), AssistantSessionNotFoundError);
    assert.deepEqual(writes, []);
  }
});

test("rename is rejected for a session marked for deletion", async () => {
  const expiresAt = new Date(now.getTime() + 86_400_000);
  const {repository, writes} = fakeRepository(session({expiresAt, deletedAt: Timestamp.fromDate(now)}), now);
  await assert.rejects(repository.rename("user", "session", "Title", now), AssistantSessionNotFoundError);
  assert.deepEqual(writes, []);
});
