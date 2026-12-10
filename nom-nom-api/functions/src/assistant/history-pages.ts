/* eslint-disable require-jsdoc, valid-jsdoc, max-len */
import {Timestamp} from "firebase-admin/firestore";

/**
 * Page-level validation for Assistant message history.
 *
 * Sequenced turns (written with turnRevision/turnPart) are validated per
 * requested turn range. Legacy turns (written before the sequencing boundary,
 * with a shared createdAt and an order marker) are validated as one bounded
 * segment.
 *
 * Limitations, by design:
 * - A page check proves only that the requested turns are well formed. It is
 *   not proof that the whole conversation is intact.
 * - Documents whose turnRevision is missing or not a number are never returned
 *   by a range query. They are noticed only indirectly, when the turn they
 *   belonged to comes back incomplete.
 * - Orphan documents outside the queried range or legacy window are not seen.
 * - Legacy order is recovered from timestamps. It is not independently
 *   verified commit order.
 */

export const MAX_TURNS_PER_PAGE = 50;
/** Legacy segments above 50 turns (100 messages) are reported, never truncated. */
export const MAX_LEGACY_TURNS = 50;

export interface RawHistoryDoc {
  id: string;
  data: Record<string, unknown>;
}

export type HistoryIssueReason =
  | "missing_message"
  | "duplicate_part"
  | "wrong_role"
  | "malformed_metadata"
  | "malformed_turn_number"
  | "page_overflow"
  | "numbered_message_in_legacy_window"
  | "unexpected_legacy_message"
  | "incomplete_legacy_pair"
  | "ambiguous_timestamp_group"
  | "legacy_limit_exceeded";

export interface HistoryIssue {
  reason: HistoryIssueReason;
  turn?: number;
  messageId?: string;
}

export interface ValidatedTurn {
  turn: number;
  /** "legacy_timestamp" turns are positioned by recovered timestamp order. */
  source: "sequenced" | "legacy_timestamp";
  user: RawHistoryDoc;
  assistant: RawHistoryDoc;
}

export interface HistoryValidation {
  /** Ascending by turn. */
  turns: ValidatedTurn[];
  /** True only when every requested turn was returned and validated. */
  complete: boolean;
  issues: HistoryIssue[];
}

export class InvalidHistoryRangeError extends Error {}

export function assertTurnRange(fromTurn: number, toTurn: number): void {
  if (!Number.isSafeInteger(fromTurn) || !Number.isSafeInteger(toTurn) ||
      fromTurn < 1 || toTurn < fromTurn || toTurn - fromTurn + 1 > MAX_TURNS_PER_PAGE) {
    throw new InvalidHistoryRangeError("Invalid history turn range.");
  }
}

/** Number of legacy turns implied by the session document. Throws when the boundary is invalid. */
export function legacyTurnCount(revision: unknown, messageSequenceStartRevision: unknown): number {
  if (!Number.isSafeInteger(revision) || (revision as number) < 0) {
    throw new InvalidHistoryRangeError("Stored session revision is invalid.");
  }
  if (messageSequenceStartRevision === undefined) return revision as number;
  const boundary = messageSequenceStartRevision as number;
  if (!Number.isSafeInteger(boundary) || boundary < 1 || boundary > (revision as number)) {
    throw new InvalidHistoryRangeError("Stored message ordering boundary is invalid.");
  }
  return boundary - 1;
}

function hasText(data: Record<string, unknown>): boolean {
  return typeof data.text === "string";
}

function sameInstant(left: unknown, right: unknown): boolean {
  return left instanceof Timestamp && right instanceof Timestamp &&
    left.seconds === right.seconds && left.nanoseconds === right.nanoseconds;
}

function validateSequencedTurn(turn: number, docs: RawHistoryDoc[]): {issues: HistoryIssue[]} | {issues: []; user: RawHistoryDoc; assistant: RawHistoryDoc} {
  const issues: HistoryIssue[] = [];
  const parts: Array<RawHistoryDoc | undefined> = [undefined, undefined];
  for (const doc of docs) {
    const part = doc.data.turnPart;
    if (part !== 0 && part !== 1) {
      issues.push({reason: "malformed_metadata", turn, messageId: doc.id});
      continue;
    }
    if (parts[part]) {
      issues.push({reason: "duplicate_part", turn, messageId: doc.id});
      continue;
    }
    parts[part] = doc;
    if (doc.data.role !== (part === 0 ? "user" : "assistant")) {
      issues.push({reason: "wrong_role", turn, messageId: doc.id});
    } else if (!hasText(doc.data) || !(doc.data.createdAt instanceof Timestamp) || doc.data.order !== part) {
      issues.push({reason: "malformed_metadata", turn, messageId: doc.id});
    }
  }
  const [user, assistant] = parts;
  if (!user || !assistant) issues.push({reason: "missing_message", turn});
  else if (issues.length === 0 && !sameInstant(user.data.createdAt, assistant.data.createdAt)) {
    issues.push({reason: "malformed_metadata", turn, messageId: assistant.id});
  }
  return issues.length || !user || !assistant ? {issues} : {issues: [], user, assistant};
}

/**
 * Validates the documents returned for turns [fromTurn, toTurn].
 *
 * Returns the newest contiguous run of valid turns. Validation stops at the
 * newest broken turn, so a caller never shows history with a gap in it.
 * `overflowTurn` is the lowest turnRevision returned when the query hit its
 * limit: that turn and everything older may be only partly observed.
 */
export function validateTurnPage(docs: RawHistoryDoc[], fromTurn: number, toTurn: number, overflowTurn?: number): HistoryValidation {
  assertTurnRange(fromTurn, toTurn);
  const issues: HistoryIssue[] = [];
  const buckets = new Map<number, RawHistoryDoc[]>();
  // Turns at or below this value cannot be trusted on this page.
  let untrustedFrom = fromTurn - 1;
  const distrust = (turn: number) => {
    untrustedFrom = Math.max(untrustedFrom, Math.min(turn, toTurn));
  };
  if (overflowTurn !== undefined) {
    const turn = Number.isFinite(overflowTurn) ? Math.floor(overflowTurn) : toTurn;
    issues.push({reason: "page_overflow", turn});
    distrust(turn);
  }
  for (const doc of docs) {
    const value = doc.data.turnRevision;
    if (typeof value !== "number" || !Number.isSafeInteger(value) || value < fromTurn || value > toTurn) {
      const turn = typeof value === "number" && Number.isFinite(value) ? Math.floor(value) : toTurn;
      issues.push({reason: "malformed_turn_number", ...(Number.isSafeInteger(turn) ? {turn} : {}), messageId: doc.id});
      distrust(turn);
      continue;
    }
    const bucket = buckets.get(value) ?? [];
    bucket.push(doc);
    buckets.set(value, bucket);
  }
  const turns: ValidatedTurn[] = [];
  for (let turn = toTurn; turn > untrustedFrom; turn--) {
    const checked = validateSequencedTurn(turn, buckets.get(turn) ?? []);
    if (!("user" in checked)) {
      issues.push(...checked.issues);
      break;
    }
    turns.unshift({turn, source: "sequenced", user: checked.user, assistant: checked.assistant});
  }
  return {turns, complete: issues.length === 0 && turns.length === toTurn - fromTurn + 1, issues};
}

/**
 * Validates a legacy segment read as the oldest `2 * legacyTurns + 1`
 * documents by createdAt ascending.
 *
 * It does not assume that legacy documents sort before sequenced ones: any
 * sequenced document inside the window is reported. Pairs are grouped by
 * identical timestamps and accepted only when each group holds exactly one
 * user message (order 0) and one Assistant message (order 1). The result is
 * all-or-nothing, because a single missing group would shift every position.
 */
export function validateLegacySegment(docs: RawHistoryDoc[], legacyTurns: number): HistoryValidation {
  if (!Number.isSafeInteger(legacyTurns) || legacyTurns < 0) {
    throw new InvalidHistoryRangeError("Invalid legacy turn count.");
  }
  if (legacyTurns > MAX_LEGACY_TURNS) {
    return {turns: [], complete: false, issues: [{reason: "legacy_limit_exceeded"}]};
  }
  const expected = legacyTurns * 2;
  const issues: HistoryIssue[] = [];
  const window = docs.slice(0, expected);
  const sentinel = docs[expected];
  if (window.length < expected) issues.push({reason: "missing_message"});
  if (sentinel && !("turnRevision" in sentinel.data)) {
    issues.push({reason: "unexpected_legacy_message", messageId: sentinel.id});
  }
  const groups = new Map<string, {at: Timestamp; docs: RawHistoryDoc[]}>();
  for (const doc of window) {
    if ("turnRevision" in doc.data || "turnPart" in doc.data) {
      issues.push({reason: "numbered_message_in_legacy_window", messageId: doc.id});
      continue;
    }
    const createdAt = doc.data.createdAt;
    if (!(createdAt instanceof Timestamp)) {
      issues.push({reason: "malformed_metadata", messageId: doc.id});
      continue;
    }
    const key = `${createdAt.seconds}:${createdAt.nanoseconds}`;
    const group = groups.get(key) ?? {at: createdAt, docs: []};
    group.docs.push(doc);
    groups.set(key, group);
  }
  const ordered = [...groups.values()].sort((left, right) =>
    left.at.seconds - right.at.seconds || left.at.nanoseconds - right.at.nanoseconds).map((group) => group.docs);
  const turns: ValidatedTurn[] = [];
  for (const group of ordered) {
    if (group.length === 1) {
      issues.push({reason: "incomplete_legacy_pair", messageId: group[0].id});
      continue;
    }
    if (group.length > 2) {
      issues.push(...group.map((doc) => ({reason: "ambiguous_timestamp_group" as const, messageId: doc.id})));
      continue;
    }
    const user = group.find((doc) => doc.data.order === 0);
    const assistant = group.find((doc) => doc.data.order === 1);
    if (!user || !assistant) {
      issues.push(...group.map((doc) => ({reason: "malformed_metadata" as const, messageId: doc.id})));
      continue;
    }
    if (user.data.role !== "user" || assistant.data.role !== "assistant") {
      issues.push(...group.map((doc) => ({reason: "wrong_role" as const, messageId: doc.id})));
      continue;
    }
    if (!hasText(user.data) || !hasText(assistant.data)) {
      issues.push(...group.filter((doc) => !hasText(doc.data)).map((doc) => ({reason: "malformed_metadata" as const, messageId: doc.id})));
      continue;
    }
    turns.push({turn: turns.length + 1, source: "legacy_timestamp", user, assistant});
  }
  if (issues.length) return {turns: [], complete: false, issues};
  return {turns, complete: turns.length === legacyTurns, issues};
}

export const DEFAULT_PAGE_TURNS = 10;

export type HistoryPagePlan =
  | {kind: "empty"}
  | {kind: "sequenced"; fromTurn: number; toTurn: number}
  | {kind: "legacy"; legacyTurns: number}
  | {kind: "invalid_boundary"}
  | {kind: "invalid_cursor"};

/**
 * Decides which turns a message page covers, from the authorised session's
 * revision and sequencing boundary. `beforeTurn` is the exclusive upper bound
 * returned as the previous page's cursor; omit it for the newest page.
 *
 * Sequenced pages never cross into legacy turns: the legacy segment is always
 * served whole, as the final page. A cursor that the server could not have
 * issued for this session is rejected.
 */
export function planHistoryPage(revision: number, messageSequenceStartRevision: unknown, beforeTurn?: number, pageTurns = DEFAULT_PAGE_TURNS): HistoryPagePlan {
  if (!Number.isSafeInteger(pageTurns) || pageTurns < 1 || pageTurns > MAX_TURNS_PER_PAGE) {
    throw new InvalidHistoryRangeError("Invalid page size.");
  }
  let legacyTurns: number;
  try {
    legacyTurns = legacyTurnCount(revision, messageSequenceStartRevision);
  } catch (_) {
    return {kind: "invalid_boundary"};
  }
  if (beforeTurn !== undefined &&
      (!Number.isSafeInteger(beforeTurn) || beforeTurn < 2 || beforeTurn > revision + 1)) {
    return {kind: "invalid_cursor"};
  }
  const upper = (beforeTurn ?? revision + 1) - 1;
  if (upper < 1) return {kind: "empty"};
  if (upper > legacyTurns) {
    return {kind: "sequenced", fromTurn: Math.max(legacyTurns + 1, upper - pageTurns + 1), toTurn: upper};
  }
  // Inside the legacy region only the whole segment is a valid page.
  return upper === legacyTurns ? {kind: "legacy", legacyTurns} : {kind: "invalid_cursor"};
}

/** The cursor for the next older page, or null when nothing older can be served. */
export function olderCursorAfter(plan: HistoryPagePlan, validation: {complete: boolean}): number | null {
  if (plan.kind !== "sequenced" || !validation.complete) return null;
  return plan.fromTurn > 1 ? plan.fromTurn : null;
}
