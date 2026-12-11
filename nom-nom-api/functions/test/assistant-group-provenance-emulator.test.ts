/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
// Phase 3F.2B: Group Dining selection from any valid earlier Assistant
// recommendation, resolved server-side from the exact stored message.
// Synthetic IDs and the local Firestore emulator only.
import {strict as assert} from "node:assert";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {randomUUID} from "node:crypto";
import {after, before, test} from "node:test";
import {DocumentReference, Firestore, Timestamp} from "firebase-admin/firestore";
import {
  AssistantInterpretation,
  AssistantOrchestratorDependencies,
  AssistantTurnResponse,
  FirestoreAssistantSessionRepository,
  MockAssistantInterpretationTransport,
  orchestrateAssistantTurn,
} from "../src/assistant/index.js";
import {RecommendationReference, isRecommendationReference} from "../src/assistant/recommendation-reference.js";
import {readAssistantSelectionContext} from "../src/group-dining/assistant-selection-context.js";
import {assistantSelectionContext} from "../src/group-dining/assistant-context.js";
import {selectAssistantRestaurant} from "../src/group-dining/assistant-selection.js";
import {assistantVotingOperation} from "../src/group-dining/assistant-operations.js";
import {CurrentGroupPlace} from "../src/group-dining/current-places.js";
import {GooglePlacesPage, PlacesTransport} from "../src/recommendation/retrieval/contracts.js";

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const projectId = "demo-nomnom-group-phase1";
const candidateRulesProject = "demo-nomnom-rules-candidate";
const owner = `provenance-owner-${process.pid}`;
const intruder = `provenance-intruder-${process.pid}`;
const guest = `provenance-guest-${process.pid}`;
const origin = {source: "gps" as const, latitude: 3, longitude: 101};
const on = {historyReferences: true};
const off = {historyReferences: false};
let db: Firestore;
let sessions: FirestoreAssistantSessionRepository;
let preReferences: FirestoreAssistantSessionRepository;

before(() => {
  if (skip) return;
  if (emulator !== "127.0.0.1:18285" || process.env.GCLOUD_PROJECT !== projectId) {
    throw new Error("This test only runs against the isolated demo emulator.");
  }
  db = new Firestore({projectId});
  sessions = new FirestoreAssistantSessionRepository(db, undefined, on);
  preReferences = new FirestoreAssistantSessionRepository(db);
});

after(async () => {
  if (skip) return;
  for (const uid of [owner, intruder, guest]) await db.recursiveDelete(db.collection("users").doc(uid));
  await db.terminate();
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
  places: unknown[] = [];
  async searchNearby(): Promise<GooglePlacesPage> {
    return {places: this.places};
  }
  async searchText(): Promise<GooglePlacesPage> {
    return {places: this.places};
  }
}

function deps(repository: FirestoreAssistantSessionRepository, places: ScriptedPlaces, historyReferences: boolean): AssistantOrchestratorDependencies {
  return {
    transport: new MockAssistantInterpretationTransport([interpretation()]),
    sessions: repository,
    recommendation: {loadProfile: async () => ({exists: true, data: {}}), placesTransport: places},
    historyReferences,
    now: () => new Date(),
  };
}

type Turn = Extract<AssistantTurnResponse, {recommendation: unknown}>;

/** One real recommendation turn; returns the response and the generation it committed. */
async function recommend(sessionId: string, placeIds: string[], options: {repository?: FirestoreAssistantSessionRepository; historyReferences?: boolean} = {}) {
  const repository = options.repository ?? sessions;
  const current = await repository.load(owner, sessionId);
  assert.ok(current);
  const places = new ScriptedPlaces();
  places.places = placeIds.map(place);
  const response = await orchestrateAssistantTurn(owner, {action: "turn", sessionId, expectedRevision: current.revision,
    message: "Recommend somewhere for dinner", origin}, deps(repository, places, options.historyReferences ?? true)) as Turn;
  const reference = (await repository.load(owner, sessionId))?.lastRecommendation;
  assert.ok(isRecommendationReference(reference));
  return {response, reference};
}

/** A non-recommendation turn that keeps the session's current reference. */
async function chat(sessionId: string, kind = "clarification") {
  const current = await sessions.load(owner, sessionId);
  assert.ok(current);
  await sessions.commit(owner, sessionId, {expectedRevision: current.revision, state: current.state,
    lastRecommendation: current.lastRecommendation, userMessage: "thanks", assistantMessage: "More information was requested.",
    responseKind: kind, now: new Date()});
}

function sessionRef(uid: string, sessionId: string): DocumentReference {
  return db.collection("users").doc(uid).collection("assistantSessions").doc(sessionId);
}

async function enableAssistant() {
  await db.collection("systemConfig").doc("groupAssistantSelection").set({schemaVersion: 1, enabled: true, activationId: "provenance-activation-0001"});
}

async function groupWithHost(hostUid: string, halalRequired = false) {
  await enableAssistant();
  const group = db.collection("groups").doc();
  await group.set({status: "open", hostUid, version: 4, memberCount: 2, membershipRevision: 1, allReady: false});
  await group.collection("members").doc(hostUid).set({ready: false});
  await group.collection("members").doc(guest).set({ready: false});
  await group.collection("privatePreferences").doc(hostUid).set({halalRequired});
  await group.collection("privatePreferences").doc(guest).set({halalRequired: false});
  return group;
}

const details = (halalStatus: CurrentGroupPlace["halalStatus"] = "halal_unknown") =>
  async (placeId: string): Promise<CurrentGroupPlace> => ({placeId, name: "Synthetic", address: null, latitude: 3, longitude: 101,
    types: [], rating: null, googleMapsUri: null, photos: [], halalStatus});

function exact(groupId: string, sessionId: string, reference: Pick<RecommendationReference, "generationId" | "messageId">, placeId: string) {
  return {action: "assistantContext", groupId, sessionId, messageId: reference.messageId, generationId: reference.generationId, placeId};
}

function selection(groupId: string, sessionId: string, reference: Pick<RecommendationReference, "generationId" | "messageId">, placeId: string, expectedSelectionId: string | null = null) {
  return {action: "selectAssistant", groupId, sessionId, generationId: reference.generationId, messageId: reference.messageId,
    placeId, groupVersion: 4, expectedSelectionId, requestId: `req-${randomUUID().replace(/-/g, "")}`};
}

// ---- turn responses ------------------------------------------------------------

test("recommendation turns return their exact committed reference only with the flag on", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const {response, reference} = await recommend(created.sessionId, ["turn-place-1", "turn-place-2"]);
  assert.equal(response.status, "recommendation");
  assert.deepEqual(response.recommendationReference, {messageId: reference.messageId, generationId: reference.generationId});
  const message = await sessionRef(owner, created.sessionId).collection("assistantMessages").doc(reference.messageId).get();
  assert.equal(message.get("recommendationGenerationId"), reference.generationId);

  const disabled = await preReferences.create(owner, new Date());
  const plain = await recommend(disabled.sessionId, ["turn-place-3"], {repository: preReferences, historyReferences: false});
  assert.equal("recommendationReference" in plain.response, false);

  const none = await sessions.create(owner, new Date());
  const empty = await recommend(none.sessionId, []);
  assert.equal(empty.response.status, "no_results");
  assert.equal("recommendationReference" in empty.response, false, "no_results cards are never selectable");
});

// ---- selection from earlier generations -----------------------------------------

test("flag on: any earlier recommendation authorizes exactly its own places", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const sid = created.sessionId;
  const japanese = await recommend(sid, ["jp-place-1", "shared-place", "jp-place-2"]);
  await chat(sid);
  const korean = await recommend(sid, ["kr-place-1", "shared-place"]);
  const western = await recommend(sid, ["west-place-1", "shared-place"]);
  await chat(sid, "explanation");
  const group = await groupWithHost(owner);

  // Every generation resolves to itself, including a Place ID repeated across all three.
  for (const generation of [japanese, korean, western]) {
    for (const placeId of [...generation.reference.mainPlaceIds, ...generation.reference.alternativePlaceIds]) {
      const context = await assistantSelectionContext(db, owner, exact(group.id, sid, generation.reference, placeId), on);
      assert.deepEqual([context.generationId, context.messageId], [generation.reference.generationId, generation.reference.messageId], placeId);
      assert.equal(context.confirmed, false);
    }
  }

  // Select from the oldest generation, then replace from the middle one.
  const votes = group.collection("voting").doc("current");
  const first = await selectAssistantRestaurant(db, owner, selection(group.id, sid, japanese.reference, "jp-place-1"), details(), on);
  assert.equal(first.unchanged, false);
  assert.deepEqual([(await votes.get()).get("placeId"), (await votes.get()).get("source")], ["jp-place-1", "assistant"]);
  const replaced = await assistantVotingOperation(db, owner, selection(group.id, sid, korean.reference, "kr-place-1", first.selectionId), true, details(), on);
  assert.ok("selectionId" in replaced && replaced.selectionId !== first.selectionId);
  assert.equal((await votes.get()).get("placeId"), "kr-place-1");

  // The idempotency fingerprint binds the exact message: the same request id
  // with another generation's provenance is refused.
  const retry = selection(group.id, sid, western.reference, "shared-place", replaced.selectionId);
  const done = await selectAssistantRestaurant(db, owner, retry, details(), on);
  await assert.rejects(selectAssistantRestaurant(db, owner, {...retry, generationId: korean.reference.generationId, messageId: korean.reference.messageId}, details(), on), {code: "already-exists"});
  assert.equal((await votes.get()).get("selectionId"), done.selectionId);

  // A further recommendation never touches the existing group selection.
  const before = (await votes.get()).data();
  await recommend(sid, ["later-place-1"]);
  assert.deepEqual((await votes.get()).data(), before);
  // ...and the earlier generations stay selectable afterwards.
  const later = await assistantSelectionContext(db, owner, exact(group.id, sid, japanese.reference, "jp-place-2"), on);
  assert.equal(later.messageId, japanese.reference.messageId);
});

test("flag on: mismatched, foreign or non-recommendation provenance is rejected", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const sid = created.sessionId;
  const older = await recommend(sid, ["old-only-place", "shared-place"]);
  const newer = await recommend(sid, ["new-only-place", "shared-place"]);
  await chat(sid);
  const group = await groupWithHost(owner);
  const messages = sessionRef(owner, sid).collection("assistantMessages");
  const stored = await messages.get();
  const userMessage = stored.docs.find((doc) => doc.get("role") === "user");
  const clarification = stored.docs.find((doc) => doc.get("responseKind") === "clarification");
  assert.ok(userMessage && clarification);
  const o = older.reference; const n = newer.reference;
  const rejected: Array<[string, {generationId: string; messageId: string}, string]> = [
    ["place from another generation", o, "new-only-place"],
    ["older message, newer generation", {generationId: n.generationId, messageId: o.messageId}, "shared-place"],
    ["newer message, older generation", {generationId: o.generationId, messageId: n.messageId}, "shared-place"],
    ["current message, older generation", {generationId: o.generationId, messageId: n.messageId}, "new-only-place"],
    ["unknown message", {generationId: o.generationId, messageId: randomUUID()}, "shared-place"],
    ["user message", {generationId: o.generationId, messageId: userMessage.id}, "shared-place"],
    ["clarification message", {generationId: o.generationId, messageId: clarification.id}, "shared-place"],
  ];
  for (const [label, provenance, placeId] of rejected) {
    await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, provenance, placeId), on), {code: "failed-precondition"}, label);
    await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, provenance, placeId), details(), on), {code: "failed-precondition"}, label);
  }

  // Malformed or inconsistent stored references authorize nothing.
  const base = {role: "assistant", responseKind: "recommendation", text: "Restaurant recommendations are ready.", turnRevision: 99, turnPart: 1, order: 1, createdAt: Timestamp.now()};
  const forged = randomUUID();
  const variants: Array<[string, Record<string, unknown>]> = [
    ["generation mismatch", {recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: randomUUID(), mainPlaceIds: ["forged-place"], alternativePlaceIds: []}}],
    ["extra field", {recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place"], alternativePlaceIds: [], score: 0.9}}],
    ["unbounded", {recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place", ...Array.from({length: 100}, (_, i) => `bulk-place-${i}`)], alternativePlaceIds: []}}],
    ["duplicate", {recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place", "forged-place"], alternativePlaceIds: []}}],
    ["no_results kind", {responseKind: "no_results", recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place"], alternativePlaceIds: []}}],
    ["user role", {role: "user", recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place"], alternativePlaceIds: []}}],
    ["missing places", {recommendationGenerationId: forged}],
  ];
  for (const [label, fields] of variants) {
    const id = randomUUID();
    await messages.doc(id).set({...base, ...fields});
    await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, {generationId: forged, messageId: id}, "forged-place"), on), {code: "failed-precondition"}, label);
  }
  // Control: the same shape, well formed, is accepted (the checks above are not vacuous).
  const validId = randomUUID();
  await messages.doc(validId).set({...base, recommendationGenerationId: forged, recommendationPlaces: {version: 1, generationId: forged, mainPlaceIds: ["forged-place"], alternativePlaceIds: []}});
  assert.equal((await assistantSelectionContext(db, owner, exact(group.id, sid, {generationId: forged, messageId: validId}, "forged-place"), on)).messageId, validId);

  // Cross-session: a message id from one conversation under another conversation.
  const other = await sessions.create(owner, new Date());
  await recommend(other.sessionId, ["other-session-place"]);
  await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, other.sessionId, o, "old-only-place"), on), {code: "failed-precondition"});

  // Cross-user: another host naming the owner's session and message.
  const intruderGroup = await groupWithHost(intruder);
  await assert.rejects(assistantSelectionContext(db, intruder, exact(intruderGroup.id, sid, o, "old-only-place"), on), {code: "failed-precondition"});
  await assert.rejects(selectAssistantRestaurant(db, intruder, selection(intruderGroup.id, sid, o, "old-only-place"), details(), on), {code: "failed-precondition"});
  // ...and a non-host member of the owner's group.
  await assert.rejects(assistantSelectionContext(db, guest, exact(group.id, sid, o, "old-only-place"), on), {code: "permission-denied"});

  // Incomplete exact provenance is invalid, never downgraded to the revision path.
  const without = (key: string) => Object.fromEntries(Object.entries(exact(group.id, sid, o, "old-only-place")).filter(([name]) => name !== key));
  const noGeneration = without("generationId");
  const noMessage = without("messageId");
  const revision = (await sessions.load(owner, sid))?.revision as number;
  for (const input of [noGeneration, noMessage, {...noGeneration, sessionRevision: revision}, {...noMessage, sessionRevision: revision},
    {...exact(group.id, sid, o, "old-only-place"), sessionRevision: -1}, {...exact(group.id, sid, o, "old-only-place"), messageId: "bad id!"}]) {
    await assert.rejects(assistantSelectionContext(db, owner, input, on), {code: "invalid-argument"});
  }
  assert.equal((await group.collection("voting").doc("current").get()).exists, false, "no rejected request wrote a selection");
});

test("flag off: only the current reference is selectable, by either request shape", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const sid = created.sessionId;
  const older = await recommend(sid, ["off-old-place", "off-shared-place"]);
  const newer = await recommend(sid, ["off-new-place", "off-shared-place"]);
  const group = await groupWithHost(owner);
  for (const options of [off, {}]) {
    await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, older.reference, "off-old-place"), options), {code: "failed-precondition"});
    await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, older.reference, "off-shared-place"), options), {code: "failed-precondition"});
    await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "off-old-place"), details(), options), {code: "failed-precondition"});
    await assert.rejects(assistantVotingOperation(db, owner, selection(group.id, sid, older.reference, "off-old-place"), true, details(), options), {code: "failed-precondition"});
    const current = await assistantSelectionContext(db, owner, exact(group.id, sid, newer.reference, "off-shared-place"), options);
    assert.equal(current.messageId, newer.reference.messageId);
  }
  // The pre-3F revision request is unchanged.
  const revision = (await sessions.load(owner, sid))?.revision as number;
  const legacy = await assistantSelectionContext(db, owner, {action: "assistantContext", groupId: group.id, sessionId: sid, sessionRevision: revision, placeId: "off-shared-place"}, off);
  assert.deepEqual([legacy.generationId, legacy.messageId], [newer.reference.generationId, newer.reference.messageId]);
  await assert.rejects(assistantSelectionContext(db, owner, {action: "assistantContext", groupId: group.id, sessionId: sid, sessionRevision: revision - 1, placeId: "off-shared-place"}, off), {code: "failed-precondition"});
});

test("older clients and pre-3F references keep their behaviour with the flag on", {skip}, async () => {
  const created = await preReferences.create(owner, new Date());
  const sid = created.sessionId;
  const pre = await recommend(sid, ["pre-place-1", "pre-place-2"], {repository: preReferences, historyReferences: false});
  const preMessage = await sessionRef(owner, sid).collection("assistantMessages").doc(pre.reference.messageId).get();
  assert.equal(preMessage.get("recommendationPlaces"), undefined, "written before references existed");
  const group = await groupWithHost(owner);
  let revision = (await sessions.load(owner, sid))?.revision as number;
  // Revision path (older clients) and exact path both accept the current pre-3F reference.
  const viaRevision = await assistantSelectionContext(db, owner, {action: "assistantContext", groupId: group.id, sessionId: sid, sessionRevision: revision, placeId: "pre-place-2"}, on);
  assert.equal(viaRevision.messageId, pre.reference.messageId);
  assert.equal((await assistantSelectionContext(db, owner, exact(group.id, sid, pre.reference, "pre-place-1"), on)).generationId, pre.reference.generationId);
  // Once superseded, the pre-3F message has no stored places and is never reconstructed.
  const next = await recommend(sid, ["pre-place-1", "post-place-1"]);
  await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, pre.reference, "pre-place-1"), on), {code: "failed-precondition"});
  revision = (await sessions.load(owner, sid))?.revision as number;
  const latest = await assistantSelectionContext(db, owner, {action: "assistantContext", groupId: group.id, sessionId: sid, sessionRevision: revision, placeId: "pre-place-1"}, on);
  assert.equal(latest.messageId, next.reference.messageId, "a repeated ID on the revision path still resolves to the current generation");
});

test("deletion, expiry or purge during a historical selection aborts it", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const sid = created.sessionId;
  const older = await recommend(sid, ["race-place-1"]);
  await recommend(sid, ["race-place-2"]);
  const group = await groupWithHost(owner);
  const votes = group.collection("voting").doc("current");
  const ref = sessionRef(owner, sid);
  const during = (change: () => Promise<unknown>) => async (placeId: string) => {
    await change();
    return details()(placeId);
  };

  // Marked for deletion between the initial read and the committing transaction.
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "race-place-1"), during(() => ref.update({deletedAt: Timestamp.now()})), on), {code: "failed-precondition"});
  assert.equal((await votes.get()).exists, false);
  await ref.update({deletedAt: null});
  // Expired meanwhile.
  const expiresAt = (await ref.get()).get("expiresAt");
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "race-place-1"), during(() => ref.update({expiresAt: Timestamp.fromMillis(Date.now() - 1000)})), on), {code: "failed-precondition"});
  assert.equal((await votes.get()).exists, false);
  await ref.update({expiresAt});
  // Transaction-time expiry: a request evaluated after expiry is refused even though stored data is unchanged.
  const pastExpiry = (expiresAt as Timestamp).toMillis() + 1;
  await assert.rejects(readAssistantSelectionContext(db, owner, selection(group.id, sid, older.reference, "race-place-1"), pastExpiry, on), {code: "failed-precondition"});
  // The stored message purged meanwhile.
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "race-place-1"), during(() => ref.collection("assistantMessages").doc(older.reference.messageId).delete()), on), {code: "failed-precondition"});
  assert.equal((await votes.get()).exists, false);

  // Concurrent: a deletion mark racing a selection never leaves both a mark and a selection from a marked session.
  const third = await recommend(sid, ["race-place-3"]);
  const fourth = await recommend(sid, ["race-place-4"]);
  const outcome = await Promise.allSettled([
    selectAssistantRestaurant(db, owner, selection(group.id, sid, third.reference, "race-place-3"), details(), on),
    db.runTransaction(async (tx) => {
      await tx.get(ref);
      tx.update(ref, {deletedAt: Timestamp.now()});
    }),
  ]);
  assert.equal(outcome[1].status, "fulfilled");
  await assert.rejects(assistantSelectionContext(db, owner, exact(group.id, sid, fourth.reference, "race-place-4"), on), {code: "failed-precondition"});
});

test("Halal, confirmation, replacement and voting protections hold for historical selections", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const sid = created.sessionId;
  const older = await recommend(sid, ["halal-place-1", "halal-place-2"]);
  await recommend(sid, ["halal-place-3"]);
  const group = await groupWithHost(owner, true);
  const votes = group.collection("voting").doc("current");
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-1"), details("halal_unknown"), on), {code: "failed-precondition"});
  assert.equal((await votes.get()).exists, false);
  const first = await selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-1"), details("google_listed_halal"), on);
  await votes.update({votes: {[owner]: "yes"}});
  // Replacement requires the current selection id.
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-2", null), details("google_listed_halal"), on), {code: "aborted"});
  // Re-selecting the same place keeps votes.
  const same = await selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-1", first.selectionId), details("google_listed_halal"), on);
  assert.equal(same.unchanged, true);
  assert.deepEqual((await votes.get()).get("votes"), {[owner]: "yes"});
  // A confirmed restaurant is not replaced from history.
  await votes.update({state: "confirmed"});
  const context = await assistantSelectionContext(db, owner, exact(group.id, sid, older.reference, "halal-place-2"), on);
  assert.equal(context.confirmed, true);
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-2", first.selectionId), details("google_listed_halal"), on), {code: "failed-precondition"});
  await votes.update({state: "voting"});
  // Replacing resets votes, as for the latest recommendation.
  const next = await selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-2", first.selectionId), details("officially_verified"), on);
  assert.notEqual(next.selectionId, first.selectionId);
  assert.deepEqual((await votes.get()).get("votes"), {});
  // A group change during validation still aborts.
  await assert.rejects(selectAssistantRestaurant(db, owner, selection(group.id, sid, older.reference, "halal-place-1", next.selectionId), async (id) => {
    await group.update({version: 5});
    return details("google_listed_halal")(id);
  }, on), {code: "failed-precondition"});
  assert.equal((await votes.get()).get("selectionId"), next.selectionId);
});

// ---- rules -------------------------------------------------------------------------

function token(uid: string, project: string): string {
  const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  return `${encode({alg: "none", typ: "JWT"})}.${encode({iss: `https://securetoken.google.com/${project}`, aud: project, sub: uid, user_id: uid, iat: 1, exp: 4102444800, firebase: {sign_in_provider: "custom"}})}.`;
}

async function clientWrites(project: string, uid: string, sessionId: string, messageId: string) {
  const base = `http://${emulator}/v1/projects/${project}/databases/(default)/documents`;
  const headers = {"Authorization": `Bearer ${token(uid, project)}`, "Content-Type": "application/json"};
  const places = {mapValue: {fields: {version: {integerValue: "1"}, generationId: {stringValue: "client-gen-0001"},
    mainPlaceIds: {arrayValue: {values: [{stringValue: "client-place-1"}]}}, alternativePlaceIds: {arrayValue: {}}}}};
  const message = JSON.stringify({fields: {role: {stringValue: "assistant"}, responseKind: {stringValue: "recommendation"},
    recommendationGenerationId: {stringValue: "client-gen-0001"}, recommendationPlaces: places}});
  const reference = JSON.stringify({fields: {lastRecommendation: {mapValue: {fields: {generationId: {stringValue: "client-gen-0001"}}}}}});
  const session = `users/${uid}/assistantSessions/${sessionId}`;
  return {
    createMessage: (await fetch(`${base}/${session}/assistantMessages?documentId=client-msg-${randomUUID()}`, {method: "POST", headers, body: message})).status,
    updateMessage: (await fetch(`${base}/${session}/assistantMessages/${messageId}?updateMask.fieldPaths=recommendationPlaces`, {method: "PATCH", headers, body: message})).status,
    deleteMessage: (await fetch(`${base}/${session}/assistantMessages/${messageId}`, {method: "DELETE", headers})).status,
    updateSession: (await fetch(`${base}/${session}?updateMask.fieldPaths=lastRecommendation`, {method: "PATCH", headers, body: reference})).status,
    readMessage: (await fetch(`${base}/${session}/assistantMessages/${messageId}`, {headers})).status,
    // Control: the same client may still write its own profile document.
    profile: (await fetch(`${base}/users/${uid}?updateMask.fieldPaths=probe`, {method: "PATCH", headers, body: JSON.stringify({fields: {probe: {stringValue: "x"}}})})).status,
  };
}

test("assistantFeature reports the authoritative switch as a boolean only", {skip}, async () => {
  const config = db.collection("systemConfig").doc("groupAssistantSelection");
  const noDetails = async () => null;
  const ask = (uid: string | null = owner, serverEnabled = true) =>
    assistantVotingOperation(db, uid, {action: "assistantFeature"}, serverEnabled, noDetails, on);
  try {
    const groupId = (await groupWithHost(owner)).id; // also enables the switch
    const {sessionId} = await sessions.create(owner, new Date());
    const {reference} = await recommend(sessionId, ["feature-place-1"]);
    assert.deepEqual(await ask(), {enabled: true});
    assert.deepEqual(await ask(guest), {enabled: true}, "a global switch, not membership");
    assert.deepEqual(await ask(owner, false), {enabled: false}, "server switch off");
    for (const value of [
      {schemaVersion: 1, enabled: false, activationId: "provenance-activation-0002"},
      {schemaVersion: 2, enabled: true, activationId: "provenance-activation-0002"},
      {schemaVersion: 1, enabled: true, activationId: "short"},
      {schemaVersion: 1, enabled: "true", activationId: "provenance-activation-0002"},
    ]) {
      await config.set(value);
      assert.deepEqual(await ask(), {enabled: false}, JSON.stringify(value));
    }
    await config.delete();
    assert.deepEqual(await ask(), {enabled: false}, "absent");
    await assert.rejects(ask(null), {code: "unauthenticated"});
    // Display only: a disabled switch still blocks the authoritative checks.
    await assert.rejects(assistantVotingOperation(db, owner, exact(groupId, sessionId, reference, "feature-place-1"), true, noDetails, on), {code: "unavailable"});
    await enableAssistant();
    assert.deepEqual(await ask(), {enabled: true});
    const context = await assistantVotingOperation(db, owner, exact(groupId, sessionId, reference, "feature-place-1"), true, noDetails, on) as Record<string, unknown>;
    assert.equal(context.messageId, reference.messageId);
  } finally {
    await enableAssistant();
  }
});

test("rules: clients cannot create, change or delete Assistant references (both rule files)", {skip}, async () => {
  const created = await sessions.create(owner, new Date());
  const {reference} = await recommend(created.sessionId, ["rules-place-1"]);
  const denied = {createMessage: 403, updateMessage: 403, deleteMessage: 403, updateSession: 403, readMessage: 403, profile: 200};
  assert.deepEqual(await clientWrites(projectId, owner, created.sessionId, reference.messageId), denied, "firestore.group-phase1.rules");
  const stored = await sessionRef(owner, created.sessionId).collection("assistantMessages").doc(reference.messageId).get();
  assert.deepEqual(stored.get("recommendationPlaces.mainPlaceIds"), ["rules-place-1"], "the server-written reference is unchanged");

  // The local candidate ruleset, loaded into its own emulator project.
  // Tests run from the functions directory; the rules files sit beside it.
  const content = readFileSync(join(process.cwd(), "..", "firestore.rules.candidate"), "utf8");
  const put = await fetch(`http://${emulator}/emulator/v1/projects/${candidateRulesProject}:securityRules`, {method: "PUT",
    headers: {"Content-Type": "application/json"}, body: JSON.stringify({rules: {files: [{name: "firestore.rules", content}]}})});
  assert.equal(put.status, 200);
  const candidate = new Firestore({projectId: candidateRulesProject});
  try {
    const messageId = randomUUID();
    await candidate.doc(`users/${owner}/assistantSessions/candidate-session/assistantMessages/${messageId}`).set({role: "assistant", responseKind: "recommendation"});
    assert.deepEqual(await clientWrites(candidateRulesProject, owner, "candidate-session", messageId), denied, "firestore.rules.candidate");
  } finally {
    await candidate.recursiveDelete(candidate.collection("users"));
    await candidate.terminate();
  }
});
