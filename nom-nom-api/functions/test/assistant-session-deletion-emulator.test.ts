/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {after, before, test} from "node:test";
import {CollectionReference, Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantOrchestratorDependencies,
  AssistantSessionNotFoundError,
  AssistantTurnResponse,
  FirestoreAssistantSessionRepository,
  MockAssistantInterpretationTransport,
  orchestrateAssistantTurn,
} from "../src/assistant/index.js";
import {DeleteCollection} from "../src/assistant/session-repository.js";
import {PlacesTransport} from "../src/recommendation/index.js";

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const owner = `deletion-test-${process.pid}`;
const intruder = `deletion-intruder-${process.pid}`;
const day = 86_400_000;
let db: Firestore;
let repository: FirestoreAssistantSessionRepository;

before(() => {
  if (skip) return;
  if (emulator !== "127.0.0.1:18285" || process.env.GCLOUD_PROJECT !== "demo-nomnom-group-phase1") {
    throw new Error("This test only runs against the isolated demo emulator.");
  }
  db = new Firestore({projectId: "demo-nomnom-group-phase1"});
  repository = new FirestoreAssistantSessionRepository(db);
});

after(async () => {
  if (skip) return;
  await db.recursiveDelete(db.collection("users").doc(owner));
  await db.recursiveDelete(db.collection("users").doc(intruder));
  await db.terminate();
});

const sessionRef = (sessionId: string, userId = owner) => db.collection("users").doc(userId).collection("assistantSessions").doc(sessionId);
const messages = (sessionId: string, userId = owner): CollectionReference => sessionRef(sessionId, userId).collection("assistantMessages");
const messageCount = async (sessionId: string, userId = owner) => (await messages(sessionId, userId).count().get()).data().count;
/** Messages stored anywhere for this test user, including under deleted parents. */
const ownedMessages = async () => (await db.collectionGroup("assistantMessages").get()).docs
  .filter((doc) => doc.ref.path.startsWith(`users/${owner}/`)).length;

function commitValue(revision: number, now = new Date()) {
  return {
    expectedRevision: revision,
    state: {schemaVersion: 1 as const, revision, soft: {}, hard: {}, ahpPriorities: []},
    lastRecommendation: null,
    userMessage: `user ${revision + 1}`,
    assistantMessage: `assistant ${revision + 1}`,
    responseKind: "clarification",
    now,
  };
}

async function sessionWithTurns(turns: number, userId = owner): Promise<string> {
  const created = await repository.create(userId, new Date());
  for (let revision = 0; revision < turns; revision++) {
    await repository.commit(userId, created.sessionId, commitValue(revision));
  }
  return created.sessionId;
}

function dependencies(sessions = repository): AssistantOrchestratorDependencies {
  const unusedPlaces = {
    searchNearby: async () => {
      throw new Error("Places search is not used by these tests.");
    },
    searchText: async () => {
      throw new Error("Places search is not used by these tests.");
    },
  } as unknown as PlacesTransport;
  return {
    transport: new MockAssistantInterpretationTransport([]),
    sessions,
    recommendation: {loadProfile: async () => ({exists: true, data: {}}), placesTransport: unusedPlaces},
    now: () => new Date(),
  };
}

const call = (request: Record<string, unknown>, userId = owner, sessions = repository): Promise<AssistantTurnResponse> =>
  orchestrateAssistantTurn(userId, request, dependencies(sessions));

/** Every Assistant entry point treats [sessionId] as gone. */
async function assertClosed(sessionId: string, revision: number): Promise<void> {
  for (const request of [
    {action: "resume_chat", sessionId},
    {action: "load_messages_page", sessionId},
    {action: "load_messages_page", sessionId, beforeTurn: Math.max(1, revision)},
    {action: "rename_chat", sessionId, title: "Renamed"},
    {action: "turn", sessionId, expectedRevision: revision, message: "Anything nearby?"},
  ]) {
    await assert.rejects(call(request), AssistantSessionNotFoundError, request.action);
  }
  await assert.rejects(repository.commit(owner, sessionId, commitValue(revision)), AssistantSessionNotFoundError);
  const listed = await call({action: "list_chats_page"});
  assert.ok(listed.status === "session_page" && !listed.sessions.some((session) => session.sessionId === sessionId));
  const legacy = await call({action: "list_chats"});
  assert.ok(legacy.status === "session_list" && !legacy.sessions.some((session) => session.sessionId === sessionId));
}

test("deletion removes every message before the parent and reports completion", {skip}, async () => {
  const sessionId = await sessionWithTurns(4);
  assert.equal(await messageCount(sessionId), 8);
  const response = await call({action: "delete_session", sessionId});
  assert.deepEqual(response, {status: "session_deleted", sessionId, physicalDeletion: "complete"});
  assert.equal((await sessionRef(sessionId).get()).exists, false);
  assert.equal(await messageCount(sessionId), 0);

  // A repeated request finds nothing and changes nothing.
  assert.equal(await repository.delete(owner, sessionId, new Date()), "not_found");
  await assert.rejects(call({action: "delete_session", sessionId}), AssistantSessionNotFoundError);
});

test("a failed child deletion keeps the marked parent, hides the chat, and a retry completes", {skip}, async () => {
  const sessionId = await sessionWithTurns(3);
  const failing = new FirestoreAssistantSessionRepository(db, async (collection) => {
    const some = await collection.limit(2).get();
    await Promise.all(some.docs.map((doc) => doc.ref.delete()));
    throw new Error("injected partial failure");
  });
  const response = await call({action: "delete_session", sessionId}, owner, failing);
  assert.deepEqual(response, {status: "session_deleted", sessionId, physicalDeletion: "pending"});

  const parent = await sessionRef(sessionId).get();
  assert.equal(parent.exists, true, "parent is preserved for recovery");
  assert.ok(parent.get("deletedAt") instanceof Timestamp);
  assert.ok((parent.get("expiresAt") as Timestamp).toMillis() <= Date.now());
  assert.equal(await messageCount(sessionId), 4, "the remaining children are still reachable through the parent");
  await assertClosed(sessionId, 3);

  // Repeating with a healthy deleter finishes the job.
  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
  assert.equal((await sessionRef(sessionId).get()).exists, false);
  assert.equal(await messageCount(sessionId), 0);
});

test("an interrupted deletion (marked, nothing deleted) is closed and recoverable", {skip}, async () => {
  const sessionId = await sessionWithTurns(2);
  const interrupted = new FirestoreAssistantSessionRepository(db, async () => {
    throw new Error("process stopped");
  });
  assert.equal(await interrupted.delete(owner, sessionId, new Date()), "pending");
  const marker = (await sessionRef(sessionId).get()).get("deletedAt") as Timestamp;
  assert.equal(await messageCount(sessionId), 4);
  await assertClosed(sessionId, 2);

  // A second interrupted attempt keeps the original marker.
  assert.equal(await interrupted.delete(owner, sessionId, new Date()), "pending");
  assert.ok(((await sessionRef(sessionId).get()).get("deletedAt") as Timestamp).isEqual(marker));

  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
  assert.equal(await messageCount(sessionId), 0);
});

test("the parent is never deleted while a message remains, even if child deletion reports success", {skip}, async () => {
  const sessionId = await sessionWithTurns(2);
  const silent: DeleteCollection = async () => undefined;
  assert.equal(await new FirestoreAssistantSessionRepository(db, silent).delete(owner, sessionId, new Date()), "pending");
  assert.equal((await sessionRef(sessionId).get()).exists, true);
  assert.equal(await messageCount(sessionId), 4);
  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
  assert.equal((await sessionRef(sessionId).get()).exists, false);
});

test("ordering: a commit that finishes before deletion is deleted with the chat", {skip}, async () => {
  const before = await ownedMessages();
  const sessionId = await sessionWithTurns(1);
  await repository.commit(owner, sessionId, commitValue(1));
  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
  assert.equal(await ownedMessages(), before);
});

test("ordering: a commit after the deletion mark is rejected and writes nothing", {skip}, async () => {
  const before = await ownedMessages();
  const sessionId = await sessionWithTurns(2);
  let attempted = false;
  // The delayed Assistant response arrives while children are being deleted.
  const racing = new FirestoreAssistantSessionRepository(db, async (collection) => {
    await assert.rejects(repository.commit(owner, sessionId, commitValue(2)), AssistantSessionNotFoundError);
    attempted = true;
    await db.recursiveDelete(collection);
  });
  assert.equal(await racing.delete(owner, sessionId, new Date()), "complete");
  assert.equal(attempted, true);
  // ...and after the parent is gone a commit cannot recreate it.
  await assert.rejects(repository.commit(owner, sessionId, commitValue(2)), AssistantSessionNotFoundError);
  assert.equal((await sessionRef(sessionId).get()).exists, false);
  assert.equal(await ownedMessages(), before, "no orphan messages");
});

test("concurrent commit and deletion never leave orphan messages", {skip}, async () => {
  const before = await ownedMessages();
  for (let round = 0; round < 6; round++) {
    const sessionId = await sessionWithTurns(1);
    const [commit, deletion] = await Promise.allSettled([
      repository.commit(owner, sessionId, commitValue(1)),
      repository.delete(owner, sessionId, new Date()),
    ]);
    assert.deepEqual(deletion, {status: "fulfilled", value: "complete"});
    if (commit.status === "rejected") {
      assert.ok(commit.reason instanceof AssistantSessionNotFoundError, String(commit.reason));
    }
    assert.equal((await sessionRef(sessionId).get()).exists, false);
  }
  assert.equal(await ownedMessages(), before, "no orphan messages");
});

test("commit expiry is checked against server time, not the request start", {skip}, async () => {
  // Expiry just ahead of the server clock: the commit succeeds and extends it.
  const active = await sessionWithTurns(0);
  await sessionRef(active).update({expiresAt: Timestamp.fromMillis(Date.now() + 5_000)});
  const committed = await repository.commit(owner, active, commitValue(0));
  assert.ok(committed.expiresAt.getTime() > Date.now() + 29 * day);

  // The request started before expiry, but the session expired before the commit.
  const expired = await sessionWithTurns(1);
  const expiry = Date.now() - 1_000;
  await sessionRef(expired).update({expiresAt: Timestamp.fromMillis(expiry)});
  await assert.rejects(repository.commit(owner, expired, commitValue(1, new Date(expiry - 30_000))), AssistantSessionNotFoundError);
  const unchanged = await sessionRef(expired).get();
  assert.equal(unchanged.get("revision"), 1);
  assert.equal((unchanged.get("expiresAt") as Timestamp).toMillis(), expiry, "an expired session is not revived");
  assert.equal(await messageCount(expired), 2);

  // Renaming does not extend expiry, and is refused once expired.
  const renamed = await sessionWithTurns(1);
  const before = (await sessionRef(renamed).get()).get("expiresAt") as Timestamp;
  await call({action: "rename_chat", sessionId: renamed, title: "Lunch plans"});
  assert.ok(((await sessionRef(renamed).get()).get("expiresAt") as Timestamp).isEqual(before));
  await assert.rejects(call({action: "rename_chat", sessionId: expired, title: "Too late"}), AssistantSessionNotFoundError);
});

test("an expired chat can still be deleted explicitly", {skip}, async () => {
  const sessionId = await sessionWithTurns(2);
  const expiresAt = Timestamp.fromMillis(Date.now() - day);
  await sessionRef(sessionId).update({expiresAt});
  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
  assert.equal(await messageCount(sessionId), 0);
});

test("a deletion marker alone closes a chat that has not expired", {skip}, async () => {
  const sessionId = await sessionWithTurns(2);
  await sessionRef(sessionId).update({deletedAt: Timestamp.now()});
  assert.ok(((await sessionRef(sessionId).get()).get("expiresAt") as Timestamp).toMillis() > Date.now() + day);
  await assertClosed(sessionId, 2);
  await sessionRef(sessionId).update({deletedAt: "malformed"});
  await assertClosed(sessionId, 2);
  assert.equal(await repository.delete(owner, sessionId, new Date()), "complete");
});

test("another user cannot delete or mark a chat", {skip}, async () => {
  const sessionId = await sessionWithTurns(1);
  assert.equal(await repository.delete(intruder, sessionId, new Date()), "not_found");
  await assert.rejects(call({action: "delete_session", sessionId}, intruder), AssistantSessionNotFoundError);
  const intact = await sessionRef(sessionId).get();
  assert.equal(intact.get("deletedAt"), undefined);
  assert.equal(await messageCount(sessionId), 2);
  assert.equal((await call({action: "load_messages_page", sessionId})).status, "message_page");
  assert.equal((await db.collection("users").doc(intruder).collection("assistantSessions").doc(sessionId).get()).exists, false);
});

test("an active chat keeps messages older than 30 days", {skip}, async () => {
  const sessionId = await sessionWithTurns(3);
  const old = Timestamp.fromMillis(Date.now() - 45 * day);
  for (const doc of (await messages(sessionId).get()).docs) {
    await doc.ref.update({createdAt: old, expiresAt: Timestamp.fromMillis(old.toMillis() + 30 * day)});
  }
  // A new turn keeps the conversation active; the old messages stay available.
  await repository.commit(owner, sessionId, commitValue(3));
  const page = await call({action: "load_messages_page", sessionId});
  assert.ok(page.status === "message_page");
  assert.deepEqual(page.messages.map((message) => [message.turn, message.turnPart]), [[1, 0], [1, 1], [2, 0], [2, 1], [3, 0], [3, 1], [4, 0], [4, 1]]);
  assert.equal(page.historyIncomplete, undefined);
});
