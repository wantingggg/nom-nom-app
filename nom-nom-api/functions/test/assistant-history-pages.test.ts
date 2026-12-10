/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Timestamp} from "firebase-admin/firestore";
import {
  InvalidHistoryRangeError,
  legacyTurnCount,
  olderCursorAfter,
  planHistoryPage,
  RawHistoryDoc,
  validateLegacySegment,
  validateTurnPage,
} from "../src/assistant/history-pages.js";
import {validateAssistantTurnRequest} from "../src/assistant/orchestrator.js";

const at = (turn: number) => Timestamp.fromMillis(1_700_000_000_000 + turn * 1000);
function sequenced(turn: number, part: 0 | 1, extra: Record<string, unknown> = {}): RawHistoryDoc {
  return {id: `t${turn}p${part}`, data: {role: part === 0 ? "user" : "assistant", text: `m${turn}.${part}`, turnRevision: turn, turnPart: part, order: part, createdAt: at(turn), ...extra}};
}
function turns(from: number, to: number): RawHistoryDoc[] {
  const docs: RawHistoryDoc[] = [];
  for (let turn = to; turn >= from; turn--) docs.push(sequenced(turn, 1), sequenced(turn, 0));
  return docs;
}
function legacy(position: number, order: 0 | 1, extra: Record<string, unknown> = {}): RawHistoryDoc {
  // Assistant documents get lexically smaller ids so a tie would list them first.
  return {id: `${order === 1 ? "a" : "z"}legacy${position}`, data: {role: order === 0 ? "user" : "assistant", text: `l${position}.${order}`, order, createdAt: at(position), ...extra}};
}
function legacyPairs(count: number): RawHistoryDoc[] {
  return Array.from({length: count}, (_, i) => [legacy(i + 1, 1), legacy(i + 1, 0)]).flat();
}
const reasons = (result: {issues: Array<{reason: string}>}) => result.issues.map((issue) => issue.reason);

test("a complete sequenced page is returned in ascending turn and part order", () => {
  const result = validateTurnPage(turns(16, 25), 16, 25);
  assert.equal(result.complete, true);
  assert.deepEqual(result.issues, []);
  assert.deepEqual(result.turns.map((t) => t.turn), [16, 17, 18, 19, 20, 21, 22, 23, 24, 25]);
  assert.ok(result.turns.every((t) => t.user.data.role === "user" && t.assistant.data.role === "assistant" && t.source === "sequenced"));
});

test("a missing message stops the page at the newest broken turn without leaving a gap", () => {
  const docs = turns(16, 25).filter((doc) => doc.id !== "t20p1");
  const result = validateTurnPage(docs, 16, 25);
  assert.equal(result.complete, false);
  assert.deepEqual(result.turns.map((t) => t.turn), [21, 22, 23, 24, 25]);
  assert.deepEqual(result.issues, [{reason: "missing_message", turn: 20}]);
});

test("the newest turn being broken returns no turns", () => {
  const result = validateTurnPage(turns(1, 3).filter((doc) => doc.id !== "t3p0"), 1, 3);
  assert.deepEqual(result.turns, []);
  assert.deepEqual(reasons(result), ["missing_message"]);
});

test("duplicate turn parts are rejected", () => {
  const docs = [...turns(1, 5), {...sequenced(4, 1), id: "dup"}];
  const result = validateTurnPage(docs, 1, 5);
  assert.deepEqual(result.turns.map((t) => t.turn), [5]);
  assert.deepEqual(result.issues, [{reason: "duplicate_part", turn: 4, messageId: "dup"}]);
});

test("query overflow distrusts the lowest returned turn and everything older", () => {
  const docs = [...turns(2, 5), {...sequenced(3, 0), id: "dup"}].sort((l, r) => (r.data.turnRevision as number) - (l.data.turnRevision as number));
  const result = validateTurnPage(docs.slice(0, 9), 1, 5, docs[8].data.turnRevision as number);
  assert.equal(result.complete, false);
  assert.equal(result.issues[0].reason, "page_overflow");
  assert.ok(result.turns.every((t) => t.turn > 3));
  assert.ok(result.turns.length <= 2);
});

test("wrong roles are rejected for both parts", () => {
  assert.deepEqual(reasons(validateTurnPage([sequenced(1, 0, {role: "assistant"}), sequenced(1, 1)], 1, 1)), ["wrong_role"]);
  assert.deepEqual(reasons(validateTurnPage([sequenced(1, 0), sequenced(1, 1, {role: "system"})], 1, 1)), ["wrong_role"]);
});

test("malformed metadata is reported, not repaired", () => {
  const cases: Array<[RawHistoryDoc[], string]> = [
    [[sequenced(1, 0, {turnPart: "0"}), sequenced(1, 1)], "malformed_metadata"],
    [[sequenced(1, 0, {text: 5}), sequenced(1, 1)], "malformed_metadata"],
    [[sequenced(1, 0, {createdAt: "2024-01-01"}), sequenced(1, 1)], "malformed_metadata"],
    [[sequenced(1, 0, {order: 1}), sequenced(1, 1)], "malformed_metadata"],
    [[sequenced(1, 0), sequenced(1, 1, {createdAt: at(9)})], "malformed_metadata"],
  ];
  for (const [docs, reason] of cases) {
    const result = validateTurnPage(docs, 1, 1);
    assert.deepEqual(result.turns, []);
    assert.ok(reasons(result).includes(reason), JSON.stringify(result.issues));
  }
});

test("fractional or out-of-range turn numbers distrust that turn and older", () => {
  const fractional = validateTurnPage([...turns(1, 5), {...sequenced(3, 0), id: "frac", data: {...sequenced(3, 0).data, turnRevision: 3.5}}], 1, 5);
  assert.deepEqual(fractional.turns.map((t) => t.turn), [4, 5]);
  assert.equal(fractional.issues[0].reason, "malformed_turn_number");
  const outside = validateTurnPage([...turns(1, 2), sequenced(9, 0)], 1, 2);
  assert.deepEqual(outside.turns, []);
  assert.equal(outside.complete, false);
});

test("documents excluded from the range query surface as missing turns", () => {
  // A part whose turnRevision is a string is never returned by the numeric range query.
  const result = validateTurnPage(turns(1, 3).filter((doc) => doc.id !== "t2p0"), 1, 3);
  assert.deepEqual(result.turns.map((t) => t.turn), [3]);
  assert.deepEqual(result.issues, [{reason: "missing_message", turn: 2}]);
});

test("turn ranges are bounded and validated", () => {
  for (const [from, to] of [[0, 1], [2, 1], [1, 51], [1.5, 2], [1, Number.NaN]]) {
    assert.throws(() => validateTurnPage([], from, to), InvalidHistoryRangeError);
  }
});

test("legacy pairs are grouped by timestamp and ordered by marker, not by query order", () => {
  const result = validateLegacySegment(legacyPairs(3), 3);
  assert.equal(result.complete, true);
  assert.deepEqual(result.turns.map((t) => [t.turn, t.source, t.user.id, t.assistant.id]), [
    [1, "legacy_timestamp", "zlegacy1", "alegacy1"],
    [2, "legacy_timestamp", "zlegacy2", "alegacy2"],
    [3, "legacy_timestamp", "zlegacy3", "alegacy3"],
  ]);
});

test("legacy segments are all-or-nothing when a pair is incomplete", () => {
  const docs = legacyPairs(3).filter((doc) => doc.id !== "alegacy2");
  const missing = validateLegacySegment(docs, 3);
  assert.deepEqual(missing.turns, []);
  assert.ok(reasons(missing).includes("missing_message"));
  assert.ok(reasons(missing).includes("incomplete_legacy_pair"));
});

test("legacy timestamp ties are ambiguous and never paired", () => {
  const tied = [legacy(1, 0), legacy(1, 1), {...legacy(2, 0), data: {...legacy(2, 0).data, createdAt: at(1)}}, {...legacy(2, 1), data: {...legacy(2, 1).data, createdAt: at(1)}}];
  const result = validateLegacySegment(tied, 2);
  assert.deepEqual(result.turns, []);
  assert.deepEqual([...new Set(reasons(result))], ["ambiguous_timestamp_group"]);
});

test("legacy groups with wrong roles, wrong markers or bad text are rejected", () => {
  assert.deepEqual([...new Set(reasons(validateLegacySegment([legacy(1, 0, {role: "assistant"}), legacy(1, 1)], 1)))], ["wrong_role"]);
  assert.deepEqual([...new Set(reasons(validateLegacySegment([legacy(1, 0, {order: 1}), legacy(1, 1)], 1)))], ["malformed_metadata"]);
  assert.deepEqual([...new Set(reasons(validateLegacySegment([legacy(1, 0, {order: undefined}), legacy(1, 1)], 1)))], ["malformed_metadata"]);
  assert.deepEqual(reasons(validateLegacySegment([legacy(1, 0, {text: null}), legacy(1, 1)], 1)), ["malformed_metadata"]);
});

test("sequenced messages inside the legacy window are reported rather than assumed away", () => {
  const docs = [legacy(1, 0), sequenced(2, 0), legacy(1, 1), sequenced(2, 1)];
  const result = validateLegacySegment(docs, 1);
  assert.deepEqual(result.turns, []);
  assert.ok(reasons(result).includes("numbered_message_in_legacy_window"));
});

test("an unsequenced document after the legacy window is reported", () => {
  const result = validateLegacySegment([...legacyPairs(1), legacy(5, 0)], 1);
  assert.deepEqual(result.turns, []);
  assert.deepEqual(result.issues, [{reason: "unexpected_legacy_message", messageId: "zlegacy5"}]);
  assert.equal(validateLegacySegment([...legacyPairs(1), sequenced(2, 0)], 1).complete, true);
});

test("legacy segments over the safety limit are reported, not truncated", () => {
  const result = validateLegacySegment(legacyPairs(51), 51);
  assert.deepEqual(result, {turns: [], complete: false, issues: [{reason: "legacy_limit_exceeded"}]});
  assert.equal(validateLegacySegment(legacyPairs(50), 50).complete, true);
  assert.deepEqual(validateLegacySegment([], 0), {turns: [], complete: true, issues: []});
});

test("legacy turn count comes from the session boundary and rejects invalid boundaries", () => {
  assert.equal(legacyTurnCount(3, undefined), 3);
  assert.equal(legacyTurnCount(5, 3), 2);
  assert.equal(legacyTurnCount(5, 1), 0);
  for (const [revision, boundary] of [[5, 0], [5, 6], [5, 2.5], [-1, undefined], ["5", undefined]]) {
    assert.throws(() => legacyTurnCount(revision, boundary), InvalidHistoryRangeError);
  }
});

test("page planning walks numbered turns newest-first and ends at turn 1", () => {
  const first = planHistoryPage(25, 1);
  assert.deepEqual(first, {kind: "sequenced", fromTurn: 16, toTurn: 25});
  assert.equal(olderCursorAfter(first, {complete: true}), 16);
  const second = planHistoryPage(25, 1, 16);
  assert.deepEqual(second, {kind: "sequenced", fromTurn: 6, toTurn: 15});
  const last = planHistoryPage(25, 1, 6);
  assert.deepEqual(last, {kind: "sequenced", fromTurn: 1, toTurn: 5});
  assert.equal(olderCursorAfter(last, {complete: true}), null);
  assert.equal(olderCursorAfter(first, {complete: false}), null);
  assert.deepEqual(planHistoryPage(25, 1, 26), first);
  assert.deepEqual(planHistoryPage(0, undefined), {kind: "empty"});
});

test("page planning never mixes legacy and numbered turns", () => {
  const newest = planHistoryPage(12, 8);
  assert.deepEqual(newest, {kind: "sequenced", fromTurn: 8, toTurn: 12});
  assert.equal(olderCursorAfter(newest, {complete: true}), 8);
  const legacy = planHistoryPage(12, 8, 8);
  assert.deepEqual(legacy, {kind: "legacy", legacyTurns: 7});
  assert.equal(olderCursorAfter(legacy, {complete: true}), null);
  assert.deepEqual(planHistoryPage(3, undefined), {kind: "legacy", legacyTurns: 3});
});

test("page planning rejects cursors the server could not have issued", () => {
  assert.deepEqual(planHistoryPage(12, 8, 5), {kind: "invalid_cursor"});
  assert.deepEqual(planHistoryPage(12, 8, 14), {kind: "invalid_cursor"});
  assert.deepEqual(planHistoryPage(12, 8, 1), {kind: "invalid_cursor"});
  assert.deepEqual(planHistoryPage(12, 8, 2.5), {kind: "invalid_cursor"});
  assert.deepEqual(planHistoryPage(3, undefined, 3), {kind: "invalid_cursor"});
  assert.deepEqual(planHistoryPage(5, 9), {kind: "invalid_boundary"});
  assert.deepEqual(planHistoryPage(5, "1"), {kind: "invalid_boundary"});
});

test("load_messages_page requests are strictly validated", () => {
  const sessionId = "00000000-0000-4000-8000-000000000001";
  assert.deepEqual(validateAssistantTurnRequest({action: "load_messages_page", sessionId}), {action: "load_messages_page", sessionId});
  assert.deepEqual(validateAssistantTurnRequest({action: "load_messages_page", sessionId, beforeTurn: 16}), {action: "load_messages_page", sessionId, beforeTurn: 16});
  for (const beforeTurn of [0, 1, -3, 2.5, "16", null, Number.MAX_SAFE_INTEGER + 1, Number.NaN]) {
    assert.throws(() => validateAssistantTurnRequest({action: "load_messages_page", sessionId, beforeTurn}), /Invalid history cursor/);
  }
  assert.throws(() => validateAssistantTurnRequest({action: "load_messages_page", sessionId, beforeTurn: 5, uid: "other"}), /unsupported fields/);
  assert.throws(() => validateAssistantTurnRequest({action: "load_messages_page", sessionId: "../other"}), /sessionId is invalid/);
  assert.throws(() => validateAssistantTurnRequest({action: "load_messages_page"}), /sessionId is invalid/);
  // Unpaged clients are unaffected, and paging fields are not accepted on resume_chat.
  assert.deepEqual(validateAssistantTurnRequest({action: "resume_chat", sessionId}), {action: "resume_chat", sessionId});
  assert.throws(() => validateAssistantTurnRequest({action: "resume_chat", sessionId, beforeTurn: 5}), /unsupported fields/);
});
