/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
// Phase 3F.1: per-message ID-only historical recommendation references.
// Synthetic Place IDs and the local Firestore emulator only.
import {strict as assert} from "node:assert";
import {randomUUID} from "node:crypto";
import {after, before, test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantInterpretation,
  AssistantOrchestratorDependencies,
  AssistantPagedMessage,
  AssistantSessionConflictError,
  AssistantSessionNotFoundError,
  AssistantTurnResponse,
  FirestoreAssistantSessionRepository,
  MockAssistantInterpretationTransport,
  orchestrateAssistantTurn,
} from "../src/assistant/index.js";
import {
  RecommendationReference,
  historicalPlacesFrom,
  isHistoricalRecommendationPlaces,
  isRecommendationReference,
} from "../src/assistant/recommendation-reference.js";
import {cleanupExpiredAssistantSessions} from "../src/assistant/cleanup.js";
import {readAssistantSelectionContext} from "../src/group-dining/assistant-selection-context.js";
import {resolveAssistantProvenance} from "../src/group-dining/assistant-provenance.js";
import {assistantSelectionContext} from "../src/group-dining/assistant-context.js";
import {GooglePlacesPage, PlacesTransport} from "../src/recommendation/retrieval/contracts.js";

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const projectId = "demo-nomnom-group-phase1";
const cleanupProjectId = "demo-nomnom-history-references";
const owner = `history-refs-owner-${process.pid}`;
const intruder = `history-refs-intruder-${process.pid}`;
const guest = `history-refs-guest-${process.pid}`;
const origin = {source: "gps" as const, latitude: 3, longitude: 101};
let db: Firestore;
let cleanupDb: Firestore;
let enabled: FirestoreAssistantSessionRepository;
let disabled: FirestoreAssistantSessionRepository;

before(() => {
  if (skip) return;
  if (emulator !== "127.0.0.1:18285" || process.env.GCLOUD_PROJECT !== projectId) {
    throw new Error("This test only runs against the isolated demo emulator.");
  }
  db = new Firestore({projectId});
  cleanupDb = new Firestore({projectId: cleanupProjectId});
  enabled = new FirestoreAssistantSessionRepository(db, undefined, {historyReferences: true});
  disabled = new FirestoreAssistantSessionRepository(db);
});

after(async () => {
  if (skip) return;
  for (const uid of [owner, intruder, guest]) await db.recursiveDelete(db.collection("users").doc(uid));
  await cleanupDb.recursiveDelete(cleanupDb.collection("users"));
  await db.terminate();
  await cleanupDb.terminate();
});

// ---- fixtures --------------------------------------------------------------

function interpretation(): AssistantInterpretation {
  return {schemaVersion: 1, language: "en", intent: "recommend", operations: [], ambiguities: [],
    contradictions: [], clarificationQuestion: null, explanationTarget: null};
}

function place(id: string): Record<string, unknown> {
  return {id, displayName: {text: `Synthetic ${id}`}, formattedAddress: "Synthetic address",
    location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types: ["restaurant"],
    businessStatus: "OPERATIONAL", rating: 4.5, userRatingCount: 100};
}

class ScriptedPlaces implements PlacesTransport {
  calls = 0;
  places: unknown[] = [];
  async searchNearby(): Promise<GooglePlacesPage> {
    this.calls += 1;
    return {places: this.places};
  }
  async searchText(): Promise<GooglePlacesPage> {
    this.calls += 1;
    return {places: this.places};
  }
}

interface Counters {places: ScriptedPlaces; details: string[]; interpretations: number}

function deps(sessions: FirestoreAssistantSessionRepository, counters: Counters, options: {historyReferences?: boolean; outputs?: unknown[]} = {}): AssistantOrchestratorDependencies {
  const transport = new MockAssistantInterpretationTransport(options.outputs ?? []);
  const interpret = transport.interpret.bind(transport);
  transport.interpret = async (...args: Parameters<typeof interpret>) => {
    counters.interpretations += 1;
    return interpret(...args);
  };
  return {
    transport,
    sessions,
    recommendation: {loadProfile: async () => ({exists: true, data: {}}), placesTransport: counters.places},
    history: {
      details: async (id: string) => {
        counters.details.push(id);
        return {id, name: `Current ${id}`, types: ["restaurant"], rating: 4.5};
      },
      registry: {loadByPlaceIds: async () => new Map<string, unknown>()},
    },
    ...(options.historyReferences === undefined ? {} : {historyReferences: options.historyReferences}),
    now: () => new Date(),
  };
}

function counters(): Counters {
  return {places: new ScriptedPlaces(), details: [], interpretations: 0};
}

type Page = Extract<AssistantTurnResponse, {status: "message_page"}>;
type RecommendationResponse = Extract<AssistantTurnResponse, {recommendation: unknown}>;
async function page(userId: string, sessionId: string, dependencies: AssistantOrchestratorDependencies, beforeTurn?: number): Promise<Page> {
  const response = await orchestrateAssistantTurn(userId, {action: "load_messages_page", sessionId, ...(beforeTurn === undefined ? {} : {beforeTurn})}, dependencies);
  assert.equal(response.status, "message_page");
  return response as Page;
}

async function allMessages(userId: string, sessionId: string, dependencies: AssistantOrchestratorDependencies): Promise<{pages: Page[]; messages: AssistantPagedMessage[]}> {
  const pages = [await page(userId, sessionId, dependencies)];
  for (let cursor = pages[0].olderCursor; cursor !== null; cursor = pages[pages.length - 1].olderCursor) {
    pages.push(await page(userId, sessionId, dependencies, cursor));
    assert.ok(pages.length < 50, "pagination did not terminate");
  }
  return {pages, messages: [...pages].reverse().flatMap((p) => p.messages)};
}

/** One real recommendation turn through the orchestrator (server-side reference). */
async function recommend(sessions: FirestoreAssistantSessionRepository, sessionId: string, placeIds: string[], c: Counters): Promise<RecommendationResponse> {
  const current = await sessions.load(owner, sessionId);
  assert.ok(current);
  c.places.places = placeIds.map(place);
  const response = await orchestrateAssistantTurn(owner, {action: "turn", sessionId, expectedRevision: current.revision,
    message: "Recommend somewhere for dinner", origin}, deps(sessions, c, {outputs: [interpretation()]}));
  assert.equal(response.status, "recommendation");
  return response as RecommendationResponse;
}

function messages(userId: string, sessionId: string) {
  return db.collection("users").doc(userId).collection("assistantSessions").doc(sessionId).collection("assistantMessages");
}

function reference(main: string[], alternatives: string[] = []): RecommendationReference {
  return {kind: "recommendation_reference", version: 1, generationId: randomUUID(), messageId: randomUUID(), mainPlaceIds: main, alternativePlaceIds: alternatives};
}

/** Appends one turn through the production commit path with a server-shaped reference. */
async function commit(sessions: FirestoreAssistantSessionRepository, userId: string, sessionId: string, kind: string, keep?: RecommendationReference | null) {
  const current = await sessions.load(userId, sessionId);
  assert.ok(current);
  return sessions.commit(userId, sessionId, {expectedRevision: current.revision, state: current.state,
    lastRecommendation: keep === undefined ? current.lastRecommendation : keep, userMessage: `user ${current.revision + 1}`,
    assistantMessage: kind === "recommendation" ? "Restaurant recommendations are ready." : "More information was requested.",
    responseKind: kind, now: new Date()});
}

const ids = (response: RecommendationResponse) => ({
  main: response.recommendation.mainResults.map((item) => item.restaurant.placeId),
  alternatives: response.recommendation.alternatives.map((item) => item.restaurant.placeId),
});

// ---- validation (no emulator) ---------------------------------------------

test("historical places validator accepts only bounded ID-only shapes", () => {
  const ref = reference(["main-aa", "main-bb"], ["alt-cc"]);
  const places = historicalPlacesFrom(ref);
  assert.deepEqual(places, {version: 1, generationId: ref.generationId, mainPlaceIds: ["main-aa", "main-bb"], alternativePlaceIds: ["alt-cc"]});
  assert.ok(isHistoricalRecommendationPlaces(places));
  assert.notEqual(places.mainPlaceIds, ref.mainPlaceIds, "arrays are copied");
  const bad: unknown[] = [
    null, [], "x", {...places, version: 2}, {...places, name: "Synthetic"}, {...places, score: 0.9},
    {...places, generationId: "bad id!"}, {...places, mainPlaceIds: ["ok-id1", "ok-id1"]},
    {...places, mainPlaceIds: ["ok-id1"], alternativePlaceIds: ["ok-id1"]}, {...places, mainPlaceIds: "ok-id1"},
    {...places, mainPlaceIds: [{placeId: "ok-id1"}]}, {...places, mainPlaceIds: ["abc"]},
    {...places, mainPlaceIds: Array.from({length: 101}, (_, i) => `place-${i}`), alternativePlaceIds: []},
    {version: 1, mainPlaceIds: [], alternativePlaceIds: []},
  ];
  for (const value of bad) assert.equal(isHistoricalRecommendationPlaces(value), false, JSON.stringify(value)?.slice(0, 80));
  assert.ok(isHistoricalRecommendationPlaces({...places, mainPlaceIds: Array.from({length: 60}, (_, i) => `place-${i}`), alternativePlaceIds: Array.from({length: 40}, (_, i) => `alt-${i}`)}));
  // The shared bounds did not change the existing reference validator.
  assert.ok(isRecommendationReference(ref));
  assert.equal(isRecommendationReference({...ref, mainPlaceIds: Array.from({length: 101}, (_, i) => `place-${i}`)}), false);
});

// ---- feature flag ------------------------------------------------------------

test("flag off: nothing is written and nothing new is exposed", {skip}, async () => {
  const c = counters();
  const created = await disabled.create(owner, new Date());
  const response = await recommend(disabled, created.sessionId, ["off-place-1", "off-place-2"], c);
  const stored = await messages(owner, created.sessionId).get();
  assert.equal(stored.size, 2);
  assert.ok(stored.docs.every((doc) => !("recommendationPlaces" in doc.data())), "no reference written while disabled");
  const assistant = stored.docs.find((doc) => doc.get("role") === "assistant");
  const current = (await disabled.load(owner, created.sessionId))?.lastRecommendation as RecommendationReference;
  assert.equal(assistant?.id, current.messageId, "existing provenance is still written");
  assert.deepEqual(current.mainPlaceIds, ids(response).main);
  for (const flag of [undefined, false]) {
    const result = await page(owner, created.sessionId, deps(disabled, c, flag === undefined ? {} : {historyReferences: flag}));
    assert.ok(result.messages.every((m) => !("historicalRecommendation" in m) && !("recommendationPlaces" in m)));
    assert.equal(result.messages.find((m) => m.role === "assistant")?.currentRecommendation, true, "current behaviour unchanged");
  }
  // Read flag on, but no data written: the message is reported unavailable, not reconstructed from the session reference.
  const read = await page(owner, created.sessionId, deps(disabled, c, {historyReferences: true}));
  assert.deepEqual(read.messages.find((m) => m.role === "assistant")?.historicalRecommendation, {status: "unavailable"});
});

test("write flag on, read flag off: stored references are not exposed", {skip}, async () => {
  const c = counters();
  const created = await enabled.create(owner, new Date());
  await recommend(enabled, created.sessionId, ["hidden-place-1"], c);
  const result = await page(owner, created.sessionId, deps(enabled, c));
  assert.ok(result.messages.every((m) => !("historicalRecommendation" in m) && !("recommendationPlaces" in m)));
});

// ---- persistence and provenance ------------------------------------------------

test("each generation keeps its own ordered references; only the latest is current", {skip}, async () => {
  const c = counters();
  const created = await enabled.create(owner, new Date());
  const japanese = await recommend(enabled, created.sessionId, ["jp-place-1", "shared-place", "jp-place-2"], c);
  await commit(enabled, owner, created.sessionId, "clarification");
  const korean = await recommend(enabled, created.sessionId, ["kr-place-1", "kr-place-2", "shared-place"], c);
  const western = await recommend(enabled, created.sessionId, ["shared-place", "west-place-1"], c);

  const session = await enabled.load(owner, created.sessionId);
  assert.ok(session && isRecommendationReference(session.lastRecommendation));
  // Stored data is exactly the server response's IDs, in order, on the generation's own message.
  const stored = await messages(owner, created.sessionId).get();
  const withPlaces = stored.docs.filter((doc) => "recommendationPlaces" in doc.data());
  assert.equal(withPlaces.length, 3, "only the three recommendation messages carry references");
  for (const doc of withPlaces) {
    const data = doc.data();
    assert.equal(data.role, "assistant");
    assert.equal(data.responseKind, "recommendation");
    assert.equal(data.recommendationPlaces.generationId, data.recommendationGenerationId);
    assert.deepEqual(Object.keys(data.recommendationPlaces).sort(), ["alternativePlaceIds", "generationId", "mainPlaceIds", "version"]);
    assert.ok(!JSON.stringify(data).includes("Synthetic"), "no names or addresses are stored");
    assert.ok(!["score", "rank", "matchPercent", "relativeCloseness", "explanations"].some((key) => JSON.stringify(data).includes(key)));
  }
  assert.equal(stored.docs.filter((doc) => doc.get("role") === "user" && "recommendationPlaces" in doc.data()).length, 0);

  const read = deps(enabled, c, {historyReferences: true});
  const placesCalls = c.places.calls;
  const interpretations = c.interpretations;
  const {messages: paged} = await allMessages(owner, created.sessionId, read);
  const recommendations = paged.filter((m) => m.responseKind === "recommendation");
  const generations = new Map(stored.docs.map((doc) => [doc.id, doc.get("recommendationGenerationId")]));
  assert.deepEqual(recommendations.map((m) => m.historicalRecommendation), [japanese, korean, western].map((r, i) => ({status: "available",
    generationId: generations.get(recommendations[i].messageId), mainPlaceIds: ids(r).main, alternativePlaceIds: ids(r).alternatives})));
  assert.equal(new Set(recommendations.map((m) => (m.historicalRecommendation as {generationId?: string}).generationId)).size, 3, "one distinct generation per message");
  assert.deepEqual(recommendations.map((m) => m.currentRecommendation === true), [false, false, true]);
  assert.equal(recommendations[2].messageId, (session.lastRecommendation as RecommendationReference).messageId);
  assert.ok(paged.filter((m) => m.responseKind !== "recommendation").every((m) => !("historicalRecommendation" in m)));
  assert.ok(paged.every((m) => !("recommendationPlaces" in m) && !("matchPercent" in m)));
  // Paging made no Places, details or Gemini requests.
  assert.equal(c.places.calls, placesCalls);
  assert.equal(c.interpretations, interpretations);
  assert.deepEqual(c.details, []);
});

test("main/alternative grouping and order round-trip exactly", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  const ref = reference(["zeta-place", "alpha-place", "mid-place"], ["omega-alt", "beta-alt"]);
  await commit(enabled, owner, created.sessionId, "recommendation", ref);
  const empty = reference([], []);
  await commit(enabled, owner, created.sessionId, "no_results", empty);
  const result = await page(owner, created.sessionId, deps(enabled, counters(), {historyReferences: true}));
  const [first, second] = result.messages.filter((m) => m.role === "assistant");
  assert.deepEqual(first.historicalRecommendation, {status: "available", generationId: ref.generationId, mainPlaceIds: ["zeta-place", "alpha-place", "mid-place"], alternativePlaceIds: ["omega-alt", "beta-alt"]});
  assert.deepEqual(second.historicalRecommendation, {status: "available", generationId: empty.generationId, mainPlaceIds: [], alternativePlaceIds: []});
  assert.equal(second.currentRecommendation, true);
});

test("turns that keep, clear or do not create a reference write nothing", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  const ref = reference(["keep-place-1"]);
  await commit(enabled, owner, created.sessionId, "recommendation", ref);
  await commit(enabled, owner, created.sessionId, "clarification"); // keeps the current reference
  await commit(enabled, owner, created.sessionId, "clarification", null); // clears it
  // A new reference with a non-recommendation kind is not a recommendation message.
  await commit(enabled, owner, created.sessionId, "clarification", reference(["odd-place-1"]));
  const stored = await messages(owner, created.sessionId).get();
  assert.equal(stored.docs.filter((doc) => "recommendationPlaces" in doc.data()).length, 1);
});

test("stale, concurrent, expired and marked commits persist no references", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  const session = await enabled.load(owner, created.sessionId);
  assert.ok(session);
  const commitWith = (ref: RecommendationReference, expectedRevision = 0) => enabled.commit(owner, created.sessionId, {
    expectedRevision, state: session.state, lastRecommendation: ref, userMessage: "go",
    assistantMessage: "Restaurant recommendations are ready.", responseKind: "recommendation", now: new Date()});
  const a = reference(["race-a-place"]);
  const b = reference(["race-b-place"]);
  const results = await Promise.allSettled([commitWith(a), commitWith(b)]);
  assert.equal(results.filter((r) => r.status === "fulfilled").length, 1);
  const loser = results.find((r) => r.status === "rejected");
  assert.ok(loser && (loser as PromiseRejectedResult).reason instanceof AssistantSessionConflictError);
  await assert.rejects(commitWith(reference(["stale-place"]), 0), AssistantSessionConflictError);
  const stored = (await messages(owner, created.sessionId).get()).docs.filter((doc) => "recommendationPlaces" in doc.data());
  assert.equal(stored.length, 1);
  const winner = (await enabled.load(owner, created.sessionId))?.lastRecommendation as RecommendationReference;
  assert.equal(stored[0].id, winner.messageId);
  assert.deepEqual(stored[0].get("recommendationPlaces").mainPlaceIds, winner.mainPlaceIds);
  const all = JSON.stringify((await messages(owner, created.sessionId).get()).docs.map((doc) => doc.data()));
  assert.ok(!all.includes("stale-place"));
  assert.equal(all.includes("race-a-place") && all.includes("race-b-place"), false, "the losing generation left nothing");

  const sessionRef = db.collection("users").doc(owner).collection("assistantSessions").doc(created.sessionId);
  await sessionRef.update({expiresAt: Timestamp.fromMillis(Date.now() - 1000)});
  await assert.rejects(commitWith(reference(["expired-place"]), 1), AssistantSessionNotFoundError);
  await sessionRef.update({expiresAt: Timestamp.fromMillis(Date.now() + 86_400_000), deletedAt: Timestamp.now()});
  await assert.rejects(commitWith(reference(["marked-place"]), 1), AssistantSessionNotFoundError);
  const after = JSON.stringify((await messages(owner, created.sessionId).get()).docs.map((doc) => doc.data()));
  assert.ok(!after.includes("expired-place") && !after.includes("marked-place"));
  const read = deps(enabled, counters(), {historyReferences: true});
  await assert.rejects(page(owner, created.sessionId, read), AssistantSessionNotFoundError);
  await sessionRef.update({deletedAt: null});
  await sessionRef.update({expiresAt: Timestamp.fromMillis(Date.now() - 1000)});
  await assert.rejects(page(owner, created.sessionId, read), AssistantSessionNotFoundError);
});

// ---- malformed and legacy data ---------------------------------------------------

test("malformed or mismatched stored references are unavailable, never partial", {skip}, async () => {
  const read = deps(enabled, counters(), {historyReferences: true});
  const variants: Array<(good: Record<string, unknown>) => Record<string, unknown>> = [
    (good) => ({...good, name: "Synthetic name"}),
    (good) => ({...good, version: 2}),
    (good) => ({...good, generationId: randomUUID()}), // another generation's provenance
    (good) => ({...good, mainPlaceIds: ["dup-place", "dup-place"]}),
    (good) => ({...good, mainPlaceIds: ["ok-place-1", "bad id!"]}),
    (good) => ({...good, mainPlaceIds: Array.from({length: 101}, (_, i) => `big-place-${i}`)}),
    (good) => ({...good, alternativePlaceIds: "not-a-list"}),
    () => ({mainPlaceIds: ["ok-place-1"]}),
  ];
  for (const variant of variants) {
    const created = await enabled.create(owner, new Date());
    const ref = reference(["ok-place-1", "ok-place-2"]);
    await commit(enabled, owner, created.sessionId, "recommendation", ref);
    const doc = messages(owner, created.sessionId).doc(ref.messageId);
    await doc.update({recommendationPlaces: variant((await doc.get()).get("recommendationPlaces"))});
    const result = await page(owner, created.sessionId, read);
    const message = result.messages.find((m) => m.messageId === ref.messageId);
    assert.deepEqual(message?.historicalRecommendation, {status: "unavailable"});
    assert.equal(message?.currentRecommendation, true, "current-reference behaviour is unchanged");
  }
  // A reference on a message that is not a recommendation is ignored entirely.
  const created = await enabled.create(owner, new Date());
  await commit(enabled, owner, created.sessionId, "clarification");
  const [assistant] = (await messages(owner, created.sessionId).where("role", "==", "assistant").get()).docs;
  await assistant.ref.update({recommendationPlaces: historicalPlacesFrom(reference(["planted-place"]))});
  const result = await page(owner, created.sessionId, read);
  assert.ok(result.messages.every((m) => !("historicalRecommendation" in m)));
});

test("legacy and pre-3F messages stay readable and are never reconstructed", {skip}, async () => {
  const read = deps(enabled, counters(), {historyReferences: true});
  // Legacy order-based session with a recommendation-kind message.
  const legacy = await enabled.create(owner, new Date());
  const legacyMessages = messages(owner, legacy.sessionId);
  const createdAt = Timestamp.fromMillis(Date.now() - 60_000);
  await legacyMessages.doc("legacy-user-1").set({role: "user", text: "Find food", order: 0, createdAt});
  await legacyMessages.doc("legacy-asst-1").set({role: "assistant", text: "Restaurant recommendations are ready.", responseKind: "recommendation", order: 1, createdAt});
  await db.collection("users").doc(owner).collection("assistantSessions").doc(legacy.sessionId).update({revision: 1});
  const legacyPage = await page(owner, legacy.sessionId, read);
  assert.deepEqual(legacyPage.messages.map((m) => [m.orderSource, m.text]), [["legacy_timestamp", "Find food"], ["legacy_timestamp", "Restaurant recommendations are ready."]]);
  assert.deepEqual(legacyPage.messages[1].historicalRecommendation, {status: "unavailable"});

  // A pre-3F generation (written while disabled) followed by a 3F generation.
  const mixed = await disabled.create(owner, new Date());
  const pre = reference(["pre-place-1", "pre-place-2"]);
  await commit(disabled, owner, mixed.sessionId, "recommendation", pre);
  const mixedRead = await page(owner, mixed.sessionId, read);
  const preMessage = mixedRead.messages.find((m) => m.messageId === pre.messageId);
  assert.equal(preMessage?.currentRecommendation, true, "exact provenance keeps the existing current behaviour");
  assert.deepEqual(preMessage?.historicalRecommendation, {status: "unavailable"}, "not copied from the session reference");
  const next = reference(["pre-place-1", "new-place-1"]);
  await commit(enabled, owner, mixed.sessionId, "recommendation", next);
  const afterNext = await page(owner, mixed.sessionId, read);
  assert.deepEqual(afterNext.messages.find((m) => m.messageId === pre.messageId)?.historicalRecommendation, {status: "unavailable"}, "not reconstructed from the newer reference");
  assert.equal(afterNext.messages.find((m) => m.messageId === pre.messageId)?.currentRecommendation, undefined);
  assert.deepEqual(afterNext.messages.find((m) => m.messageId === next.messageId)?.historicalRecommendation, {status: "available", generationId: next.generationId, mainPlaceIds: ["pre-place-1", "new-place-1"], alternativePlaceIds: []});

  // Older (unpaged) clients receive exactly the previous resume_chat shape.
  const resumed = await orchestrateAssistantTurn(owner, {action: "resume_chat", sessionId: mixed.sessionId}, read);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status !== "session_loaded") return;
  assert.ok(resumed.messages.every((m) => Object.keys(m).every((key) => ["createdAt", "responseKind", "role", "text", "explanation"].includes(key))));
});

// ---- pagination ------------------------------------------------------------------

test("references stay attached to their own messages across page boundaries", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  const refs: Record<number, RecommendationReference> = {};
  for (let turn = 1; turn <= 25; turn++) {
    if (turn % 5 === 0 || turn === 1) {
      refs[turn] = reference([`page-${turn}-a`, "shared-page-place"], [`page-${turn}-alt`]);
      await commit(enabled, owner, created.sessionId, "recommendation", refs[turn]);
    } else {
      await commit(enabled, owner, created.sessionId, "clarification");
    }
  }
  const {pages, messages: paged} = await allMessages(owner, created.sessionId, deps(enabled, counters(), {historyReferences: true}));
  assert.ok(pages.length >= 2, "spans more than one page");
  assert.deepEqual(paged.map((m) => [m.turn, m.turnPart]), Array.from({length: 25}, (_, i) => [[i + 1, 0], [i + 1, 1]]).flat());
  for (const message of paged.filter((m) => m.role === "assistant")) {
    const ref = refs[message.turn];
    if (ref) {
      assert.deepEqual(message.historicalRecommendation, {status: "available", generationId: ref.generationId, mainPlaceIds: ref.mainPlaceIds, alternativePlaceIds: ref.alternativePlaceIds}, `turn ${message.turn}`);
      assert.equal(message.messageId, ref.messageId);
    } else {
      assert.equal("historicalRecommendation" in message, false, `turn ${message.turn}`);
    }
  }
  assert.deepEqual(paged.filter((m) => m.currentRecommendation).map((m) => m.turn), [25]);
});

test("cross-user and cross-session reads are rejected", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  await commit(enabled, owner, created.sessionId, "recommendation", reference(["private-place-1"]));
  const read = deps(enabled, counters(), {historyReferences: true});
  await assert.rejects(page(intruder, created.sessionId, read), AssistantSessionNotFoundError);
  await assert.rejects(page(owner, randomUUID(), read), AssistantSessionNotFoundError);
});

// ---- Group Dining authorization -------------------------------------------------

async function groupWithHost(hostUid: string, version = 4) {
  await db.collection("systemConfig").doc("groupAssistantSelection").set({schemaVersion: 1, enabled: true, activationId: "test-activation-000001"});
  const group = db.collection("groups").doc();
  await group.set({status: "open", hostUid, version, memberCount: 2, membershipRevision: 1, allReady: false});
  await group.collection("members").doc(hostUid).set({ready: false});
  await group.collection("members").doc(guest).set({ready: false});
  await group.collection("privatePreferences").doc(hostUid).set({halalRequired: false});
  await group.collection("privatePreferences").doc(guest).set({halalRequired: false});
  return group;
}

test("flag off: historical references never authorize Group Dining selection (both paths)", {skip}, async () => {
  const c = counters();
  const created = await enabled.create(owner, new Date());
  const older = await recommend(enabled, created.sessionId, ["old-only-place", "shared-group-place"], c);
  const olderMessage = (await messages(owner, created.sessionId).where("responseKind", "==", "recommendation").get()).docs[0];
  const olderGeneration = olderMessage.get("recommendationGenerationId") as string;
  await recommend(enabled, created.sessionId, ["shared-group-place", "new-only-place"], c);
  const current = (await enabled.load(owner, created.sessionId))?.lastRecommendation as RecommendationReference;
  assert.ok(isRecommendationReference(current));
  assert.notEqual(current.generationId, olderGeneration);
  assert.deepEqual(ids(older).main.includes("shared-group-place"), true);
  const group = await groupWithHost(owner);
  const base = {action: "selectAssistant", groupId: group.id, sessionId: created.sessionId, groupVersion: 4};

  // Path 1: explicit generation/message provenance.
  const ok = await readAssistantSelectionContext(db, owner, {...base, generationId: current.generationId, messageId: current.messageId, placeId: "shared-group-place"});
  assert.equal(ok.recommendationGenerationId, current.generationId);
  await readAssistantSelectionContext(db, owner, {...base, generationId: current.generationId, messageId: current.messageId, placeId: "new-only-place"});
  for (const input of [
    {generationId: olderGeneration, messageId: olderMessage.id, placeId: "old-only-place"}, // historical message
    {generationId: olderGeneration, messageId: olderMessage.id, placeId: "shared-group-place"}, // repeated ID, old generation
    {generationId: current.generationId, messageId: olderMessage.id, placeId: "shared-group-place"}, // mixed provenance
    {generationId: olderGeneration, messageId: current.messageId, placeId: "shared-group-place"},
    {generationId: current.generationId, messageId: current.messageId, placeId: "old-only-place"}, // only in history
  ]) {
    await assert.rejects(readAssistantSelectionContext(db, owner, {...base, ...input}), {code: "failed-precondition"}, JSON.stringify(input));
  }

  // Path 2: context derived from the session revision only.
  const revision = (await enabled.load(owner, created.sessionId))?.revision ?? -1;
  assert.ok(revision > 0);
  const context = {action: "assistantContext", groupId: group.id, sessionId: created.sessionId, sessionRevision: revision};
  const resolved = await assistantSelectionContext(db, owner, {...context, placeId: "shared-group-place"});
  assert.deepEqual([resolved.generationId, resolved.messageId], [current.generationId, current.messageId], "a repeated ID resolves only to the current generation");
  await assert.rejects(assistantSelectionContext(db, owner, {...context, placeId: "old-only-place"}), {code: "failed-precondition"});
  await assert.rejects(assistantSelectionContext(db, owner, {...context, sessionRevision: revision - 1, placeId: "shared-group-place"}), {code: "failed-precondition"});

  // Cross-user: another user's session id is never read under the host.
  await assert.rejects(readAssistantSelectionContext(db, intruder, {...base, generationId: current.generationId, messageId: current.messageId, placeId: "shared-group-place"}), {code: "permission-denied"});
  const intruderGroup = await groupWithHost(intruder);
  await assert.rejects(readAssistantSelectionContext(db, intruder, {...base, groupId: intruderGroup.id, generationId: current.generationId, messageId: current.messageId, placeId: "shared-group-place"}), {code: "failed-precondition"});
  await assert.rejects(assistantSelectionContext(db, intruder, {...context, groupId: intruderGroup.id, placeId: "shared-group-place"}), {code: "failed-precondition"});

  // Marked and expired sessions authorize nothing.
  const sessionRef = db.collection("users").doc(owner).collection("assistantSessions").doc(created.sessionId);
  await sessionRef.update({deletedAt: Timestamp.now()});
  await assert.rejects(readAssistantSelectionContext(db, owner, {...base, generationId: current.generationId, messageId: current.messageId, placeId: "shared-group-place"}), {code: "failed-precondition"});
  await sessionRef.update({deletedAt: null, expiresAt: Timestamp.fromMillis(Date.now() - 1000)});
  await assert.rejects(readAssistantSelectionContext(db, owner, {...base, generationId: current.generationId, messageId: current.messageId, placeId: "shared-group-place"}), {code: "failed-precondition"});
});

// ---- retention -------------------------------------------------------------------

test("manual deletion removes the messages that carry references", {skip}, async () => {
  const created = await enabled.create(owner, new Date());
  await commit(enabled, owner, created.sessionId, "recommendation", reference(["delete-place-1"]));
  const response = await orchestrateAssistantTurn(owner, {action: "delete_session", sessionId: created.sessionId}, deps(enabled, counters(), {historyReferences: true}));
  assert.deepEqual(response, {status: "session_deleted", sessionId: created.sessionId, physicalDeletion: "complete"});
  assert.equal((await messages(owner, created.sessionId).get()).size, 0);
});

test("scheduled cleanup removes expired sessions with references; active ones keep theirs", {skip}, async () => {
  const repo = new FirestoreAssistantSessionRepository(cleanupDb, undefined, {historyReferences: true});
  const user = `history-refs-cleanup-${process.pid}`;
  const make = async () => {
    const created = await repo.create(user, new Date());
    const current = await repo.load(user, created.sessionId);
    assert.ok(current);
    await repo.commit(user, created.sessionId, {expectedRevision: 0, state: current.state, lastRecommendation: reference(["cleanup-place-1"]),
      userMessage: "go", assistantMessage: "Restaurant recommendations are ready.", responseKind: "recommendation", now: new Date()});
    return cleanupDb.collection("users").doc(user).collection("assistantSessions").doc(created.sessionId);
  };
  const expired = await make();
  const active = await make();
  await expired.update({expiresAt: Timestamp.fromMillis(Date.now() - 2 * 3_600_000)});
  const report = await cleanupExpiredAssistantSessions(cleanupDb, {dryRun: false});
  assert.equal(report.completed, 1);
  assert.equal((await expired.get()).exists, false);
  assert.equal((await expired.collection("assistantMessages").get()).size, 0);
  const kept = await active.collection("assistantMessages").get();
  assert.equal(kept.docs.filter((doc) => "recommendationPlaces" in doc.data()).length, 1, "active conversations keep older messages");
});

test("account deletion removes every message reference for the user", {skip}, async () => {
  const user = `history-refs-account-${process.pid}`;
  for (let i = 0; i < 2; i++) {
    const created = await enabled.create(user, new Date());
    await commit(enabled, user, created.sessionId, "recommendation", reference([`account-place-${i}`]));
  }
  const userDoc = db.collection("users").doc(user);
  const before = await db.collectionGroup("assistantMessages").get();
  assert.ok(before.docs.some((doc) => doc.ref.path.startsWith(`${userDoc.path}/`)));
  // Same operation as deleteAccountV1's deleteUserData.
  await db.recursiveDelete(userDoc);
  const after = await db.collectionGroup("assistantMessages").get();
  assert.ok(after.docs.every((doc) => !doc.ref.path.startsWith(`${userDoc.path}/`)));
});

test("more options save each batch on its own message, selectable for a group", {skip}, async () => {
  const count = counters();
  count.places.places = Array.from({length: 12}, (_, index) => ({
    ...place(`batch-place-${String(index + 1).padStart(2, "0")}`), ...(index === 11 ? {rating: 5, userRatingCount: 1} : {})}));
  const more = {...interpretation(), intent: "more"};
  const dependencies = deps(enabled, count, {historyReferences: true, outputs: [
    {...interpretation(), answerFocus: "highest_rating"}, {...more, followup: {count: 3}}, more]});
  const {sessionId} = await enabled.create(owner, new Date());
  const turn = async (message: string, expectedRevision: number) => orchestrateAssistantTurn(owner,
    {action: "turn", sessionId, expectedRevision, message, origin, client: {}}, dependencies);
  const first = await turn("Recommend food", 0);
  assert.equal(first.status, "recommendation");
  const searches = count.places.calls;
  const second = await turn("show me more", 1);
  const third = await turn("any others", 2);
  assert.ok(second.status === "more_results" && third.status === "more_results");
  if (second.status !== "more_results" || third.status !== "more_results") return;
  assert.equal(count.places.calls, searches);

  const session = await enabled.load(owner, sessionId);
  assert.ok(session);
  const reference = session.lastRecommendation;
  assert.ok(isRecommendationReference(reference));
  assert.equal(reference.mainPlaceIds.length, 12);
  // The direct answer takes one of the first five places and never returns.
  assert.ok(first.status === "recommendation" && first.display);
  if (first.status !== "recommendation" || !first.display) return;
  const firstShown = [...first.display.answer, ...first.display.list].sort((a, b) => a - b);
  const answered = reference.mainPlaceIds.indexOf("batch-place-12");
  assert.deepEqual(first.display.answer, [answered]);
  assert.equal(second.more.mainPlaceIds.length, 3);
  assert.equal(new Set([...firstShown, ...second.more.positions, ...third.more.positions]).size, 12);
  assert.ok(![...second.more.positions, ...third.more.positions].includes(answered));

  const loaded = await page(owner, sessionId, dependencies);
  const batches = loaded.messages.filter((message) => message.responseKind === "recommendation");
  assert.equal(batches.length, 3);
  assert.deepEqual(batches[1].historicalRecommendation, {status: "available", generationId: reference.generationId,
    mainPlaceIds: second.more.mainPlaceIds, alternativePlaceIds: [], mainRanks: second.more.positions.map((position) => position + 1), alternativeRanks: []});
  assert.deepEqual(batches[0].historicalRecommendation, {status: "available", generationId: reference.generationId,
    mainPlaceIds: firstShown.map((position) => reference.mainPlaceIds[position]), alternativePlaceIds: [],
    mainRanks: firstShown.map((position) => position + 1), alternativeRanks: []});
  assert.equal(batches[1].text, "More restaurant recommendations are ready.");

  const chosen = second.recommendationReference;
  assert.ok(chosen);
  const select = (placeId: string) => db.runTransaction(async (tx) => resolveAssistantProvenance(tx,
    await tx.get(db.doc(`users/${owner}/assistantSessions/${sessionId}`)),
    {...chosen, placeId}, {historyReferences: true}, Date.now()));
  assert.equal((await select(second.more.mainPlaceIds[0])).source, "historical");
  await assert.rejects(select(reference.mainPlaceIds[0]));

  const direct = first.recommendationReference;
  assert.ok(direct);
  assert.equal((await db.runTransaction(async (tx) => resolveAssistantProvenance(tx,
    await tx.get(db.doc(`users/${owner}/assistantSessions/${sessionId}`)),
    {...direct, placeId: "batch-place-12"}, {historyReferences: true}, Date.now()))).messageId, direct.messageId);

  // A batch that does not match the stored list is refused whole.
  await assert.rejects(enabled.commit(owner, sessionId, {expectedRevision: 3, state: session.state, lastRecommendation: reference,
    userMessage: "x", assistantMessage: "x", responseKind: "recommendation", now: new Date(),
    batch: {messageId: randomUUID(), generationId: reference.generationId, mainPlaceIds: ["forged-place"],
      alternativePlaceIds: [], mainRanks: [1], alternativeRanks: []}}), AssistantSessionConflictError);
  const stored = await db.collection(`users/${owner}/assistantSessions/${sessionId}/assistantMessages`).get();
  assert.doesNotMatch(JSON.stringify([session, ...stored.docs.map((doc) => doc.data())]), /Synthetic|relativeCloseness|"rating"/);
});
