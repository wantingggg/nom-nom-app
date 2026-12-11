/* eslint-disable max-len, require-jsdoc, valid-jsdoc, indent */
import {
  PublicRecommendationItem,
  PublicRecommendationResponse,
  RecommendationOrchestratorDependencies,
  RecommendationProfileError,
  RecommendationRetrievalError,
  RecommendationValidationError,
  SearchOrigin,
  orchestrateRecommendation,
  parseSavedProfilePreferences,
  toPublicRecommendationResponse,
  validateRecommendationCallableRequest,
} from "../recommendation/index.js";
import {
  AssistantGroundedExplanation,
  AssistantPagedMessage,
  AssistantSessionRecord,
  AssistantSessionMessage,
  AssistantSessionSummary,
  AssistantTurnRequest,
  AssistantTurnResponse,
  AssistantInterpretationTransport,
} from "./contracts.js";
import {
  AssistantConversationConflictError,
  reduceAssistantConversation,
} from "./reducer.js";
import {NamedLocationResolver} from "./location-resolver.js";
import {
  AssistantHistoryMessage,
  AssistantHistoryPage,
  AssistantSessionConflictError,
  AssistantSessionNotFoundError,
  AssistantSessionRepository,
  AssistantStoredMessage,
  isSessionAvailable,
  isStoredFollowupReference,
  InvalidSessionCursorError,
  decodeSessionCursor,
} from "./session-repository.js";
import {interpretAssistantMessage} from "./transport.js";
import {
  AssistantInterpretationValidationError,
  AssistantInterpretationValidationReason,
} from "./validation.js";
import {VertexAssistantTransportError} from "./vertex-transport.js";
import {safeHistoryText, safeStoredRecommendation} from "./stored-safety.js";
import {createRecommendationReference, isRecommendationReference} from "./recommendation-reference.js";
import {answerHistoryQuestion, CurrentPlace, currentPlaceFacts, HistoryDependencies, parseHistoryQuestion} from "./history-followup.js";
import {olderCursorAfter, planHistoryPage} from "./history-pages.js";

type JsonObject = Record<string, unknown>;
type SessionTurnResponse = Exclude<
  AssistantTurnResponse,
  {status: "session_created" | "session_deleted"}
>;
type WithoutSession<T> = T extends unknown ? Omit<T, "session"> : never;
type SessionTurnResponseBody = WithoutSession<SessionTurnResponse>;

export class AssistantRequestValidationError extends Error {}
export class AssistantConfigurationError extends Error {}
export class AssistantTurnFailure extends Error {
  constructor(
    readonly kind: "timeout" | "unavailable" | "profile" |
      "retrieval" | "internal",
    message: string,
  ) {
    super(message);
  }
}

export interface AssistantOrchestratorDependencies {
  transport: AssistantInterpretationTransport;
  sessions: AssistantSessionRepository;
  recommendation: RecommendationOrchestratorDependencies;
  now?: () => Date;
  interpretationTimeoutMs?: number;
  locationResolver?: NamedLocationResolver;
  history?: HistoryDependencies;
  /**
   * ASSISTANT_HISTORY_REFERENCES_ENABLED: expose Phase 3F ID-only references
   * on load_messages_page. Off by default; never fetches details.
   */
  historyReferences?: boolean;
  locationResolutionTimeoutMs?: number;
  onInterpretationValidationFailure?: (
    reasonCode: AssistantInterpretationValidationReason,
  ) => void;
}

async function resolveLocationWithDeadline(
  query: string,
  dependencies: AssistantOrchestratorDependencies,
): Promise<Awaited<ReturnType<NamedLocationResolver>>> {
  if (dependencies.locationResolver === undefined) return {status: "not_found"};
  const controller = new AbortController();
  let timer: NodeJS.Timeout | undefined;
  try {
    return await Promise.race([
      dependencies.locationResolver(query, controller.signal),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          controller.abort();
          reject(new AssistantTurnFailure(
            "timeout",
            "The requested location took too long to resolve.",
          ));
        }, dependencies.locationResolutionTimeoutMs ?? 5000);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

interface ValidatedTurnRequest {
  action: "turn";
  sessionId: string;
  expectedRevision: number;
  message: string;
  origin?: SearchOrigin;
}

function object(value: unknown, field: string): JsonObject {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new AssistantRequestValidationError(`${field} must be an object.`);
  }
  return value as JsonObject;
}

function strictKeys(
  value: JsonObject,
  supported: readonly string[],
): void {
  const unexpected = Object.keys(value).filter(
    (key) => !supported.includes(key),
  );
  if (unexpected.length > 0) {
    throw new AssistantRequestValidationError(
      `Request contains unsupported fields: ${unexpected.join(", ")}.`,
    );
  }
}

function sessionId(value: unknown): string {
  if (typeof value !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value)) {
    throw new AssistantRequestValidationError("sessionId is invalid.");
  }
  return value;
}

/** Strictly validates the public assistant callable payload. */
export function validateAssistantTurnRequest(value: unknown): AssistantTurnRequest {
  const raw = object(value, "request");
  if (raw.action === "rename_chat") {
    strictKeys(raw, ["action", "sessionId", "title"]);
    if (typeof raw.title !== "string" || !raw.title.trim() || raw.title.trim().length > 60) {
      throw new AssistantRequestValidationError("title must contain between 1 and 60 characters.");
    }
    return {action: "rename_chat", sessionId: sessionId(raw.sessionId), title: raw.title.trim()};
  }
  if (raw.action === "new_chat") {
    strictKeys(raw, ["action"]);
    return {action: "new_chat"};
  }
  if (raw.action === "list_chats_page") {
    strictKeys(raw, ["action", "cursor"]);
    if (raw.cursor !== undefined) {
      if (typeof raw.cursor !== "string") throw new AssistantRequestValidationError("Invalid history cursor.");
      try {
 decodeSessionCursor(raw.cursor);
} catch (error) {
        if (error instanceof InvalidSessionCursorError) throw new AssistantRequestValidationError("Invalid history cursor.");
        throw error;
      }
    }
    return {action: "list_chats_page", ...(raw.cursor === undefined ? {} : {cursor: raw.cursor as string})};
  }
  if (raw.action === "list_chats") {
    strictKeys(raw, ["action"]);
    return {action: "list_chats"};
  }
  if (raw.action === "resume_chat") {
    strictKeys(raw, ["action", "sessionId"]);
    return {action: "resume_chat", sessionId: sessionId(raw.sessionId)};
  }
  if (raw.action === "load_messages_page") {
    strictKeys(raw, ["action", "sessionId", "beforeTurn"]);
    const id = sessionId(raw.sessionId);
    if (raw.beforeTurn === undefined) return {action: "load_messages_page", sessionId: id};
    if (typeof raw.beforeTurn !== "number" || !Number.isSafeInteger(raw.beforeTurn) || raw.beforeTurn < 2) {
      throw new AssistantRequestValidationError("Invalid history cursor.");
    }
    return {action: "load_messages_page", sessionId: id, beforeTurn: raw.beforeTurn};
  }
  if (raw.action === "delete_session") {
    strictKeys(raw, ["action", "sessionId"]);
    return {action: "delete_session", sessionId: sessionId(raw.sessionId)};
  }
  if (raw.action !== "turn") {
    throw new AssistantRequestValidationError("action is unsupported.");
  }
  strictKeys(raw, [
    "action", "sessionId", "expectedRevision", "message", "origin",
  ]);
  if (typeof raw.expectedRevision !== "number" ||
      !Number.isInteger(raw.expectedRevision) || raw.expectedRevision < 0) {
    throw new AssistantRequestValidationError(
      "expectedRevision must be a non-negative integer.",
    );
  }
  if (typeof raw.message !== "string" || raw.message.trim().length === 0 ||
      raw.message.length > 1000) {
    throw new AssistantRequestValidationError(
      "message must contain between 1 and 1000 characters.",
    );
  }
  let origin: SearchOrigin | undefined;
  if (raw.origin !== undefined) {
    try {
      origin = validateRecommendationCallableRequest({
        mode: "ai",
        origin: raw.origin,
      }).origin;
    } catch (error) {
      throw new AssistantRequestValidationError(
        error instanceof Error ? error.message : "origin is invalid.",
      );
    }
  }
  return {
    action: "turn",
    sessionId: sessionId(raw.sessionId),
    expectedRevision: raw.expectedRevision,
    message: raw.message.trim(),
    ...(origin === undefined ? {} : {origin}),
  } as ValidatedTurnRequest;
}

function summary(session: AssistantSessionRecord): AssistantSessionSummary {
  return {
    sessionId: session.sessionId,
    ...(session.title ? {title: session.title} : {}),
    revision: session.revision,
    updatedAt: session.updatedAt.toISOString(),
    expiresAt: session.expiresAt.toISOString(),
  };
}

function allResults(
  response: PublicRecommendationResponse | null,
): PublicRecommendationItem[] {
  return response === null ? [] : [
    ...response.mainResults,
    ...response.alternatives,
  ];
}

function caveatText(value: PublicRecommendationItem["caveats"][number]): string {
  const values: Record<typeof value, string> = {
    rating_unavailable: "Google rating is unavailable.",
    review_count_unavailable: "Google review count is unavailable.",
    price_unavailable: "Google price information is unavailable.",
    opening_hours_unavailable: "Current opening information is unavailable.",
    halal_status_unavailable: "Halal status is unavailable; it is not treated as verified.",
  };
  return values[value];
}

/** Builds explanations only from stored recommendation evidence. */
export function buildGroundedExplanation(
  target: NonNullable<
    Parameters<typeof reduceAssistantConversation>[1]["explanationTarget"]
  >,
  recommendation: PublicRecommendationResponse | null,
): AssistantGroundedExplanation | null {
  if (target === null) return null;
  const results = allResults(recommendation);
  if (target.kind === "ranking_method") {
    return {
      kind: target.kind,
      title: "How Nom Nom ranks restaurants",
      points: [
        "Nom Nom first applies mandatory restaurant filters.",
        "AHP supplies the criterion weights and TOPSIS compares the eligible restaurants.",
        "Main budget matches are displayed before uncertain alternatives.",
      ],
      placeId: null,
    };
  }
  if (target.kind === "evidence_limit") {
    const points = {
      price: "Google price ranges are approximate evidence, not guaranteed per-person meal prices.",
      halal: "Google-listed Halal is not the same as JAKIM certification.",
      opening_hours: "Opening status reflects the Google information available at search time.",
    } as const;
    return {
      kind: target.kind,
      title: "Evidence limitation",
      points: [points[target.topic]],
      placeId: null,
    };
  }
  const item = target.placeId === undefined ? undefined : results.find(
    (value) => value.restaurant.placeId === target.placeId,
  );
  if (target.kind === "restaurant_reason") {
    if (item === undefined) return null;
    return {
      kind: target.kind,
      title: `Why ${item.restaurant.name ?? "this restaurant"} was recommended`,
      points: [
        ...item.explanations.map((value) =>
          value.code === "officially_verified_halal" ?
            "Listed in Malaysia's Official Halal Directory; status may have changed since verification." :
            value.text),
        ...item.caveats.map(caveatText),
      ],
      placeId: item.restaurant.placeId,
    };
  }
  const points = [
    "The Match value is TOPSIS relative closeness within the eligible candidate set.",
    "It is a comparative ranking score, not the percentage of preferences satisfied.",
  ];
  if (item !== undefined) {
    points.push(item.relativeCloseness === null ?
      "This result has no meaningful relative score and is shown as Not ranked." :
      `Its stored relative closeness is ${item.relativeCloseness.toFixed(4)}.`);
  }
  return {
    kind: target.kind,
    title: "What the Match value means",
    points,
    placeId: item?.restaurant.placeId ?? null,
  };
}

async function interpretWithDeadline(
  dependencies: AssistantOrchestratorDependencies,
  message: string,
  session: AssistantSessionRecord,
) {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      interpretAssistantMessage(dependencies.transport, {
        message,
        state: session.state,
        language: "en",
        grounding: {restaurants: []},
        signal: controller.signal,
      }, dependencies.onInterpretationValidationFailure),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          controller.abort();
          reject(new VertexAssistantTransportError(
            "timeout",
            "Gemini interpretation timed out.",
          ));
        }, dependencies.interpretationTimeoutMs ?? 10000);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

function assistantMessage(response: AssistantTurnResponse): string {
  switch (response.status) {
    case "clarification": return "More information was requested.";
    case "explanation": return "An explanation was provided.";
    case "recommendation": return "Restaurant recommendations are ready.";
    case "no_results": return "No restaurants matched the mandatory requirements.";
    case "priority_conflict": return "The requested priorities conflict.";
    case "controlled_error": return "A request could not be completed.";
    case "session_renamed": return "Chat renamed.";
    case "session_created": return "New chat created.";
    case "session_list": return "Chats loaded.";
    case "session_page": return "Chats loaded.";
    case "session_loaded": return "Chat loaded.";
    case "message_page": return "Messages loaded.";
    case "session_deleted": return "Chat deleted.";
  }
}

function currentFollowupExplanation(
  result: Awaited<ReturnType<typeof answerHistoryQuestion>>, message: string, includeHalal: boolean,
): AssistantGroundedExplanation | null {
  if (!result.place) return null;
  const facts = currentPlaceFacts(result.place);
  return {
    kind: "restaurant_reason", title: result.place.name, placeId: result.place.id,
    points: [
      "Here's what I can tell you from the current details.",
      ...facts,
      ...(facts.length ? [] : ["Current cuisine, rating and price details aren't available."]),
      ...(/\b(why|rank|match|score)\b/i.test(message) ? ["These current details don't establish the original ranking reasons or Match score."] : []),
      ...(includeHalal ? [result.registryUnavailable ? "I couldn't check the official Halal directory right now." :
        result.official ? "It was listed in Malaysia's Official Halal Directory when last checked; its status may have changed." :
          "I can't confirm official Halal certification for this restaurant."] : []),
    ],
  };
}

async function halalPreference(userId: string, dependencies: AssistantOrchestratorDependencies): Promise<boolean> {
  try {
    return parseSavedProfilePreferences(await dependencies.recommendation.loadProfile(userId)).halalRequired === true;
  } catch (_) {
    return true;
  }
}

function mapFailure(error: unknown): never {
  if (error instanceof AssistantSessionConflictError ||
      error instanceof AssistantSessionNotFoundError ||
      error instanceof AssistantRequestValidationError) throw error;
  if (error instanceof VertexAssistantTransportError) {
    throw new AssistantTurnFailure(error.kind === "timeout" ? "timeout" :
      "unavailable", error.message);
  }
  if (error instanceof AssistantInterpretationValidationError ||
      error instanceof AssistantConversationConflictError) {
    throw new AssistantTurnFailure(
      "unavailable",
      "The assistant could not safely interpret that request.",
    );
  }
  if (error instanceof RecommendationProfileError) {
    throw new AssistantTurnFailure("profile", error.message);
  }
  if (error instanceof RecommendationRetrievalError) {
    throw new AssistantTurnFailure(
      error.kind === "timeout" ? "timeout" : "retrieval",
      error.message,
    );
  }
  if (error instanceof RecommendationValidationError) {
    throw new AssistantTurnFailure("internal", error.message);
  }
  throw new AssistantTurnFailure(
    "internal",
    "The assistant could not complete this request.",
  );
}

type RestorableMessage = Omit<AssistantHistoryMessage, "messageId"> & {messageId?: string};

interface RestoreContext {
  session: AssistantSessionRecord;
  history?: HistoryDependencies;
  profileHalal: boolean;
  deadline: number;
  now: Date;
}

function isRecommendationMessage(message: RestorableMessage, messageId: string | undefined): boolean {
  return messageId !== undefined && message.messageId === messageId && message.role === "assistant" &&
    (message.responseKind === "recommendation" || message.responseKind === "no_results");
}

/**
 * Restores one stored message for display. Explanations are rebuilt from
 * current provider facts only, and only when `group` is the exact earlier
 * recommendation message that the explanation recorded.
 */
async function restoreHistoryMessage(message: RestorableMessage, prompt: string, group: RestorableMessage | undefined, context: RestoreContext): Promise<AssistantSessionMessage> {
  const {followupReference, messageId, recommendationGenerationId, recommendationPlaces, ...base} = message;
  void messageId; void recommendationGenerationId; void recommendationPlaces;
  const text = safeHistoryText(message.role, message.text);
  if (message.role !== "assistant" || message.responseKind !== "explanation") {
    return {...base, text, createdAt: message.createdAt.toISOString()};
  }
  const currentReference = context.session.lastRecommendation;
  const matchesCurrent = isStoredFollowupReference(followupReference) && isRecommendationReference(currentReference) &&
    currentReference.generationId === followupReference?.generationId &&
    currentReference.messageId === followupReference?.recommendationMessageId &&
    [...currentReference.mainPlaceIds, ...currentReference.alternativePlaceIds].includes(followupReference.placeId);
  if (!isStoredFollowupReference(followupReference) || !context.history || !group ||
      !isRecommendationMessage(group, followupReference.recommendationMessageId) ||
      (group.recommendationGenerationId !== followupReference.generationId && !matchesCurrent) || Date.now() >= context.deadline) {
    return {...base, text: "Earlier explanation unavailable.", createdAt: message.createdAt.toISOString()};
  }
  const reference = {kind: "recommendation_reference" as const, version: 1 as const,
    generationId: followupReference.generationId, messageId: followupReference.recommendationMessageId,
    mainPlaceIds: [followupReference.placeId], alternativePlaceIds: []};
  const result = await answerHistoryQuestion(reference, {ordinal: 1}, context.history, context.now);
  const explanation = currentFollowupExplanation(result, prompt, context.profileHalal || context.session.state.hard.halalRequired === true || /\bhalal\b/i.test(prompt));
  return {...base, text: explanation?.title ?? "Earlier restaurant details are unavailable.",
    ...(explanation ? {explanation} : {}), createdAt: message.createdAt.toISOString()};
}

async function mapWithConcurrency<T, R>(items: T[], limit: number, operation: (item: T, index: number) => Promise<R>): Promise<R[]> {
  const results: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({length: Math.min(limit, items.length)}, async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await operation(items[index], index);
    }
  }));
  return results;
}

/** Request-scoped de-duplication of current place and registry lookups; nothing is persisted. */
function memoizedHistory(history: HistoryDependencies | undefined): HistoryDependencies | undefined {
  if (!history) return undefined;
  const details = new Map<string, Promise<CurrentPlace | null>>();
  const registry = new Map<string, Promise<Map<string, unknown>>>();
  const remember = <T>(cache: Map<string, Promise<T>>, key: string, load: () => Promise<T>): Promise<T> => {
    const cached = cache.get(key);
    if (cached) return cached;
    const pending = load();
    cache.set(key, pending);
    pending.catch(() => cache.delete(key));
    return pending;
  };
  const source = history.registry;
  return {
    ...history,
    details: (id, signal) => remember(details, id, () => history.details(id, signal)),
    ...(source ? {registry: {loadByPlaceIds: (ids: string[]) => remember(registry, JSON.stringify(ids), () => source.loadByPlaceIds(ids))}} : {}),
  };
}

type PageEntry = {turn: number; part: 0 | 1; source: AssistantPagedMessage["orderSource"]; message: AssistantHistoryMessage};

/** The recorded recommendation for an explanation, if it is verifiably earlier in the same conversation. */
function recommendationFor(entry: PageEntry, inPage: Map<string, PageEntry>, fetched: Map<string, AssistantStoredMessage>): AssistantHistoryMessage | undefined {
  const id = entry.message.followupReference?.recommendationMessageId;
  if (id === undefined) return undefined;
  const local = inPage.get(id);
  if (local) return local.turn < entry.turn ? local.message : undefined;
  const remote = fetched.get(id);
  if (!remote) return undefined;
  const earlier = remote.turnRevision !== null ?
    entry.source === "sequenced" && remote.turnRevision < entry.turn :
    remote.message.createdAt.getTime() < entry.message.createdAt.getTime();
  return earlier ? remote.message : undefined;
}

/**
 * ID-only references for one recommendation message. Available only when the
 * stored places carry the same generation as the message's own provenance;
 * otherwise (legacy, pre-3F, malformed) unavailable, never reconstructed from
 * the session's or another message's reference.
 */
function historicalRecommendation(message: AssistantHistoryMessage): NonNullable<AssistantPagedMessage["historicalRecommendation"]> {
  const places = message.recommendationPlaces;
  return places !== undefined && message.recommendationGenerationId !== undefined &&
    places.generationId === message.recommendationGenerationId ?
    {status: "available", generationId: places.generationId,
      mainPlaceIds: [...places.mainPlaceIds], alternativePlaceIds: [...places.alternativePlaceIds]} :
    {status: "unavailable"};
}

async function loadMessagePage(
  userId: string,
  request: Extract<AssistantTurnRequest, {action: "load_messages_page"}>,
  dependencies: AssistantOrchestratorDependencies,
  now: Date,
): Promise<AssistantTurnResponse> {
  const session = await dependencies.sessions.load(userId, request.sessionId);
  if (session === null || !isSessionAvailable(session, now)) {
    throw new AssistantSessionNotFoundError();
  }
  const plan = planHistoryPage(session.revision, session.messageSequenceStartRevision, request.beforeTurn);
  if (plan.kind === "invalid_cursor") throw new AssistantRequestValidationError("Invalid history cursor.");
  const page: AssistantHistoryPage =
    plan.kind === "sequenced" ? await dependencies.sessions.loadTurnRange(userId, session.sessionId, plan.fromTurn, plan.toTurn) :
    plan.kind === "legacy" ? await dependencies.sessions.loadLegacySegment(userId, session.sessionId, plan.legacyTurns) :
    plan.kind === "empty" ? {turns: [], complete: true, issues: []} :
    {turns: [], complete: false, issues: [{reason: "malformed_metadata"}]};

  const entries: PageEntry[] = page.turns.flatMap((turn) => turn.messages.map((message, part) =>
    ({turn: turn.turn, part: part as 0 | 1, source: turn.source, message})));
  const inPage = new Map(entries.map((entry) => [entry.message.messageId, entry]));
  const prompts = new Map(entries.filter((entry) => entry.part === 0).map((entry) => [entry.turn, entry.message.text]));
  const explanations = entries.filter((entry) => entry.message.role === "assistant" &&
    entry.message.responseKind === "explanation" && isStoredFollowupReference(entry.message.followupReference));
  const missing = [...new Set(explanations.map((entry) => entry.message.followupReference?.recommendationMessageId)
    .filter((id): id is string => id !== undefined && !inPage.has(id)))];
  const fetched = missing.length && dependencies.history ?
    await dependencies.sessions.loadMessagesByIds(userId, session.sessionId, missing) : new Map<string, AssistantStoredMessage>();
  const profileHalal = explanations.length ? await halalPreference(userId, dependencies) : false;
  const context: RestoreContext = {session, history: memoizedHistory(dependencies.history), now, profileHalal, deadline: Date.now() + 12000};
  const reference = isRecommendationReference(session.lastRecommendation) ? session.lastRecommendation : null;
  const messages = await mapWithConcurrency(entries, 6, async (entry): Promise<AssistantPagedMessage> => {
    const restored = await restoreHistoryMessage(entry.message, prompts.get(entry.turn) ?? "",
      recommendationFor(entry, inPage, fetched), context);
    const current = reference !== null && isRecommendationMessage(entry.message, reference.messageId) &&
      entry.message.recommendationGenerationId === reference.generationId;
    return {...restored, messageId: entry.message.messageId, turn: entry.turn, turnPart: entry.part,
      orderSource: entry.source, ...(current ? {currentRecommendation: true as const} : {}),
      ...(dependencies.historyReferences === true && isRecommendationMessage(entry.message, entry.message.messageId) ?
        {historicalRecommendation: historicalRecommendation(entry.message)} : {})};
  });
  const stored = request.beforeTurn === undefined ? safeStoredRecommendation(session.lastRecommendation) : null;
  return {
    status: "message_page",
    session: summary(session),
    messages,
    olderCursor: olderCursorAfter(plan, page),
    ...(page.complete ? {} : {historyIncomplete: page.issues.some((issue) => issue.reason === "legacy_limit_exceeded") ?
      "legacy_limit_exceeded" as const : "invalid_records" as const}),
    ...(stored ? {lastRecommendation: stored.recommendation, ...(stored.refreshRequired ? {recommendationRefreshRequired: true} : {})} : {}),
  };
}

/** Executes one authenticated assistant session action. */
export async function orchestrateAssistantTurn(
  userId: string,
  rawRequest: unknown,
  dependencies: AssistantOrchestratorDependencies,
): Promise<AssistantTurnResponse> {
  const request = validateAssistantTurnRequest(rawRequest);
  const now = dependencies.now?.() ?? new Date();
  if (request.action === "rename_chat") {
    return {status: "session_renamed", session: summary(await dependencies.sessions.rename(userId, request.sessionId, request.title, now))};
  }
  if (request.action === "new_chat") {
    return {
      status: "session_created",
      session: summary(await dependencies.sessions.create(userId, now)),
    };
  }
  if (request.action === "list_chats_page") {
    const page = await dependencies.sessions.listPage(userId, now, request.cursor);
    return {status: "session_page", sessions: page.sessions.map(summary), nextCursor: page.nextCursor};
  }
  if (request.action === "list_chats") {
    const sessions = await dependencies.sessions.list(userId, 20);
    return {
      status: "session_list",
      sessions: sessions
        .filter((session) => isSessionAvailable(session, now))
        .map(summary),
    };
  }
  if (request.action === "resume_chat") {
    const session = await dependencies.sessions.load(userId, request.sessionId);
    if (session === null || !isSessionAvailable(session, now)) {
      throw new AssistantSessionNotFoundError();
    }
    const savedSession = session;
    const stored = safeStoredRecommendation(session.lastRecommendation);
    const messages = await dependencies.sessions.loadMessages(
      userId,
      request.sessionId,
      100,
    );
    // Unpaged clients: unchanged behaviour (oldest 100 messages, in-list explanation lookup).
    const profileHalal = messages.some((message) => message.followupReference) ? await halalPreference(userId, dependencies) : false;
    const context: RestoreContext = {session: savedSession, history: dependencies.history, now, profileHalal, deadline: Date.now() + 12000};
    const restored = await mapWithConcurrency(messages, 6, (message, index) => restoreHistoryMessage(message,
      index > 0 && messages[index - 1].role === "user" ? messages[index - 1].text : "",
      messages.slice(0, index).find((item) => isRecommendationMessage(item, message.followupReference?.recommendationMessageId)),
      context));
    return {
      status: "session_loaded",
      session: summary(session),
      messages: restored,
      lastRecommendation: stored.recommendation,
      ...(stored.refreshRequired ? {
        recommendationRefreshRequired: true,
      } : {}),
    };
  }
  if (request.action === "load_messages_page") {
    return loadMessagePage(userId, request, dependencies, now);
  }
  if (request.action === "delete_session") {
    // Explicit deletion stays available for expired chats too.
    const deletion = await dependencies.sessions.delete(userId, request.sessionId, now);
    if (deletion === "not_found") throw new AssistantSessionNotFoundError();
    return {status: "session_deleted", sessionId: request.sessionId, physicalDeletion: deletion};
  }

  try {
    const loadedSession = await dependencies.sessions.load(userId, request.sessionId);
    if (loadedSession === null || !isSessionAvailable(loadedSession, now)) {
      throw new AssistantSessionNotFoundError();
    }
    const stored = safeStoredRecommendation(loadedSession.lastRecommendation);
    const refreshRequired = stored.refreshRequired;
    const session = {...loadedSession, lastRecommendation: stored.recommendation};
    if (session.revision !== request.expectedRevision) {
      throw new AssistantSessionConflictError(
        "The conversation was updated by another request.",
      );
    }
    const historyTarget = parseHistoryQuestion(request.message);
    if (historyTarget !== null &&
        !isRecommendationReference(loadedSession.lastRecommendation)) {
      const body: SessionTurnResponseBody = {
        status: "clarification",
        question: "I can't safely identify that earlier recommendation. Please ask for new recommendations.",
        issues: [],
      };
      const provisional = {...body, session: summary({...session, revision: session.revision + 1})} as AssistantTurnResponse;
      const committed = await dependencies.sessions.commit(userId, session.sessionId, {
        expectedRevision: request.expectedRevision, state: session.state,
        lastRecommendation: null, userMessage: request.message,
        assistantMessage: assistantMessage(provisional), responseKind: provisional.status, now,
      });
      return {...body, session: summary(committed)} as AssistantTurnResponse;
    }
    if (historyTarget !== null && dependencies.history !== undefined &&
        isRecommendationReference(loadedSession.lastRecommendation)) {
      const profileHalal = await halalPreference(userId, dependencies);
      const result = await answerHistoryQuestion(loadedSession.lastRecommendation,
        historyTarget, dependencies.history, now);
      const ambiguous = "name" in historyTarget && historyTarget.intentAmbiguous === true;
      const currentExplanation = result.place && !ambiguous ?
        currentFollowupExplanation(result, request.message,
          profileHalal || session.state.hard.halalRequired === true || /\bhalal\b/i.test(request.message)) : null;
      const body: SessionTurnResponseBody = result.place === undefined ? {
        status: "clarification", question: result.problem ?? "Which restaurant do you mean?", issues: [],
      } : ambiguous ? {
        status: "clarification",
        question: "Would you like current details about that previous restaurant, or new recommendations? Please include the restaurant name.",
        issues: [],
      } : currentExplanation === null ? {
        status: "clarification", question: result.problem ?? "Which restaurant do you mean?", issues: [],
      } : {
        status: "explanation",
        explanation: currentExplanation,
      };
      const provisional = {...body, session: summary({...session, revision: session.revision + 1})} as AssistantTurnResponse;
      const committed = await dependencies.sessions.commit(userId, session.sessionId, {
        expectedRevision: request.expectedRevision, state: session.state,
        lastRecommendation: loadedSession.lastRecommendation, userMessage: request.message,
        assistantMessage: assistantMessage(provisional), responseKind: provisional.status, now,
        ...(body.status === "explanation" && result.place ? {followupReference: {
          placeId: result.place.id, generationId: loadedSession.lastRecommendation.generationId,
          recommendationMessageId: loadedSession.lastRecommendation.messageId,
        }} : {}),
      });
      return {...body, session: summary(committed)} as AssistantTurnResponse;
    }
    const loadedProfile = await dependencies.recommendation.loadProfile(userId);
    const profile = parseSavedProfilePreferences(loadedProfile);
    const interpretation = await interpretWithDeadline(
      dependencies,
      request.message,
      session,
    );
    let reduced;
    try {
      reduced = reduceAssistantConversation(session.state, interpretation, {
        profileHalalRequired: profile.halalRequired === true,
      });
    } catch (error) {
      if (!(error instanceof AssistantConversationConflictError)) throw error;
      const body: SessionTurnResponseBody = {
        status: "clarification",
        question: "Those importance preferences conflict. Which criterion should take priority?",
        issues: [{
          code: "priority_conflict",
          message: "The interpreted AHP relationships cannot all be true.",
          fields: ["ahp_priorities"],
        }],
      };
      const provisional = {
        ...body,
        session: summary({...session, revision: session.revision + 1}),
      } as AssistantTurnResponse;
      const committed = await dependencies.sessions.commit(
        userId,
        session.sessionId,
        {
          expectedRevision: request.expectedRevision,
          state: session.state,
          lastRecommendation: isRecommendationReference(loadedSession.lastRecommendation) ?
            loadedSession.lastRecommendation : null,
          userMessage: request.message,
          assistantMessage: assistantMessage(provisional),
          responseKind: provisional.status,
          now,
        },
      );
      return {...body, session: summary(committed)} as AssistantTurnResponse;
    }

    let responseWithoutSession: SessionTurnResponseBody;
    const nextState = reduced.state;
    let lastRecommendation = isRecommendationReference(loadedSession.lastRecommendation) ?
      loadedSession.lastRecommendation : null;
    if (reduced.kind === "clarification_required") {
      responseWithoutSession = {
        status: "clarification",
        question: reduced.question,
        issues: [...reduced.ambiguities, ...reduced.contradictions],
      };
    } else if (reduced.kind === "explanation") {
      const explanation = refreshRequired ? null :
        buildGroundedExplanation(reduced.target, session.lastRecommendation);
      responseWithoutSession = explanation === null ? {
        status: "clarification",
        question: refreshRequired ?
          "I can't access the details of those earlier recommendations. Ask me for new recommendations and I can explain those results." :
          "Which restaurant from the latest recommendations do you mean?",
        issues: [],
      } : {status: "explanation", explanation};
    } else if (interpretation.intent === "reset") {
      responseWithoutSession = {
        status: "clarification",
        question: "Your chat preferences are cleared. What would you like to eat?",
        issues: [],
      };
      lastRecommendation = null;
    } else if (request.origin === undefined &&
        nextState.locationQuery === undefined) {
      responseWithoutSession = {
        status: "clarification",
        question: "Which location should I search around?",
        issues: [{
          code: "search_origin_required",
          message: "A current or selected search location is required.",
          fields: ["location_query"],
        }],
      };
    } else {
      let effectiveOrigin = request.origin;
      let locationClarification: SessionTurnResponseBody | null = null;
      if (nextState.locationQuery !== undefined) {
        const resolved = await resolveLocationWithDeadline(
          nextState.locationQuery,
          dependencies,
        );
        if (resolved.status === "resolved") {
          effectiveOrigin = resolved.origin;
        } else {
          locationClarification = {
            status: "clarification",
            question: resolved.status === "ambiguous" ?
              `I found more than one match for ${nextState.locationQuery}. Which area do you mean?` :
              `I could not confirm ${nextState.locationQuery} in Malaysia. Which nearby area should I use?`,
            issues: [{
              code: resolved.status === "ambiguous" ?
                "ambiguous_location" : "location_not_found",
              message: "The named search location could not be resolved uniquely.",
              fields: ["location_query"],
            }],
          };
        }
      }
      if (locationClarification !== null) {
        responseWithoutSession = locationClarification;
      } else {
        if (effectiveOrigin === undefined) {
          throw new AssistantRequestValidationError(
            "A valid search origin is required.",
          );
        }
        const internal = await orchestrateRecommendation(userId, {
          mode: "ai",
          origin: effectiveOrigin,
          chatbot: reduced.chatbot,
          ...(nextState.searchQuery === undefined ? {} : {
            searchQuery: nextState.searchQuery,
          }),
        }, {
          ...dependencies.recommendation,
          loadProfile: async () => loadedProfile,
        });
        const recommendation = toPublicRecommendationResponse(internal, true);
        lastRecommendation = createRecommendationReference(recommendation);
        if (recommendation.status === "priority_conflict") {
          responseWithoutSession = {
            status: "priority_conflict",
            recommendation,
            notices: reduced.notices,
          };
        } else if (recommendation.status === "ahp_solver_failure" ||
            recommendation.status === "ahp_validation_failure") {
          responseWithoutSession = {
            status: "controlled_error",
            error: {
              code: recommendation.status,
              message: recommendation.error?.message ??
                "The recommendation priorities could not be validated.",
            },
          };
        } else {
          responseWithoutSession = {
            status: recommendation.status === "no_eligible_candidates" ?
              "no_results" : "recommendation",
            recommendation,
            notices: reduced.notices,
          };
        }
      }
    }

    const provisional = {
      ...responseWithoutSession,
      session: summary({...session, revision: session.revision + 1}),
    } as AssistantTurnResponse;
    const committed = await dependencies.sessions.commit(
      userId,
      session.sessionId,
      {
        expectedRevision: request.expectedRevision,
        state: nextState,
        lastRecommendation,
        userMessage: request.message,
        assistantMessage: assistantMessage(provisional),
        responseKind: provisional.status,
        now,
      },
    );
    // Phase 3F.2B: the exact message and generation this turn committed, so
    // the client can later ask the server to resolve it for Group Dining.
    // Only for "recommendation" turns, whose message stores its Place IDs.
    const committedReference = committed.lastRecommendation;
    const exact = dependencies.historyReferences === true &&
      provisional.status === "recommendation" && lastRecommendation !== null &&
      isRecommendationReference(committedReference) &&
      committedReference.generationId === lastRecommendation.generationId &&
      committedReference.messageId === lastRecommendation.messageId ?
      {recommendationReference: {messageId: committedReference.messageId,
        generationId: committedReference.generationId}} : {};
    return {...responseWithoutSession, ...exact, session: summary(committed)} as
      AssistantTurnResponse;
  } catch (error) {
    return mapFailure(error);
  }
}
