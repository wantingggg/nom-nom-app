/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {randomUUID} from "node:crypto";
import {after, before, test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantOrchestratorDependencies,
  AssistantPagedMessage,
  AssistantRequestValidationError,
  AssistantSessionNotFoundError,
  AssistantSessionRecord,
  AssistantTurnResponse,
  FirestoreAssistantSessionRepository,
  MockAssistantInterpretationTransport,
  orchestrateAssistantTurn,
} from "../src/assistant/index.js";
import {RecommendationReference} from "../src/assistant/recommendation-reference.js";
import {PlacesTransport} from "../src/recommendation/index.js";
import {earlierAnswerText} from "../src/assistant/orchestrator.js";

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const owner = `message-page-test-${process.pid}`;
const intruder = `message-page-intruder-${process.pid}`;
// Relative to the real clock: commits are checked against server time.
const base = Math.floor(Date.now() / 1000) * 1000 - 10 * 86_400_000;
const now = new Date(base + 86_400_000);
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

function dependencies(detailCalls: string[] = []): AssistantOrchestratorDependencies {
  const unusedPlaces = {
    searchNearby: async () => {
      throw new Error("Places search is not used by history paging.");
    },
    searchText: async () => {
      throw new Error("Places search is not used by history paging.");
    },
  } as unknown as PlacesTransport;
  return {
    transport: new MockAssistantInterpretationTransport([]),
    sessions: repository,
    recommendation: {loadProfile: async () => ({exists: true, data: {}}), placesTransport: unusedPlaces},
    history: {
      details: async (id: string) => {
        detailCalls.push(id);
        return {id, name: `Current ${id}`, types: ["japanese_restaurant"], rating: 4.5};
      },
      registry: {loadByPlaceIds: async () => new Map<string, unknown>()},
    },
    now: () => now,
  };
}

type Page = Extract<AssistantTurnResponse, {status: "message_page"}>;
async function page(sessionId: string, beforeTurn?: number, deps = dependencies(), userId = owner): Promise<Page> {
  const response = await orchestrateAssistantTurn(userId, {action: "load_messages_page", sessionId, ...(beforeTurn === undefined ? {} : {beforeTurn})}, deps);
  assert.equal(response.status, "message_page");
  return response as Page;
}

function reference(): RecommendationReference {
  return {kind: "recommendation_reference", version: 1, generationId: randomUUID(), messageId: randomUUID(), mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: []};
}

interface Script {
  kind?: "recommendation" | "explanation";
  reference?: RecommendationReference | null;
  placeId?: string;
}

/** Appends one turn through the production commit path. */
async function turn(sessionId: string, script: Script = {}): Promise<AssistantSessionRecord> {
  const current = await repository.load(owner, sessionId);
  if (!current) throw new Error("Session missing in test setup.");
  const next = current.revision + 1;
  const keep = script.reference === undefined ? current.lastRecommendation : script.reference;
  const explanation = script.kind === "explanation" && keep && "generationId" in keep;
  return repository.commit(owner, sessionId, {
    expectedRevision: current.revision,
    state: current.state,
    lastRecommendation: keep,
    userMessage: explanation ? "Tell me more about the first restaurant." : `user ${next}`,
    assistantMessage: "More information was requested.",
    responseKind: script.kind ?? "clarification",
    ...(explanation ? {followupReference: {placeId: script.placeId ?? "place-one", generationId: keep.generationId, recommendationMessageId: keep.messageId}} : {}),
    now: new Date(base + next * 1000),
  });
}

async function session(turns: Array<Script | undefined> | number): Promise<string> {
  const created = await repository.create(owner, new Date(base));
  const scripts = typeof turns === "number" ? Array.from({length: turns}, () => undefined) : turns;
  for (const script of scripts) await turn(created.sessionId, script);
  return created.sessionId;
}

async function legacySession(pairs: number): Promise<string> {
  const created = await repository.create(owner, new Date(base));
  const messages = db.collection("users").doc(owner).collection("assistantSessions").doc(created.sessionId).collection("assistantMessages");
  for (let start = 1; start <= pairs; start += 200) {
    const batch = db.batch();
    for (let i = start; i <= Math.min(pairs, start + 199); i++) {
      const createdAt = Timestamp.fromMillis(base + i * 1000);
      batch.create(messages.doc(`a-legacy-${i}`), {role: "assistant", text: "More information was requested.", responseKind: "clarification", order: 1, createdAt});
      batch.create(messages.doc(`z-legacy-${i}`), {role: "user", text: `user ${i}`, order: 0, createdAt});
    }
    await batch.commit();
  }
  await db.collection("users").doc(owner).collection("assistantSessions").doc(created.sessionId).update({revision: pairs});
  return created.sessionId;
}

async function allPages(sessionId: string, deps = dependencies()): Promise<{pages: Page[]; messages: AssistantPagedMessage[]}> {
  const pages = [await page(sessionId, undefined, deps)];
  for (let cursor = pages[0].olderCursor; cursor !== null; cursor = pages[pages.length - 1].olderCursor) {
    pages.push(await page(sessionId, cursor, deps));
    assert.ok(pages.length < 50, "pagination did not terminate");
  }
  return {pages, messages: [...pages].reverse().flatMap((p) => p.messages)};
}

function assertContiguous(messages: AssistantPagedMessage[], turns: number): void {
  assert.deepEqual(messages.map((m) => [m.turn, m.turnPart]), Array.from({length: turns}, (_, i) => [[i + 1, 0], [i + 1, 1]]).flat());
  const prompts = messages.filter((m) => m.turnPart === 0 && !m.text.startsWith("Tell me more"));
  assert.ok(prompts.every((m) => m.text === `user ${m.turn}`), "each turn number carries its own stored user message");
  assert.equal(new Set(messages.map((m) => m.messageId)).size, turns * 2);
  assert.ok(messages.every((m) => m.role === (m.turnPart === 0 ? "user" : "assistant")));
}

test("callable: a 120-message conversation pages newest-first with explanations restored across pages", {skip}, async () => {
  const scripts: Script[] = Array.from({length: 60}, () => ({}));
  const first = reference();
  const second = reference();
  scripts[2] = {kind: "recommendation", reference: first}; // turn 3
  scripts[14] = {kind: "explanation", placeId: "place-two"}; // turn 15, explains turn 3 on an older page
  scripts[20] = {kind: "recommendation", reference: second}; // turn 21
  scripts[55] = {kind: "explanation"}; // turn 56, explains turn 21
  scripts[56] = {kind: "explanation"}; // turn 57, same place again
  const sessionId = await session(scripts);
  const detailCalls: string[] = [];
  const deps = dependencies(detailCalls);

  const newest = await page(sessionId, undefined, deps);
  assert.deepEqual([newest.messages[0].turn, newest.messages[newest.messages.length - 1].turn], [51, 60]);
  assert.equal(newest.olderCursor, 51);
  assert.equal(newest.historyIncomplete, undefined);
  assert.equal(newest.session.revision, 60);
  // A reference-format recommendation has no stored card: same meaning as session_loaded.
  assert.equal(newest.lastRecommendation, null);
  assert.equal(newest.recommendationRefreshRequired, true);
  const restored = newest.messages.filter((m) => m.explanation);
  assert.deepEqual(restored.map((m) => [m.turn, m.explanation?.placeId]), [[56, "place-one"], [57, "place-one"]]);
  assert.deepEqual(detailCalls, ["place-one"], "repeated places in one page are fetched once");
  assert.ok(newest.messages.every((m) => !m.currentRecommendation), "the current recommendation is on an older page");

  const {pages, messages} = await allPages(sessionId, deps);
  assert.deepEqual(pages.map((p) => p.messages.length), [20, 20, 20, 20, 20, 20]);
  assert.deepEqual(pages.map((p) => p.olderCursor), [51, 41, 31, 21, 11, null]);
  assert.ok(pages.slice(1).every((p) => !("lastRecommendation" in p) && !("recommendationRefreshRequired" in p)));
  assertContiguous(messages, 60);
  assert.ok(messages.every((m) => m.orderSource === "sequenced"));

  const flagged = messages.filter((m) => m.currentRecommendation);
  assert.deepEqual(flagged.map((m) => [m.turn, m.messageId]), [[21, second.messageId]]);
  const older = messages.find((m) => m.messageId === first.messageId);
  assert.ok(older && older.turn === 3 && !older.currentRecommendation, "an older recommendation is never flagged as current");
  const fromOlderGeneration = messages.find((m) => m.turn === 15 && m.turnPart === 1);
  assert.equal(fromOlderGeneration?.explanation?.placeId, "place-two");

  // Unpaged clients still receive the original resume_chat response.
  const resumed = await orchestrateAssistantTurn(owner, {action: "resume_chat", sessionId}, deps);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status !== "session_loaded") return;
  assert.equal(resumed.messages.length, 100);
  assert.deepEqual(resumed.messages.slice(0, 3).map((m) => m.text), ["user 1", "More information was requested.", "user 2"]);
  assert.deepEqual(Object.keys(resumed.messages[0]).sort(), ["createdAt", "responseKind", "role", "text"]);
  assert.equal(resumed.lastRecommendation, null);
  assert.equal(resumed.recommendationRefreshRequired, true);
});

test("callable: turns committed while older pages are requested cause no gaps or duplicates", {skip}, async () => {
  const sessionId = await session(15);
  const newest = await page(sessionId);
  assert.equal(newest.olderCursor, 6);
  const [older] = await Promise.all([page(sessionId, 6), turn(sessionId).then(() => turn(sessionId)).then(() => turn(sessionId))]);
  assert.deepEqual(older.messages.map((m) => m.turn).filter((_, i) => i % 2 === 0), [1, 2, 3, 4, 5]);
  assert.equal(older.olderCursor, null);
  const refreshed = await page(sessionId);
  assert.equal(refreshed.session.revision, 18);
  assert.deepEqual([refreshed.messages[0].turn, refreshed.olderCursor], [9, 9]);
  // An old cursor stays valid after new turns, because committed turns never change.
  const again = await page(sessionId, 6);
  assert.deepEqual(again.messages.map((m) => m.messageId), older.messages.map((m) => m.messageId));
  const union = [...older.messages, ...newest.messages, ...refreshed.messages.filter((m) => m.turn > 15)];
  assertContiguous(union, 18);
});

test("callable: legacy-only and mixed-format conversations", {skip}, async () => {
  const legacyOnly = await legacySession(3);
  const only = await page(legacyOnly);
  assert.equal(only.olderCursor, null);
  assert.equal(only.historyIncomplete, undefined);
  const reply = "More information was requested.";
  assert.deepEqual(only.messages.map((m) => [m.turn, m.turnPart, m.orderSource, m.text]), [
    [1, 0, "legacy_timestamp", "user 1"], [1, 1, "legacy_timestamp", reply],
    [2, 0, "legacy_timestamp", "user 2"], [2, 1, "legacy_timestamp", reply],
    [3, 0, "legacy_timestamp", "user 3"], [3, 1, "legacy_timestamp", reply],
  ]);
  assert.deepEqual(only.messages.filter((m) => m.turnPart === 1).map((m) => m.messageId), ["a-legacy-1", "a-legacy-2", "a-legacy-3"]);

  const mixed = await legacySession(2);
  for (let i = 0; i < 12; i++) await turn(mixed);
  const {pages, messages} = await allPages(mixed);
  assert.deepEqual(pages.map((p) => [p.messages.length, p.olderCursor]), [[20, 5], [4, 3], [4, null]]);
  assertContiguous(messages, 14);
  assert.deepEqual([...new Set(messages.map((m) => `${m.turn <= 2}:${m.orderSource}`))], ["true:legacy_timestamp", "false:sequenced"]);
  await assert.rejects(page(mixed, 2), AssistantRequestValidationError, "a cursor inside the legacy segment is rejected");

  const oversized = await legacySession(51);
  const limited = await page(oversized);
  assert.deepEqual([limited.messages, limited.olderCursor, limited.historyIncomplete], [[], null, "legacy_limit_exceeded"]);
});

test("callable: incomplete history is explicit and never leaves a gap", {skip}, async () => {
  const sessionId = await session(12);
  const messages = db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId).collection("assistantMessages");
  const victim = await messages.where("turnRevision", "==", 8).where("turnPart", "==", 0).get();
  await victim.docs[0].ref.delete();
  const newest = await page(sessionId);
  assert.deepEqual(newest.messages.map((m) => m.turn).filter((_, i) => i % 2 === 0), [9, 10, 11, 12]);
  assert.deepEqual([newest.olderCursor, newest.historyIncomplete], [null, "invalid_records"]);

  const badBoundary = await session(3);
  await db.collection("users").doc(owner).collection("assistantSessions").doc(badBoundary).update({messageSequenceStartRevision: 99});
  const unreadable = await page(badBoundary);
  assert.deepEqual([unreadable.messages, unreadable.olderCursor, unreadable.historyIncomplete], [[], null, "invalid_records"]);
});

test("callable: explanations restore only from the exact earlier message in the same conversation", {skip}, async () => {
  const ref = reference();
  const scripts: Script[] = [{kind: "recommendation", reference: ref}, ...Array.from({length: 11}, () => ({})), {kind: "explanation"}];
  const sessionId = await session(scripts);
  const messages = db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId).collection("assistantMessages");
  const explanationDoc = (await messages.where("turnRevision", "==", 13).where("turnPart", "==", 1).get()).docs[0];

  const detailCalls: string[] = [];
  const restored = await page(sessionId, undefined, dependencies(detailCalls));
  assert.equal(restored.messages.find((m) => m.turn === 13 && m.turnPart === 1)?.explanation?.placeId, "place-one");

  // The referenced id exists in another conversation of the same user, and in another account: neither is used.
  const otherSession = await session([{kind: "recommendation", reference: reference()}]);
  const foreign = (await db.collection("users").doc(owner).collection("assistantSessions").doc(otherSession).collection("assistantMessages").where("turnPart", "==", 1).get()).docs[0];
  await db.collection("users").doc(intruder).collection("assistantSessions").doc(sessionId).collection("assistantMessages").doc(foreign.id).set(foreign.data());
  await explanationDoc.ref.update({"followupReference.recommendationMessageId": foreign.id});
  await db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId).update({lastRecommendation: null});
  const isolated = await page(sessionId, undefined, dependencies(detailCalls));
  const unavailable = isolated.messages.find((m) => m.turn === 13 && m.turnPart === 1);
  assert.equal(unavailable?.text, earlierAnswerText.restaurant);
  assert.equal(unavailable?.explanation, undefined);

  // A referenced message whose generation no longer matches is reported as unavailable, not fabricated.
  await explanationDoc.ref.update({"followupReference.recommendationMessageId": ref.messageId});
  await messages.doc(ref.messageId).update({recommendationGenerationId: "other-generation"});
  const mismatched = await page(sessionId, undefined, dependencies(detailCalls));
  assert.equal(mismatched.messages.find((m) => m.turn === 13 && m.turnPart === 1)?.text, earlierAnswerText.restaurant);
  assert.deepEqual(detailCalls, ["place-one"], "no provider lookups for unverifiable explanations");
});

test("callable: the current recommendation flag requires the exact message and generation", {skip}, async () => {
  const ref = reference();
  const sessionId = await session([{kind: "recommendation", reference: ref}, {}]);
  assert.deepEqual((await page(sessionId)).messages.filter((m) => m.currentRecommendation).map((m) => m.messageId), [ref.messageId]);
  const messages = db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId).collection("assistantMessages");
  await messages.doc(ref.messageId).update({recommendationGenerationId: "stale-generation"});
  assert.deepEqual((await page(sessionId)).messages.filter((m) => m.currentRecommendation), []);
});

test("callable: invalid cursors, expired, deleted and foreign conversations are rejected", {skip}, async () => {
  const sessionId = await session(4);
  await assert.rejects(page(sessionId, 6), AssistantRequestValidationError);
  await assert.rejects(orchestrateAssistantTurn(owner, {action: "load_messages_page", sessionId, beforeTurn: 0}, dependencies()), AssistantRequestValidationError);
  assert.deepEqual((await page(sessionId, 5)).messages.length, 8);

  await assert.rejects(page(sessionId, undefined, dependencies(), intruder), AssistantSessionNotFoundError);
  await assert.rejects(page(randomUUID()), AssistantSessionNotFoundError);

  await db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId).update({expiresAt: Timestamp.fromMillis(now.getTime() - 1)});
  await assert.rejects(page(sessionId), AssistantSessionNotFoundError);
  await assert.rejects(page(sessionId, 3), AssistantSessionNotFoundError);

  const deleted = await session(2);
  await orchestrateAssistantTurn(owner, {action: "delete_session", sessionId: deleted}, dependencies());
  await assert.rejects(page(deleted), AssistantSessionNotFoundError);

  const empty = await repository.create(owner, now);
  const nothing = await page(empty.sessionId);
  assert.deepEqual([nothing.messages, nothing.olderCursor, nothing.historyIncomplete], [[], null, undefined]);
});
