/* eslint-disable require-jsdoc, valid-jsdoc, max-len */
import {randomUUID} from "node:crypto";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {isRecommendationReference} from "./recommendation-reference.js";
import {
  AssistantConversationState,
  AssistantSessionRecord,
} from "./contracts.js";

export const ASSISTANT_SESSION_RETENTION_DAYS = 30;

export class AssistantSessionNotFoundError extends Error {}
export class AssistantSessionConflictError extends Error {}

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
  now: Date;
}

export interface AssistantSessionRepository {
  create(userId: string, now: Date): Promise<AssistantSessionRecord>;
  list(userId: string, limit: number): Promise<AssistantSessionRecord[]>;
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
  delete(userId: string, sessionId: string): Promise<boolean>;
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
    revision: value.revision,
    state: value.state as AssistantConversationState,
    lastRecommendation: (value.lastRecommendation ?? null) as
      AssistantSessionRecord["lastRecommendation"],
    createdAt: date(value.createdAt, "createdAt"),
    updatedAt: date(value.updatedAt, "updatedAt"),
    expiresAt: date(value.expiresAt, "expiresAt"),
  };
}

/** Firestore persistence scoped below the authenticated user's document. */
export class FirestoreAssistantSessionRepository implements
  AssistantSessionRepository {
  constructor(private readonly firestore: Firestore) {}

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
      const current = record(sessionId, snapshot.data() ?? {});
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
      const isNewReference = reference && (!isRecommendationReference(current.lastRecommendation) ||
        current.lastRecommendation.generationId !== reference.generationId);
      const assistantMessageRef = isNewReference ?
        sessionRef.collection("assistantMessages").doc(reference.messageId) :
        sessionRef.collection("assistantMessages").doc();
      const next: AssistantSessionRecord = {
        ...current,
        revision: current.revision + 1,
        state: value.state,
        lastRecommendation: reference,
        updatedAt: value.now,
        expiresAt: expiry(value.now),
      };
      transaction.update(sessionRef, {
        revision: next.revision,
        state: next.state,
        lastRecommendation: next.lastRecommendation,
        updatedAt: next.updatedAt,
        expiresAt: next.expiresAt,
      });
      transaction.create(userMessageRef, {
        role: "user",
        text: value.userMessage,
        order: 0,
        createdAt: value.now,
        expiresAt: next.expiresAt,
      });
      transaction.create(assistantMessageRef, {
        role: "assistant",
        text: value.assistantMessage,
        responseKind: value.responseKind,
        ...(isNewReference ? {recommendationGenerationId: reference.generationId} : {}),
        ...(value.followupReference ? {followupReference: value.followupReference} : {}),
        order: 1,
        createdAt: value.now,
        expiresAt: next.expiresAt,
      });
      return next;
    });
  }

  async delete(userId: string, sessionId: string): Promise<boolean> {
    const ref = this.sessions(userId).doc(sessionId);
    const snapshot = await ref.get();
    if (!snapshot.exists) return false;
    await this.firestore.recursiveDelete(ref);
    return true;
  }
}
