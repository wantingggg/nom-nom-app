/* eslint-disable require-jsdoc, valid-jsdoc, max-len */
import {randomUUID} from "node:crypto";
import {FieldPath, Firestore, Timestamp} from "firebase-admin/firestore";
import {HistoricalRecommendationPlaces, historicalPlacesFrom, isHistoricalRecommendationPlaces, isRecommendationReference} from "./recommendation-reference.js";
import {
  assertTurnRange,
  HistoryIssue,
  InvalidHistoryRangeError,
  MAX_LEGACY_TURNS,
  RawHistoryDoc,
  validateLegacySegment,
  validateTurnPage,
} from "./history-pages.js";
import {
  AssistantConversationState,
  AssistantSessionRecord,
} from "./contracts.js";

export const ASSISTANT_SESSION_RETENTION_DAYS = 30;

export class AssistantSessionNotFoundError extends Error {}
export class AssistantSessionConflictError extends Error {}

/**
 * Outcome of a user-requested deletion. "pending" means the session is
 * logically deleted (marked, hidden and closed to writes) but some documents
 * are still stored; a repeated request or the scheduled cleanup finishes it.
 */
export type AssistantSessionDeletion = "not_found" | "complete" | "pending";

/** A session is usable only before it expires and before deletion was requested. */
export function isSessionAvailable(
  session: Pick<AssistantSessionRecord, "expiresAt" | "deletedAt">,
  now: Date,
): boolean {
  return session.deletedAt === undefined && session.expiresAt.getTime() > now.getTime();
}

/**
 * Current time for a decision made inside a transaction: the later of the
 * server's read time for [snapshot] and [requestTime], so a slow request can
 * never act on a session that has expired meanwhile.
 */
export function transactionTime(snapshot: unknown, requestTime: Date): Date {
  const readTime = (snapshot as {readTime?: unknown}).readTime;
  const server = readTime instanceof Timestamp ? readTime.toMillis() : Date.now();
  return new Date(Math.max(server, requestTime.getTime()));
}

/** Deletes one subcollection; injectable so tests can simulate failures. */
export type DeleteCollection = (collection: FirebaseFirestore.CollectionReference) => Promise<unknown>;

/** True when stored session data carries a deletion marker (any value). */
export function hasDeletionMarker(data: Record<string, unknown> | undefined): boolean {
  return data?.deletedAt !== undefined && data?.deletedAt !== null;
}

/**
 * Physically deletes a session that is already marked for deletion: every
 * subcollection first, then the parent in a transaction that confirms it is
 * still marked and has no messages left. Shared by manual deletion and the
 * scheduled cleanup. Never throws; "pending" keeps the marked parent so a
 * later attempt can finish. Safe to run repeatedly or concurrently.
 */
export async function purgeMarkedSession(
  firestore: Firestore,
  ref: FirebaseFirestore.DocumentReference,
  deleteCollection: DeleteCollection,
): Promise<"complete" | "pending"> {
  try {
    for (const collection of await ref.listCollections()) {
      await deleteCollection(collection);
    }
    const removed = await firestore.runTransaction(async (tx) => {
      const snapshot = await tx.get(ref);
      if (!snapshot.exists) return true;
      if (!hasDeletionMarker(snapshot.data())) return false;
      const remaining = await tx.get(ref.collection("assistantMessages").limit(1));
      if (!remaining.empty) return false;
      tx.delete(ref);
      return true;
    });
    return removed ? "complete" : "pending";
  } catch (_) {
    return "pending";
  }
}

export interface StoredFollowupReference {
  placeId: string;
  generationId: string;
  recommendationMessageId: string;
}

export function isStoredFollowupReference(value: unknown): value is StoredFollowupReference {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const ref = value as Record<string, unknown>;
  const keys = ["placeId", "generationId", "recommendationMessageId"];
  return Object.keys(ref).length === keys.length && keys.every((key) =>
    typeof ref[key] === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(ref[key] as string));
}

export interface AssistantSessionCommit {
  expectedRevision: number;
  state: AssistantConversationState;
  lastRecommendation: AssistantSessionRecord["lastRecommendation"];
  userMessage: string;
  assistantMessage: string;
  responseKind: string;
  followupReference?: StoredFollowupReference;
  /**
   * "More options": the part of the current reference this turn shows, saved
   * on its own message like any recommendation. Checked against the stored
   * reference in the transaction; Place IDs and positions only.
   */
  batch?: AssistantBatchCommit;
  /** The part of a new reference shown first, when not its first five. */
  shownRanks?: StoredRanks;
  now: Date;
}

export interface AssistantBatchCommit {
  messageId: string;
  generationId: string;
  mainPlaceIds: string[];
  alternativePlaceIds: string[];
  mainRanks: number[];
  alternativeRanks: number[];
}

/** 1-based places within the original main and alternative groups. */
export interface StoredRanks {
  main: number[];
  alternative: number[];
}

/** Stored ranks, or undefined when missing or malformed. */
export function storedRanks(value: unknown): StoredRanks | undefined {
  const ranks = value as {main?: unknown; alternative?: unknown} | null | undefined;
  const valid = (list: unknown): list is number[] => Array.isArray(list) && list.every((rank, index) =>
    Number.isSafeInteger(rank) && rank >= 1 && rank <= 100 && (index === 0 || rank > list[index - 1]));
  return typeof ranks === "object" && ranks !== null && valid(ranks.main) && valid(ranks.alternative) ?
    {main: [...ranks.main], alternative: [...ranks.alternative]} : undefined;
}

function matchesReference(batch: AssistantBatchCommit, stored: unknown): boolean {
  const matches = (ids: string[], ranks: number[], part: string[]) =>
    ranks.length === part.length && part.every((id, index) => ids[ranks[index] - 1] === id);
  return isRecommendationReference(stored) && stored.generationId === batch.generationId &&
    stored.messageId !== batch.messageId &&
    batch.mainPlaceIds.length + batch.alternativePlaceIds.length > 0 &&
    storedRanks({main: batch.mainRanks, alternative: batch.alternativeRanks}) !== undefined &&
    matches(stored.mainPlaceIds, batch.mainRanks, batch.mainPlaceIds) &&
    matches(stored.alternativePlaceIds, batch.alternativeRanks, batch.alternativePlaceIds);
}

export interface AssistantSessionRepository {
  create(userId: string, now: Date): Promise<AssistantSessionRecord>;
  list(userId: string, limit: number): Promise<AssistantSessionRecord[]>;
  listPage(userId: string, now: Date, cursor?: string): Promise<{sessions: AssistantSessionRecord[]; nextCursor: string | null}>;
  load(userId: string, sessionId: string): Promise<AssistantSessionRecord | null>;
  loadMessages(
    userId: string,
    sessionId: string,
    limit: number,
  ): Promise<Array<{
    role: "user" | "assistant";
    text: string;
    responseKind: string | null;
    createdAt: Date;
    followupReference?: StoredFollowupReference;
    messageId?: string;
    recommendationGenerationId?: string;
  }>>;
  commit(
    userId: string,
    sessionId: string,
    value: AssistantSessionCommit,
  ): Promise<AssistantSessionRecord>;
  rename(userId: string, sessionId: string, title: string, now: Date): Promise<AssistantSessionRecord>;
  delete(userId: string, sessionId: string, now: Date): Promise<AssistantSessionDeletion>;
  loadTurnRange(userId: string, sessionId: string, fromTurn: number, toTurn: number): Promise<AssistantHistoryPage>;
  loadLegacySegment(userId: string, sessionId: string, legacyTurns: number): Promise<AssistantHistoryPage>;
  /** Point reads inside the given session only; missing or malformed documents are omitted. */
  loadMessagesByIds(userId: string, sessionId: string, messageIds: string[]): Promise<Map<string, AssistantStoredMessage>>;
}

function expiry(now: Date): Date {
  return new Date(
    now.getTime() + ASSISTANT_SESSION_RETENTION_DAYS * 24 * 60 * 60 * 1000,
  );
}

function date(value: unknown, field: string): Date {
  if (value instanceof Timestamp) return value.toDate();
  if (value instanceof Date) return value;
  throw new Error(`Stored assistant session ${field} is invalid.`);
}

function record(
  sessionId: string,
  value: Record<string, unknown>,
): AssistantSessionRecord {
  if (typeof value.revision !== "number" ||
      typeof value.state !== "object" || value.state === null) {
    throw new Error("Stored assistant session is malformed.");
  }
  return {
    sessionId,
    ...(typeof value.title === "string" && value.title.trim() ? {title: value.title} : {}),
    revision: value.revision,
    state: value.state as AssistantConversationState,
    lastRecommendation: (value.lastRecommendation ?? null) as
      AssistantSessionRecord["lastRecommendation"],
    ...(value.messageSequenceStartRevision !== undefined ?
      {messageSequenceStartRevision: value.messageSequenceStartRevision} : {}),
    createdAt: date(value.createdAt, "createdAt"),
    updatedAt: date(value.updatedAt, "updatedAt"),
    expiresAt: date(value.expiresAt, "expiresAt"),
    // Any stored marker counts, even a malformed one: fail closed.
    ...(value.deletedAt !== undefined && value.deletedAt !== null ? {deletedAt: value.deletedAt instanceof Timestamp ?
      value.deletedAt.toDate() : value.deletedAt instanceof Date ? value.deletedAt : new Date(0)} : {}),
  };
}

export interface AssistantHistoryMessage {
  role: "user" | "assistant";
  text: string;
  responseKind: string | null;
  createdAt: Date;
  followupReference?: StoredFollowupReference;
  messageId: string;
  recommendationGenerationId?: string;
  /** Phase 3F ID-only references; present only when well-formed on a recommendation message. */
  recommendationPlaces?: HistoricalRecommendationPlaces;
  /** On "more options" messages: the original ranks of their places. */
  recommendationRanks?: StoredRanks;
  /** On a full list: the ranks it showed first, when not its first five. */
  recommendationShown?: StoredRanks;
}

/** A message read by id, with its sequencing position when it has one. */
export interface AssistantStoredMessage {
  message: AssistantHistoryMessage;
  turnRevision: number | null;
}

export interface AssistantHistoryTurn {
  turn: number;
  source: "sequenced" | "legacy_timestamp";
  messages: [AssistantHistoryMessage, AssistantHistoryMessage];
}

export interface AssistantHistoryPage {
  /** Ascending by turn; never contains a gap. */
  turns: AssistantHistoryTurn[];
  /** True only when every requested turn was returned and passed validation. */
  complete: boolean;
  issues: HistoryIssue[];
}

/** Maps an already validated message document; same public fields as loadMessages. */
function historyMessage(doc: RawHistoryDoc): AssistantHistoryMessage {
  const data = doc.data;
  const ranks = storedRanks(data.recommendationRanks);
  const shown = storedRanks(data.recommendationShown);
  return {
    role: data.role as "user" | "assistant",
    text: data.text as string,
    responseKind: typeof data.responseKind === "string" ? data.responseKind : null,
    createdAt: date(data.createdAt, "message.createdAt"),
    messageId: doc.id,
    ...(data.role === "assistant" && (data.responseKind === "recommendation" || data.responseKind === "no_results") &&
      typeof data.recommendationGenerationId === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(data.recommendationGenerationId) ?
      {recommendationGenerationId: data.recommendationGenerationId} : {}),
    ...(data.role === "assistant" && data.responseKind === "explanation" && isStoredFollowupReference(data.followupReference) ?
      {followupReference: data.followupReference} : {}),
    // Malformed values are dropped whole, never partially reconstructed.
    ...(data.role === "assistant" && (data.responseKind === "recommendation" || data.responseKind === "no_results") &&
      isHistoricalRecommendationPlaces(data.recommendationPlaces) ?
      {recommendationPlaces: {version: 1, generationId: data.recommendationPlaces.generationId,
        mainPlaceIds: [...data.recommendationPlaces.mainPlaceIds],
        alternativePlaceIds: [...data.recommendationPlaces.alternativePlaceIds]},
      ...(ranks === undefined ? {} : {recommendationRanks: ranks}),
      ...(shown === undefined ? {} : {recommendationShown: shown})} : {}),
  };
}

function historyPage(validation: ReturnType<typeof validateTurnPage>): AssistantHistoryPage {
  return {
    turns: validation.turns.map((turn) => ({
      turn: turn.turn,
      source: turn.source,
      messages: [historyMessage(turn.user), historyMessage(turn.assistant)],
    })),
    complete: validation.complete,
    issues: validation.issues,
  };
}

export class InvalidSessionCursorError extends Error {}
interface SessionCursor {seconds: number; nanos: number; id: string}
function encodeSessionCursor(cursor: SessionCursor): string {
  return Buffer.from(JSON.stringify([1, cursor.seconds, cursor.nanos, cursor.id])).toString("base64url");
}
export function decodeSessionCursor(value: string): SessionCursor {
  try {
    if (!/^[A-Za-z0-9_-]{1,256}$/.test(value)) throw new Error();
    const raw: unknown = JSON.parse(Buffer.from(value, "base64url").toString("utf8"));
    if (!Array.isArray(raw) || raw.length !== 4 || raw[0] !== 1 ||
      !Number.isSafeInteger(raw[1]) || raw[1] < -62135596800 || raw[1] > 253402300799 ||
      !Number.isInteger(raw[2]) || raw[2] < 0 || raw[2] > 999999999 ||
      typeof raw[3] !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(raw[3])) throw new Error();
    return {seconds: raw[1], nanos: raw[2], id: raw[3]};
  } catch (_) {
    throw new InvalidSessionCursorError("Invalid history cursor.");
  }
}

/** Firestore persistence scoped below the authenticated user's document. */
export class FirestoreAssistantSessionRepository implements
  AssistantSessionRepository {
  constructor(
    private readonly firestore: Firestore,
    private readonly deleteCollection: DeleteCollection = (collection) => firestore.recursiveDelete(collection),
    /** ASSISTANT_HISTORY_REFERENCES_ENABLED: write Phase 3F ID-only references. Off by default. */
    private readonly options: {historyReferences?: boolean} = {},
  ) {}

  private sessions(userId: string) {
    return this.firestore.collection("users").doc(userId)
      .collection("assistantSessions");
  }

  async create(userId: string, now: Date): Promise<AssistantSessionRecord> {
    const sessionId = randomUUID();
    const ref = this.sessions(userId).doc(sessionId);
    const value = {
      schemaVersion: 1,
      revision: 0,
      state: {
        schemaVersion: 1,
        revision: 0,
        soft: {},
        hard: {},
        ahpPriorities: [],
      } satisfies AssistantConversationState,
      lastRecommendation: null,
      createdAt: now,
      updatedAt: now,
      expiresAt: expiry(now),
    };
    await ref.create(value);
    return record(sessionId, value);
  }

  async load(
    userId: string,
    sessionId: string,
  ): Promise<AssistantSessionRecord | null> {
    const snapshot = await this.sessions(userId).doc(sessionId).get();
    return snapshot.exists ? record(sessionId, snapshot.data() ?? {}) : null;
  }

  async list(userId: string, limit: number): Promise<AssistantSessionRecord[]> {
    const snapshot = await this.sessions(userId)
      .orderBy("updatedAt", "desc")
      .limit(limit)
      .get();
    return snapshot.docs.map((document) =>
      record(document.id, document.data()));
  }

  async listPage(userId: string, now: Date, cursor?: string): Promise<{sessions: AssistantSessionRecord[]; nextCursor: string | null}> {
    let position = cursor ? decodeSessionCursor(cursor) : undefined;
    const sessions: AssistantSessionRecord[] = [];
    let lastReturned: SessionCursor | undefined;
    let scanned = 0;
    while (scanned < 200) {
      let query = this.sessions(userId).orderBy("updatedAt", "desc").orderBy(FieldPath.documentId(), "desc").limit(40);
      if (position) query = query.startAfter(new Timestamp(position.seconds, position.nanos), position.id);
      const page = await query.get();
      if (page.empty) return {sessions, nextCursor: null};
      for (const doc of page.docs) {
        const data = doc.data();
        if (!(data.updatedAt instanceof Timestamp)) throw new Error("Stored session updatedAt is invalid.");
        const candidate: SessionCursor = {seconds: data.updatedAt.seconds, nanos: data.updatedAt.nanoseconds, id: doc.id};
        scanned++;
        const session = record(doc.id, data);
        if (isSessionAvailable(session, now)) {
          if (sessions.length === 20) return {sessions, nextCursor: encodeSessionCursor(lastReturned!)};
          sessions.push(session);
          lastReturned = candidate;
        }
        position = candidate;
      }
      if (page.size < 40) return {sessions, nextCursor: null};
    }
    // Continue scanning on the next request rather than hiding older live chats.
    return {sessions, nextCursor: position ? encodeSessionCursor(position) : null};
  }

  async loadMessages(
    userId: string,
    sessionId: string,
    limit: number,
  ): Promise<Array<{
    role: "user" | "assistant";
    text: string;
    responseKind: string | null;
    createdAt: Date;
    followupReference?: StoredFollowupReference;
    messageId?: string;
    recommendationGenerationId?: string;
  }>> {
    const snapshot = await this.sessions(userId).doc(sessionId)
      .collection("assistantMessages")
      .orderBy("createdAt", "asc")
      .limit(limit)
      .get();
    return snapshot.docs.flatMap((document) => {
      const data = document.data();
      if ((data.role !== "user" && data.role !== "assistant") ||
          typeof data.text !== "string") return [];
      return [{
        role: data.role,
        text: data.text,
        responseKind: typeof data.responseKind === "string" ?
          data.responseKind : null,
        createdAt: date(data.createdAt, "message.createdAt"),
        messageId: document.id,
        ...(data.role === "assistant" && (data.responseKind === "recommendation" || data.responseKind === "no_results") &&
          typeof data.recommendationGenerationId === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(data.recommendationGenerationId) ?
          {recommendationGenerationId: data.recommendationGenerationId} : {}),
        ...(data.role === "assistant" && data.responseKind === "explanation" && isStoredFollowupReference(data.followupReference) ?
          {followupReference: data.followupReference} : {}),
        order: typeof data.order === "number" ? data.order : 0,
      }];
    }).sort((left, right) =>
      left.createdAt.getTime() - right.createdAt.getTime() ||
      left.order - right.order,
    ).map((message) => {
      const result = {...message};
      delete (result as {order?: number}).order;
      return result;
    });
  }

  /**
   * Reads sequenced turns [fromTurn, toTurn] with one single-field range query.
   * At most 2 * turns + 1 documents are read; the extra document detects overflow.
   * The caller must keep the range at or above the sequencing boundary and at
   * or below the session revision it has already authorised.
   */
  async loadTurnRange(userId: string, sessionId: string, fromTurn: number, toTurn: number): Promise<AssistantHistoryPage> {
    assertTurnRange(fromTurn, toTurn);
    const expected = (toTurn - fromTurn + 1) * 2;
    const snapshot = await this.sessions(userId).doc(sessionId)
      .collection("assistantMessages")
      .where("turnRevision", ">=", fromTurn)
      .where("turnRevision", "<=", toTurn)
      .orderBy("turnRevision", "desc")
      .limit(expected + 1)
      .get();
    const docs: RawHistoryDoc[] = snapshot.docs.map((doc) => ({id: doc.id, data: doc.data()}));
    const overflowTurn = docs.length > expected ? docs[docs.length - 1].data.turnRevision : undefined;
    return historyPage(validateTurnPage(docs, fromTurn, toTurn,
      overflowTurn === undefined ? undefined : typeof overflowTurn === "number" ? overflowTurn : toTurn));
  }

  /**
   * Reads the legacy (pre-sequencing) segment as one all-or-nothing page.
   * Reads the oldest 2 * legacyTurns + 1 documents by createdAt. Segments
   * above MAX_LEGACY_TURNS are reported without any read, never truncated.
   */
  async loadLegacySegment(userId: string, sessionId: string, legacyTurns: number): Promise<AssistantHistoryPage> {
    if (!Number.isSafeInteger(legacyTurns) || legacyTurns < 0) {
      throw new InvalidHistoryRangeError("Invalid legacy turn count.");
    }
    if (legacyTurns === 0 || legacyTurns > MAX_LEGACY_TURNS) {
      return historyPage(validateLegacySegment([], legacyTurns));
    }
    const snapshot = await this.sessions(userId).doc(sessionId)
      .collection("assistantMessages")
      .orderBy("createdAt", "asc")
      .limit(legacyTurns * 2 + 1)
      .get();
    return historyPage(validateLegacySegment(
      snapshot.docs.map((doc) => ({id: doc.id, data: doc.data()})), legacyTurns));
  }

  async loadMessagesByIds(userId: string, sessionId: string, messageIds: string[]): Promise<Map<string, AssistantStoredMessage>> {
    const ids = [...new Set(messageIds)];
    if (ids.length > 100 || !ids.every((id) => /^[A-Za-z0-9_-]{5,300}$/.test(id))) {
      throw new InvalidHistoryRangeError("Invalid message references.");
    }
    const result = new Map<string, AssistantStoredMessage>();
    if (!ids.length) return result;
    const collection = this.sessions(userId).doc(sessionId).collection("assistantMessages");
    const snapshots = await this.firestore.getAll(...ids.map((id) => collection.doc(id)));
    for (const snapshot of snapshots) {
      const data = snapshot.data();
      if (!snapshot.exists || !data || (data.role !== "user" && data.role !== "assistant") ||
          typeof data.text !== "string" || !(data.createdAt instanceof Timestamp)) continue;
      const turnRevision = data.turnRevision;
      if (turnRevision !== undefined && (typeof turnRevision !== "number" || !Number.isSafeInteger(turnRevision) || turnRevision < 1)) continue;
      result.set(snapshot.id, {message: historyMessage({id: snapshot.id, data}), turnRevision: turnRevision ?? null});
    }
    return result;
  }

  async commit(
    userId: string,
    sessionId: string,
    value: AssistantSessionCommit,
  ): Promise<AssistantSessionRecord> {
    const sessionRef = this.sessions(userId).doc(sessionId);
    const userMessageRef = sessionRef.collection("assistantMessages").doc();
    const reference = isRecommendationReference(value.lastRecommendation) ?
      value.lastRecommendation : null;
    return this.firestore.runTransaction(async (transaction) => {
      const snapshot = await transaction.get(sessionRef);
      if (!snapshot.exists) throw new AssistantSessionNotFoundError();
      const persisted = snapshot.data() ?? {};
      const current = record(sessionId, persisted);
      // A delayed response must not revive an expired or deleting conversation.
      if (!isSessionAvailable(current, transactionTime(snapshot, value.now))) {
        throw new AssistantSessionNotFoundError();
      }
      const boundary = persisted.messageSequenceStartRevision;
      if (boundary !== undefined && (!Number.isSafeInteger(boundary) || (boundary as number) < 1 || (boundary as number) > current.revision)) {
        throw new AssistantSessionConflictError("Message ordering boundary is invalid.");
      }
      if (current.revision !== value.expectedRevision) {
        throw new AssistantSessionConflictError(
          "The conversation was updated by another request.",
        );
      }
      if (value.followupReference !== undefined &&
          (!isStoredFollowupReference(value.followupReference) || value.responseKind !== "explanation" ||
           !isRecommendationReference(current.lastRecommendation) ||
           !reference || reference.generationId !== current.lastRecommendation.generationId ||
           reference.messageId !== current.lastRecommendation.messageId ||
           value.followupReference.generationId !== current.lastRecommendation.generationId ||
           value.followupReference.recommendationMessageId !== current.lastRecommendation.messageId ||
           ![...current.lastRecommendation.mainPlaceIds, ...current.lastRecommendation.alternativePlaceIds].includes(value.followupReference.placeId))) {
        throw new AssistantSessionConflictError("The recommendation reference changed.");
      }
      const batch = value.batch;
      if (batch !== undefined && (value.responseKind !== "recommendation" ||
          !matchesReference(batch, current.lastRecommendation) ||
          reference?.generationId !== batch.generationId)) {
        throw new AssistantSessionConflictError("The recommendation reference changed.");
      }
      const isNewReference = reference && (!isRecommendationReference(current.lastRecommendation) ||
        current.lastRecommendation.generationId !== reference.generationId);
      const assistantMessageRef = isNewReference ?
        sessionRef.collection("assistantMessages").doc(reference.messageId) :
        batch ? sessionRef.collection("assistantMessages").doc(batch.messageId) :
          sessionRef.collection("assistantMessages").doc();
      const next: AssistantSessionRecord = {
        ...current,
        ...(!current.title && current.revision === 0 ? {title: value.userMessage.trim().replace(/\s+/g, " ").slice(0, 60)} : {}),
        revision: current.revision + 1,
        messageSequenceStartRevision: boundary ?? current.revision + 1,
        state: value.state,
        lastRecommendation: reference,
        updatedAt: value.now,
        expiresAt: expiry(value.now),
      };
      transaction.update(sessionRef, {
        revision: next.revision,
        ...(boundary === undefined ? {messageSequenceStartRevision: next.revision} : {}),
        ...(next.title ? {title: next.title} : {}),
        state: next.state,
        lastRecommendation: next.lastRecommendation,
        updatedAt: next.updatedAt,
        expiresAt: next.expiresAt,
      });
      transaction.create(userMessageRef, {
        role: "user",
        text: value.userMessage,
        turnRevision: next.revision,
        turnPart: 0,
        order: 0,
        createdAt: value.now,
        expiresAt: next.expiresAt,
      });
      transaction.create(assistantMessageRef, {
        role: "assistant",
        text: value.assistantMessage,
        turnRevision: next.revision,
        turnPart: 1,
        responseKind: value.responseKind,
        ...(isNewReference ? {recommendationGenerationId: reference.generationId} : {}),
        // Same transaction, same server-created reference: never client-supplied IDs.
        ...(isNewReference && this.options.historyReferences === true &&
          (value.responseKind === "recommendation" || value.responseKind === "no_results") ?
          {recommendationPlaces: historicalPlacesFrom(reference),
            ...(value.shownRanks ? {recommendationShown: value.shownRanks} : {})} : {}),
        ...(batch ? {recommendationGenerationId: batch.generationId} : {}),
        ...(batch && this.options.historyReferences === true ? {
          recommendationPlaces: {version: 1, generationId: batch.generationId,
            mainPlaceIds: [...batch.mainPlaceIds], alternativePlaceIds: [...batch.alternativePlaceIds]},
          recommendationRanks: {main: batch.mainRanks, alternative: batch.alternativeRanks},
        } : {}),
        ...(value.followupReference ? {followupReference: value.followupReference} : {}),
        order: 1,
        createdAt: value.now,
        expiresAt: next.expiresAt,
      });
      return next;
    });
  }

  async rename(userId: string, sessionId: string, title: string, now: Date): Promise<AssistantSessionRecord> {
    const ref = this.sessions(userId).doc(sessionId);
    return this.firestore.runTransaction(async (tx) => {
      const snapshot = await tx.get(ref);
      if (!snapshot.exists) throw new AssistantSessionNotFoundError();
      const current = record(sessionId, snapshot.data() ?? {});
      if (!isSessionAvailable(current, transactionTime(snapshot, now))) throw new AssistantSessionNotFoundError();
      tx.update(ref, {title});
      return {...current, title};
    });
  }

  /**
   * Deletes a conversation in three steps, each safe to repeat:
   * 1. Mark: a transaction sets `deletedAt` and moves `expiresAt` no later
   *    than now. From here every read, rename, commit and Group Dining
   *    selection treats the session as gone. Commits read the same document
   *    inside their transaction, so any commit either finished before the
   *    mark (its messages are deleted in step 2) or is rejected.
   * 2. Delete every subcollection of the session.
   * 3. Delete the parent, in a transaction that confirms it is still marked
   *    and has no messages left.
   * If step 2 or 3 fails the marked parent is kept, so a repeated request or
   * the scheduled cleanup can finish; the result is then "pending".
   */
  async delete(userId: string, sessionId: string, now: Date): Promise<AssistantSessionDeletion> {
    const ref = this.sessions(userId).doc(sessionId);
    const marked = await this.firestore.runTransaction(async (tx) => {
      const snapshot = await tx.get(ref);
      if (!snapshot.exists) return false;
      const data = snapshot.data() ?? {};
      if (!hasDeletionMarker(data)) {
        const at = transactionTime(snapshot, now);
        const expiresAt = data.expiresAt instanceof Timestamp && data.expiresAt.toMillis() < at.getTime() ?
          data.expiresAt : Timestamp.fromDate(at);
        tx.update(ref, {deletedAt: Timestamp.fromDate(at), expiresAt});
      }
      return true;
    });
    if (!marked) return "not_found";
    return purgeMarkedSession(this.firestore, ref, this.deleteCollection);
  }
}
