/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {after, before, test} from "node:test";
import {CollectionReference, Firestore, Timestamp} from "firebase-admin/firestore";
import {legacyTurnCount} from "../src/assistant/history-pages.js";
import {FirestoreAssistantSessionRepository} from "../src/assistant/session-repository.js";

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const skip = !emulator;
const owner = `history-page-test-${process.pid}`;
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
  await db.terminate();
});

// Relative to the real clock: commits are checked against server time.
const base = Math.floor(Date.now() / 1000) * 1000 - 10 * 86_400_000;
const sessionRef = (sessionId: string) => db.collection("users").doc(owner).collection("assistantSessions").doc(sessionId);
const messages = (sessionId: string): CollectionReference => sessionRef(sessionId).collection("assistantMessages");

/** Appends turns through the production commit path. */
async function commitTurns(sessionId: string, count: number, startMs: number): Promise<void> {
  for (let i = 0; i < count; i++) {
    const current = await repository.load(owner, sessionId);
    assert.ok(current, "session exists");
    await repository.commit(owner, sessionId, {
      expectedRevision: current.revision, state: current.state, lastRecommendation: null,
      userMessage: `user ${current.revision + 1}`, assistantMessage: `assistant ${current.revision + 1}`,
      responseKind: "clarification", now: new Date(startMs + i * 1000),
    });
  }
}

async function sequencedSession(count: number): Promise<string> {
  const session = await repository.create(owner, new Date(base));
  await commitTurns(session.sessionId, count, base + 1000);
  return session.sessionId;
}

/** Writes a session in the pre-sequencing format, as the deployed backend does today. */
async function legacySession(pairs: number, startMs = base): Promise<string> {
  const session = await repository.create(owner, new Date(base));
  const batch = db.batch();
  for (let i = 1; i <= pairs; i++) {
    const createdAt = Timestamp.fromMillis(startMs + i * 1000);
    // Assistant ids sort first, so a timestamp tie would return them before the user message.
    batch.create(messages(session.sessionId).doc(`a-legacy-${i}`), {role: "assistant", text: `assistant ${i}`, responseKind: "clarification", order: 1, createdAt, expiresAt: Timestamp.fromMillis(base + 9e9)});
    batch.create(messages(session.sessionId).doc(`z-legacy-${i}`), {role: "user", text: `user ${i}`, order: 0, createdAt, expiresAt: Timestamp.fromMillis(base + 9e9)});
  }
  batch.update(sessionRef(session.sessionId), {revision: pairs});
  await batch.commit();
  return session.sessionId;
}

async function sessionData(sessionId: string): Promise<Record<string, unknown>> {
  const data = (await sessionRef(sessionId).get()).data();
  assert.ok(data, "session exists");
  return data;
}

async function boundaryOf(sessionId: string): Promise<number> {
  const data = await sessionData(sessionId);
  return legacyTurnCount(data.revision, data.messageSequenceStartRevision);
}

const texts = (page: {turns: Array<{messages: Array<{text: string}>}>}) => page.turns.flatMap((turn) => turn.messages.map((message) => message.text));

test("emulator: sequenced turns page newest-first with no duplicates or gaps", {skip}, async () => {
  const sessionId = await sequencedSession(25);
  assert.equal(await boundaryOf(sessionId), 0);
  const pages = [await repository.loadTurnRange(owner, sessionId, 16, 25), await repository.loadTurnRange(owner, sessionId, 6, 15), await repository.loadTurnRange(owner, sessionId, 1, 5)];
  assert.ok(pages.every((page) => page.complete && page.issues.length === 0));
  assert.deepEqual(pages.map((page) => page.turns.length), [10, 10, 5]);
  const all = pages.reverse().flatMap((page) => page.turns);
  assert.deepEqual(all.map((turn) => turn.turn), Array.from({length: 25}, (_, i) => i + 1));
  assert.deepEqual(all.flatMap((turn) => turn.messages.map((message) => message.role)), Array.from({length: 25}, () => ["user", "assistant"]).flat());
  assert.equal(new Set(all.flatMap((turn) => turn.messages.map((message) => message.messageId))).size, 50);
  assert.deepEqual(texts({turns: all}).slice(0, 4), ["user 1", "assistant 1", "user 2", "assistant 2"]);
});

test("emulator: a missing message stops the page at the newest broken turn", {skip}, async () => {
  const sessionId = await sequencedSession(12);
  const victim = await messages(sessionId).where("turnRevision", "==", 8).where("turnPart", "==", 1).get();
  await victim.docs[0].ref.delete();
  const page = await repository.loadTurnRange(owner, sessionId, 3, 12);
  assert.equal(page.complete, false);
  assert.deepEqual(page.turns.map((turn) => turn.turn), [9, 10, 11, 12]);
  assert.deepEqual(page.issues, [{reason: "missing_message", turn: 8}]);
});

test("emulator: duplicate parts, wrong roles and malformed metadata are reported", {skip}, async () => {
  const sessionId = await sequencedSession(6);
  const turn = async (revision: number, part: number) => (await messages(sessionId).where("turnRevision", "==", revision).where("turnPart", "==", part).get()).docs[0];

  await messages(sessionId).doc("duplicate-part").create({...(await turn(5, 1)).data()});
  const duplicate = await repository.loadTurnRange(owner, sessionId, 4, 6);
  assert.deepEqual(duplicate.turns.map((t) => t.turn), [6]);
  assert.ok(duplicate.issues.some((issue) => issue.reason === "duplicate_part" && issue.turn === 5));
  await messages(sessionId).doc("duplicate-part").delete();

  await (await turn(4, 0)).ref.update({role: "assistant"});
  const wrongRole = await repository.loadTurnRange(owner, sessionId, 1, 6);
  assert.deepEqual(wrongRole.turns.map((t) => t.turn), [5, 6]);
  assert.deepEqual(wrongRole.issues.map((issue) => [issue.reason, issue.turn]), [["wrong_role", 4]]);

  // A string turn number is excluded by the numeric range query and surfaces as a missing message.
  await (await turn(2, 1)).ref.update({turnRevision: "2"});
  const excluded = await repository.loadTurnRange(owner, sessionId, 1, 3);
  assert.deepEqual(excluded.turns.map((t) => t.turn), [3]);
  assert.deepEqual(excluded.issues, [{reason: "missing_message", turn: 2}]);

  await (await turn(3, 0)).ref.update({turnPart: "0"});
  const badPart = await repository.loadTurnRange(owner, sessionId, 3, 3);
  assert.deepEqual(badPart.turns, []);
  assert.equal(badPart.issues[0].reason, "malformed_metadata");

  await (await turn(6, 0)).ref.update({turnRevision: 5.5});
  const fractional = await repository.loadTurnRange(owner, sessionId, 6, 6);
  assert.equal(fractional.complete, false);
  assert.deepEqual(fractional.issues, [{reason: "missing_message", turn: 6}]);
  const spanning = await repository.loadTurnRange(owner, sessionId, 5, 6);
  assert.deepEqual(spanning.turns, []);
  assert.ok(spanning.issues.some((issue) => issue.reason === "malformed_turn_number"));
});

test("emulator: legacy-only sessions recover pairs by timestamp group and order marker", {skip}, async () => {
  const sessionId = await legacySession(3);
  const legacyTurns = await boundaryOf(sessionId);
  assert.equal(legacyTurns, 3);
  const page = await repository.loadLegacySegment(owner, sessionId, legacyTurns);
  assert.equal(page.complete, true);
  assert.deepEqual(page.turns.map((turn) => [turn.turn, turn.source]), [[1, "legacy_timestamp"], [2, "legacy_timestamp"], [3, "legacy_timestamp"]]);
  assert.deepEqual(texts(page), ["user 1", "assistant 1", "user 2", "assistant 2", "user 3", "assistant 3"]);
});

test("emulator: legacy timestamp ties and incomplete pairs are rejected", {skip}, async () => {
  const tied = await legacySession(2);
  await messages(tied).doc("a-legacy-2").update({createdAt: Timestamp.fromMillis(base + 1000)});
  await messages(tied).doc("z-legacy-2").update({createdAt: Timestamp.fromMillis(base + 1000)});
  const ambiguous = await repository.loadLegacySegment(owner, tied, 2);
  assert.deepEqual(ambiguous.turns, []);
  assert.deepEqual([...new Set(ambiguous.issues.map((issue) => issue.reason))], ["ambiguous_timestamp_group"]);

  const broken = await legacySession(3);
  await messages(broken).doc("a-legacy-2").delete();
  const incomplete = await repository.loadLegacySegment(owner, broken, 3);
  assert.deepEqual(incomplete.turns, []);
  assert.ok(incomplete.issues.some((issue) => issue.reason === "incomplete_legacy_pair"));

  // A missing createdAt excludes the document from the ordered query: reported as missing.
  const noTimestamp = await legacySession(2);
  await messages(noTimestamp).doc("z-legacy-1").update({createdAt: null});
  const excluded = await repository.loadLegacySegment(owner, noTimestamp, 2);
  assert.deepEqual(excluded.turns, []);
  assert.equal(excluded.complete, false);

  const over = await repository.loadLegacySegment(owner, broken, 51);
  assert.deepEqual(over, {turns: [], complete: false, issues: [{reason: "legacy_limit_exceeded"}]});
});

test("emulator: mixed sessions split cleanly at the sequencing boundary", {skip}, async () => {
  const sessionId = await legacySession(2);
  await commitTurns(sessionId, 3, base + 60_000);
  const data = await sessionData(sessionId);
  assert.equal(data.messageSequenceStartRevision, 3);
  assert.equal(data.revision, 5);
  const legacyTurns = await boundaryOf(sessionId);
  assert.equal(legacyTurns, 2);

  const newest = await repository.loadTurnRange(owner, sessionId, legacyTurns + 1, 5);
  assert.equal(newest.complete, true);
  assert.deepEqual(newest.turns.map((turn) => turn.turn), [3, 4, 5]);
  const legacy = await repository.loadLegacySegment(owner, sessionId, legacyTurns);
  assert.equal(legacy.complete, true);
  assert.deepEqual([...texts(legacy), ...texts(newest)], ["user 1", "assistant 1", "user 2", "assistant 2", "user 3", "assistant 3", "user 4", "assistant 4", "user 5", "assistant 5"]);
});

test("emulator: the timestamp invariant between legacy and sequenced messages is checked, not assumed", {skip}, async () => {
  // Simulated clock skew: sequenced turns stamped earlier than the legacy pairs.
  const skewed = await legacySession(2, base + 600_000);
  await commitTurns(skewed, 1, base + 1000);
  const page = await repository.loadLegacySegment(owner, skewed, await boundaryOf(skewed));
  assert.deepEqual(page.turns, []);
  assert.ok(page.issues.some((issue) => issue.reason === "numbered_message_in_legacy_window"));

  // An unsequenced message written after the boundary (e.g. by an old backend revision).
  const stray = await legacySession(1);
  await messages(stray).doc("stray").create({role: "user", text: "stray", order: 0, createdAt: Timestamp.fromMillis(base + 5000)});
  const strayPage = await repository.loadLegacySegment(owner, stray, 1);
  assert.deepEqual(strayPage.issues, [{reason: "unexpected_legacy_message", messageId: "stray"}]);
});

test("emulator: history reads stay inside the requested user's session", {skip}, async () => {
  const sessionId = await sequencedSession(2);
  const other = await repository.loadTurnRange("someone-else", sessionId, 1, 2);
  assert.deepEqual(other, {turns: [], complete: false, issues: [{reason: "missing_message", turn: 2}]});
  await db.recursiveDelete(db.collection("users").doc("someone-else"));
});
