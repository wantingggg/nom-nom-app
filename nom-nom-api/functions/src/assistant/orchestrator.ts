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
  AssistantClientContext,
  AssistantConversationContext,
  AssistantConversationState,
  AssistantFollowup,
  AssistantGroundedExplanation,
  AssistantInterpretation,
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
  cloneState,
  conversationChatbotPreferences,
  interpreterState,
  reduceAssistantConversation,
} from "./reducer.js";
import {conversationReply, ratingOrReviewsAnswer, smallTalkTopic} from "./conversation-replies.js";
import {compareWithFreshDetails, earlierSegments, firstDisplay, firstShown, groupRanks, ListSegment, nextBatch, referencePlaceIds, resolveReferences, shownEntries, shownListFor} from "./shown-list.js";
import {NamedLocationResolver} from "./location-resolver.js";
import {
  AssistantHistoryMessage,
  AssistantHistoryPage,
  AssistantSessionCommit,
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
import {createRecommendationReference, isRecommendationReference, RecommendationReference} from "./recommendation-reference.js";
import {answerHistoryQuestion, CurrentPlace, currentPlaceFacts, directHistoryTarget, HistoryDependencies} from "./history-followup.js";
import {randomUUID} from "node:crypto";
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
  client?: AssistantClientContext;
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

function searchOrigin(value: unknown): SearchOrigin {
  try {
    return validateRecommendationCallableRequest({mode: "ai", origin: value}).origin;
  } catch (error) {
    throw new AssistantRequestValidationError(
      error instanceof Error ? error.message : "origin is invalid.",
    );
  }
}

function clientContext(value: unknown): AssistantClientContext {
  const raw = object(value, "client");
  strictKeys(raw, ["generationId", "searchOrigin", "currentLocation"]);
  if (raw.generationId !== undefined && (typeof raw.generationId !== "string" ||
      !/^[A-Za-z0-9_-]{5,100}$/.test(raw.generationId))) {
    throw new AssistantRequestValidationError("client.generationId is invalid.");
  }
  let currentLocation: AssistantClientContext["currentLocation"];
  if (raw.currentLocation !== undefined) {
    const point = object(raw.currentLocation, "client.currentLocation");
    strictKeys(point, ["latitude", "longitude"]);
    const {latitude, longitude} = searchOrigin({source: "gps", ...point});
    currentLocation = {latitude, longitude};
  }
  return {
    ...(raw.generationId === undefined ? {} : {generationId: raw.generationId as string}),
    ...(raw.searchOrigin === undefined ? {} : {searchOrigin: searchOrigin(raw.searchOrigin)}),
    ...(currentLocation === undefined ? {} : {currentLocation}),
  };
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
    "action", "sessionId", "expectedRevision", "message", "origin", "client",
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
  const origin = raw.origin === undefined ? undefined : searchOrigin(raw.origin);
  return {
    action: "turn",
    sessionId: sessionId(raw.sessionId),
    expectedRevision: raw.expectedRevision,
    message: raw.message.trim(),
    ...(origin === undefined ? {} : {origin}),
    ...(raw.client === undefined ? {} : {client: clientContext(raw.client)}),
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
  context: AssistantConversationContext,
) {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      interpretAssistantMessage(dependencies.transport, {
        message,
        state: interpreterState(session.state),
        language: "en",
        // Never restaurant names or Place IDs; references resolve locally.
        grounding: {restaurants: []},
        context,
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

/** Stored for every comparison or details answer. Never change this text: it identifies saved messages. */
const followupReviewed = "Earlier recommendations were reviewed.";
/**
 * Shown in history instead of answers that are not stored. They cover one or
 * several restaurants, because a saved answer does not record which.
 */
export const earlierAnswerText = {
  followup: "We looked at some recommendations together earlier. The original details are no longer available, but I'd be happy to help you look at them again or compare them using the latest information. Just tell me which places you have in mind.",
  restaurant: "We looked at this restaurant together earlier. I can't show its details here right now, but I'd be happy to help with the latest information. Just tell me which place you have in mind.",
  explanation: "I explained something for you here earlier. The original answer is no longer available, but just ask me again and I'll be happy to help.",
} as const;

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
    case "followup": return followupReviewed;
    case "more_results": return "More restaurant recommendations are ready.";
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
      "Here's what I can tell you right now.",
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
  const {followupReference, messageId, recommendationGenerationId, recommendationPlaces, recommendationRanks, recommendationShown, ...base} = message;
  void messageId; void recommendationGenerationId; void recommendationPlaces; void recommendationRanks; void recommendationShown;
  const text = safeHistoryText(message.role, message.text);
  if (message.role !== "assistant" || message.responseKind !== "explanation") {
    return {...base, text: message.role === "assistant" && text === followupReviewed ? earlierAnswerText.followup : text,
      createdAt: message.createdAt.toISOString()};
  }
  const currentReference = context.session.lastRecommendation;
  const matchesCurrent = isStoredFollowupReference(followupReference) && isRecommendationReference(currentReference) &&
    currentReference.generationId === followupReference?.generationId &&
    currentReference.messageId === followupReference?.recommendationMessageId &&
    [...currentReference.mainPlaceIds, ...currentReference.alternativePlaceIds].includes(followupReference.placeId);
  if (!isStoredFollowupReference(followupReference) || !context.history || !group ||
      !isRecommendationMessage(group, followupReference.recommendationMessageId) ||
      (group.recommendationGenerationId !== followupReference.generationId && !matchesCurrent) || Date.now() >= context.deadline) {
    return {...base, text: isStoredFollowupReference(followupReference) ? earlierAnswerText.restaurant : earlierAnswerText.explanation,
      createdAt: message.createdAt.toISOString()};
  }
  const reference = {kind: "recommendation_reference" as const, version: 1 as const,
    generationId: followupReference.generationId, messageId: followupReference.recommendationMessageId,
    mainPlaceIds: [followupReference.placeId], alternativePlaceIds: []};
  const result = await answerHistoryQuestion(reference, {ordinal: 1}, context.history, context.now);
  const explanation = currentFollowupExplanation(result, prompt, context.profileHalal || context.session.state.hard.halalRequired === true || /\bhalal\b/i.test(prompt));
  return {...base, text: explanation?.title ?? earlierAnswerText.restaurant,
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
  if (places === undefined || message.recommendationGenerationId === undefined ||
      places.generationId !== message.recommendationGenerationId) return {status: "unavailable"};
  // A full list that did not show its first five returns only what it showed.
  const shown = message.recommendationShown;
  const pick = (ids: string[], ranks: number[] | undefined) => ranks === undefined ? [...ids] :
    ranks.flatMap((rank) => ids[rank - 1] ?? []);
  const ranks = shown ?? message.recommendationRanks;
  return {status: "available", generationId: places.generationId,
    mainPlaceIds: pick(places.mainPlaceIds, shown?.main),
    alternativePlaceIds: pick(places.alternativePlaceIds, shown?.alternative),
    ...(ranks ? {mainRanks: ranks.main, alternativeRanks: ranks.alternative} : {})};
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

const reviewsOrRatingQuestion = "Just to check, do you mean the highest rating or the most reviews?";
const emptySearchQuestion = "Your last search didn't find any restaurants, so I don't have a list to look at yet. Shall we try a different cuisine, budget or area?";

/** The user asks about their own position, so a named area no longer applies. */
const nearUserPattern = /\b(?:near(?:by|er|est)?|close(?:r|st)?|around|beside)(?: to)? (?:me|my (?:current )?(?:location|place|position))\b|\b(?:my current location|where i am)\b/i;

/** Facts for the interpreter; a missing previous message never fails a turn. */
async function conversationContext(
  userId: string,
  session: AssistantSessionRecord,
  reference: RecommendationReference | null,
  dependencies: AssistantOrchestratorDependencies,
): Promise<AssistantConversationContext> {
  let previousUserMessage: string | null = null;
  if (session.revision > 0) {
    try {
      const page = await dependencies.sessions.loadTurnRange(
        userId, session.sessionId, session.revision, session.revision);
      previousUserMessage = page.turns[0]?.messages[0].text.slice(0, 300) ?? null;
    } catch (_) {
      previousUserMessage = null;
    }
  }
  const list = reference === null ? null : shownListFor(reference, session.state);
  const segments = list === null ? [] : [...list.previous ?? [], list];
  return {
    recommendationList: {
      shownCount: segments.reduce((sum, item) => sum + item.shown.length, 0),
      batchCount: segments.reduce((sum, item) => sum + item.batchSizes.length, 0),
      lastSearchWasEmpty: reference !== null && referencePlaceIds(reference).length === 0,
    },
    previousUserMessage,
    pendingQuestion: session.state.pending ?? null,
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
    const reference = isRecommendationReference(loadedSession.lastRecommendation) ?
      loadedSession.lastRecommendation : null;
    const client = (request as ValidatedTurnRequest).client;
    /** Saves the turn and answers it; a pending question lasts one turn. */
    const finish = async (
      body: SessionTurnResponseBody,
      saved: Partial<Pick<AssistantSessionCommit, "state" | "assistantMessage" | "responseKind" |
        "followupReference" | "batch" | "shownRanks">> & {
          pending?: AssistantConversationState["pending"];
          pendingTarget?: AssistantConversationState["pendingTarget"];
          newReference?: RecommendationReference;
        } = {},
    ): Promise<AssistantTurnResponse> => {
      const {pending, pendingTarget, newReference, ...rest} = saved;
      const state = cloneState(rest.state ?? session.state);
      const committed = await dependencies.sessions.commit(userId, session.sessionId, {
        expectedRevision: request.expectedRevision,
        lastRecommendation: newReference ?? reference, userMessage: request.message,
        assistantMessage: assistantMessage({...body, session: summary(session)} as AssistantTurnResponse),
        responseKind: body.status, now, ...rest,
        state: {...state, ...(pending === undefined ? {} : {pending}),
          ...(pendingTarget === undefined ? {} : {pendingTarget})},
      });
      return {...body, session: summary(committed)} as AssistantTurnResponse;
    };
    const ask = (question: string, pending?: AssistantConversationState["pending"],
      pendingTarget?: AssistantConversationState["pendingTarget"]) =>
      finish({status: "clarification", question, issues: []}, {pending, pendingTarget});
    const say = (text: string) => finish(
      {status: "clarification", question: text, issues: []}, {assistantMessage: text},
    );

    /** Everything shown for this search, as stored Place IDs in order. */
    const shownSegments = async (): Promise<{segments: ListSegment[]; complete: boolean}> => {
      if (reference === null || list === null) return {segments: [], complete: true};
      const earlier = list.previous ?? [];
      const stored = earlier.length === 0 ? new Map<string, AssistantStoredMessage>() :
        await dependencies.sessions.loadMessagesByIds(userId, session.sessionId, earlier.map((item) => item.messageId));
      const segments = earlier.flatMap((item): ListSegment[] => {
        const places = stored.get(item.messageId)?.message.recommendationPlaces;
        if (places?.generationId !== item.generationId) return [];
        const ids = [...places.mainPlaceIds, ...places.alternativePlaceIds];
        return item.shown.every((position) => position < ids.length) ? [{generationId: item.generationId,
          placeIds: item.shown.map((position) => ids[position]), batchSizes: item.batchSizes}] : [];
      });
      return {complete: segments.length === earlier.length, segments: [...segments,
        {generationId: reference.generationId, batchSizes: list.batchSizes,
          placeIds: list.shown.map((position) => referencePlaceIds(reference)[position])}]};
    };
    /** One restaurant of the shown list, from current details only. */
    const answerFromFreshDetails = async (target: {ordinal: number} | {name: string; intentAmbiguous?: boolean}): Promise<AssistantTurnResponse> => {
      if (reference === null || dependencies.history === undefined) {
        return await ask("Sorry, I can't load those restaurant details right now. You can ask me for new recommendations instead.");
      }
      const profileHalal = await halalPreference(userId, dependencies);
      const {segments} = await shownSegments();
      const shown: RecommendationReference = {...reference, alternativePlaceIds: [],
        mainPlaceIds: [...new Set(segments.flatMap((segment) => segment.placeIds))]};
      const result = await answerHistoryQuestion(shown, target, dependencies.history, now);
      const explanation = result.place ? currentFollowupExplanation(result, request.message,
        profileHalal || session.state.hard.halalRequired === true || /\bhalal\b/i.test(request.message)) : null;
      if (explanation === null || result.place === undefined) {
        return await ask(result.problem ?? "Which restaurant do you mean?");
      }
      // History can rebuild the answer only for the current reference.
      return referencePlaceIds(reference).includes(result.place.id) ?
        await finish({status: "explanation", explanation}, {followupReference: {
          placeId: result.place.id, generationId: reference.generationId,
          recommendationMessageId: reference.messageId,
        }}) : await finish({status: "explanation", explanation},
          {assistantMessage: followupReviewed, responseKind: "followup"});
    };

    const topic = smallTalkTopic(request.message, session.state.pending !== undefined);
    if (topic !== null) return await say(conversationReply(topic, session.revision));

    const list = reference === null ? null : shownListFor(reference, session.state);
    /** The app still holds the details of exactly this list. */
    const isLive = reference !== null && client?.generationId === reference.generationId;
    const historyTarget = directHistoryTarget(request.message);
    if (historyTarget !== null && reference === null) {
      return await ask("I can't tell which earlier recommendation that was. Shall we look for some new recommendations?");
    }
    if (historyTarget !== null && reference !== null && list !== null &&
        (dependencies.history !== undefined || isLive)) {
      const halal = /\bhalal\b/i.test(request.message);
      if (isLive && !halal && "ordinal" in historyTarget) {
        return await finish({status: "followup", followup: {
          intent: "details", metric: null, scope: "shown",
          references: [{kind: "position", index: historyTarget.ordinal, from: "start"}],
          distanceFrom: "unspecified",
          aspect: /\b(why|rank|match|score)\b/i.test(request.message) ? "reason" : "about",
          refersToShownList: true, widerArea: false,
        }});
      }
      if (dependencies.history !== undefined) {
        return await answerFromFreshDetails(historyTarget);
      }
    }

    const loadedProfile = await dependencies.recommendation.loadProfile(userId);
    const profile = parseSavedProfilePreferences(loadedProfile);

    /** Resolves the origin and runs the unchanged recommendation engine once. */
    const search = async (
      state: AssistantConversationState,
      chatbot: ReturnType<typeof conversationChatbotPreferences>,
      options: {origin?: SearchOrigin; continuation?: RecommendationOrchestratorDependencies["continuation"]} = {},
    ): Promise<{clarification: SessionTurnResponseBody} | {recommendation: PublicRecommendationResponse}> => {
      let effectiveOrigin = options.origin ?? request.origin as SearchOrigin | undefined;
      if (options.origin === undefined && state.locationQuery !== undefined) {
        const resolved = await resolveLocationWithDeadline(state.locationQuery, dependencies);
        if (resolved.status !== "resolved") {
          return {clarification: {
            status: "clarification",
            question: resolved.status === "ambiguous" ?
              `I found more than one place called ${state.locationQuery}. Which area do you mean?` :
              `I couldn't find ${state.locationQuery} in Malaysia. Is there a nearby area I could use?`,
            issues: [{
              code: resolved.status === "ambiguous" ?
                "ambiguous_location" : "location_not_found",
              message: "The named search location could not be resolved uniquely.",
              fields: ["location_query"],
            }],
          }};
        }
        effectiveOrigin = resolved.origin;
      }
      if (effectiveOrigin === undefined) {
        throw new AssistantRequestValidationError("A valid search origin is required.");
      }
      const internal = await orchestrateRecommendation(userId, {
        mode: "ai",
        origin: effectiveOrigin,
        chatbot,
        ...(state.searchQuery === undefined ? {} : {searchQuery: state.searchQuery}),
      }, {
        ...dependencies.recommendation,
        loadProfile: async () => loadedProfile,
        ...(options.continuation === undefined ? {} : {continuation: options.continuation}),
      });
      return {recommendation: toPublicRecommendationResponse(internal, true)};
    };

    /** More options: the rest of this list first, then one further search. */
    const moreOptions = async (widerArea: boolean, requested?: number): Promise<AssistantTurnResponse | "search"> => {
      if (reference === null || list === null) return "search";
      const ids = referencePlaceIds(reference);
      if (ids.length === 0) return await ask(emptySearchQuestion);
      if (client === undefined) {
        // Apps from before this feature cannot show a further batch.
        return await ask("This version of the app can't show more from this list. You can update it, or ask me for a different cuisine or area.");
      }
      const next = widerArea ? null : nextBatch(reference, list.shown, requested);
      if (next !== null) {
        const messageId = randomUUID();
        const {positions, ...batch} = next;
        return await finish({
          status: "more_results", more: next,
          ...(dependencies.historyReferences === true ?
            {recommendationReference: {messageId, generationId: next.generationId}} : {}),
        }, {
          responseKind: "recommendation",
          batch: {messageId, ...batch},
          state: {...session.state, shownList: {...list,
            shown: [...list.shown, ...positions], batchSizes: [...list.batchSizes, positions.length]}},
        });
      }
      const limitKm = session.state.hard.maxDistanceKm;
      const radiusKm = Math.max(5, session.state.soft.preferredDistanceKm ?? profile.preferredDistanceKm ?? 0);
      const widerKm = Math.min(50, radiusKm * 2);
      const exhausted = (note: string) => limitKm !== undefined ?
        {question: `${note} I kept to your ${limitKm} km limit. If you'd like more, we can change the distance, cuisine, budget or area.`} :
        widerKm <= radiusKm ? {question: `${note} If you'd like more, we can change the cuisine, budget or area.`} :
          {question: `${note} Would you like me to search a little further away, up to about ${widerKm} km? Your other preferences stay the same.`,
            pending: "wider_search" as const};
      if (widerArea && limitKm !== undefined) {
        return await ask(`Your maximum distance is ${limitKm} km. What new maximum should I use?`);
      }
      if (widerArea && widerKm <= radiusKm) {
        return await ask("I'm already searching as far as I can. If you'd like more, we can change the cuisine, budget or area.");
      }
      if (!widerArea && list.extraSearchUsed === true) {
        const {question, pending} = exhausted("Looks like we've explored all the matching options I could find.");
        return await ask(question, pending);
      }
      const liveOrigin = isLive ? client.searchOrigin : undefined;
      if (liveOrigin === undefined && request.origin === undefined && session.state.locationQuery === undefined) {
        return await ask("Where should I look? Tell me an area, or turn on location access.");
      }
      const state = cloneState(session.state);
      if (widerArea) state.soft.preferredDistanceKm = widerKm;
      const shownIds = (await shownSegments()).segments.flatMap((segment) => segment.placeIds);
      const found = await search(state, conversationChatbotPreferences(state), {
        origin: liveOrigin,
        continuation: {
          // Hidden places may return only when the user widened the area early.
          excludePlaceIds: [...new Set([...shownIds, ...(widerArea ? [] : ids)])],
          additional: !widerArea,
        },
      });
      if ("clarification" in found) return await finish(found.clarification);
      const recommendation = found.recommendation;
      const newReference = createRecommendationReference(recommendation);
      const used = {...list, extraSearchUsed: true as const};
      if (newReference === null || recommendation.error !== null || referencePlaceIds(newReference).length === 0) {
        const {question, pending} = widerArea ?
          {question: `I looked up to about ${widerKm} km away and found nothing new that fits your preferences. We could try a different cuisine, budget or area.`, pending: undefined} :
          exhausted("I took another look and found nothing new that fits your preferences.");
        return await finish({status: "clarification", question, issues: []},
          {state: {...session.state, shownList: used}, pending});
      }
      const display = requested === undefined ? undefined : firstDisplay(recommendation, undefined, requested);
      state.shownList = {...firstShown(newReference, display), extraSearchUsed: true,
        previous: earlierSegments(reference, list)};
      const committed = await finish({
        status: "recommendation", recommendation, notices: [],
        additionalSearch: widerArea ? "wider_area" : "same_area",
        ...(display === undefined ? {} : {display}),
        ...(dependencies.historyReferences === true ? {recommendationReference: {
          messageId: newReference.messageId, generationId: newReference.generationId}} : {}),
      }, {state, newReference, ...(display === undefined ? {} : {shownRanks: groupRanks(newReference, state.shownList.shown)})});
      return committed;
    };

    const answerFollowup = async (
      intent: string, asked: AssistantFollowup,
    ): Promise<AssistantTurnResponse | "search"> => {
      if (intent === "more") return await moreOptions(asked.widerArea, asked.count);
      if (asked.metric === "reviews_or_rating") {
        // A typed name is not kept here, so that answer is interpreted instead.
        const named = asked.references.some((item) => item.kind === "name");
        return await ask(reviewsOrRatingQuestion, "reviews_or_rating", reference === null || named ?
          undefined : {scope: asked.scope, references: asked.references});
      }
      if (reference === null) {
        return intent === "compare" && !asked.refersToShownList &&
          asked.references.length === 0 && asked.scope === "shown" ? "search" :
          await ask("I haven't shown you any restaurants in this chat yet. Shall I find some for you?");
      }
      const kind = intent === "compare" ? "compare" as const : "details" as const;
      const empty = referencePlaceIds(reference).length === 0;
      if (isLive || (client !== undefined && asked.scope === "previous_search")) {
        return await finish({status: "followup", followup: {...asked, intent: kind}});
      }
      if (empty) return await ask(emptySearchQuestion);
      if (asked.scope === "previous_search") {
        return await ask("In an earlier chat I can only look at the latest list. You can ask about that one, or start a new search.");
      }
      if (dependencies.history === undefined) {
        return await ask("Sorry, I can't load those restaurant details right now. You can ask me for new recommendations instead.");
      }
      const {segments, complete} = await shownSegments();
      const scopeNote = complete ? [] :
        ["Part of the original list is no longer available, so this covers only the rest."];
      if (kind === "details" && asked.references.length === 1) {
        const [wanted] = asked.references;
        if (wanted.kind === "name") return await answerFromFreshDetails({name: wanted.text});
        const resolved = resolveReferences(shownEntries(segments), asked);
        if ("problem" in resolved) return await ask(resolved.problem);
        if (resolved.entries.length === 1) {
          return await answerFromFreshDetails({ordinal: resolved.entries[0].position});
        }
      }
      const result = await compareWithFreshDetails(segments,
        {...asked, metric: kind === "details" ? "overview" : asked.metric},
        dependencies.history, client?.currentLocation);
      return "problem" in result ? await ask(result.problem) : await finish({
        status: "explanation",
        explanation: {...result.explanation, points: [...result.explanation.points, ...scopeNote]},
      }, {assistantMessage: followupReviewed, responseKind: "followup"});
    };

    // A plain "rating" or "reviews" answers the question just asked about the
    // same restaurants, so it needs no interpreter. Anything else does.
    const target = session.state.pending === "reviews_or_rating" ? session.state.pendingTarget : undefined;
    const metric = target === undefined ? null : ratingOrReviewsAnswer(request.message);
    const interpretation: AssistantInterpretation = target !== undefined && metric !== null ? {
      schemaVersion: 1, language: "en", intent: "compare", operations: [], ambiguities: [],
      contradictions: [], clarificationQuestion: null, explanationTarget: null,
      followup: {...target, metric, distanceFrom: "unspecified", aspect: "about", refersToShownList: true, widerArea: false},
    } : await interpretWithDeadline(
      dependencies,
      request.message,
      session,
      await conversationContext(userId, session, reference, dependencies),
    );
    const replaced = interpretation.operations.some((item) =>
      item.field === "location_query" && (item.kind === "set" || item.kind === "replace"));
    const nearUser = !replaced && nearUserPattern.test(request.message);
    const followup = interpretation.followup;
    const needsClarification = interpretation.ambiguities.length > 0 ||
      interpretation.contradictions.length > 0;
    let searchInterpretation = interpretation;
    let answerFocus = interpretation.answerFocus === "overview" ? undefined : interpretation.answerFocus;
    if (!needsClarification && interpretation.intent === "converse") {
      return await say(conversationReply(interpretation.topic ?? "off_topic", session.revision));
    }
    if (!needsClarification && followup !== undefined) {
      const answer = await answerFollowup(interpretation.intent, followup);
      if (answer !== "search") return answer;
      // Nothing has been shown yet, so find restaurants and answer from them.
      searchInterpretation = {...interpretation, intent: "recommend"};
      answerFocus = followup.metric === "overview" ? undefined : followup.metric ?? undefined;
    }
    if (answerFocus === "reviews_or_rating" && !needsClarification) {
      return await ask(reviewsOrRatingQuestion, "reviews_or_rating");
    }
    let reduced;
    try {
      reduced = reduceAssistantConversation(session.state, searchInterpretation, {
        profileHalalRequired: profile.halalRequired === true,
      });
    } catch (error) {
      if (!(error instanceof AssistantConversationConflictError)) throw error;
      const body: SessionTurnResponseBody = {
        status: "clarification",
        question: "Those priorities pull in different directions. Which one matters most to you?",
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
    let shownRanks: AssistantSessionCommit["shownRanks"];
    const nextState = reduced.state;
    if (reduced.kind === "applied" && nearUser) delete nextState.locationQuery;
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
        question: "All cleared, we're starting fresh! What would you like to eat?",
        issues: [],
        conversationReset: true,
      };
      lastRecommendation = null;
    } else if (request.origin === undefined &&
        nextState.locationQuery === undefined) {
      responseWithoutSession = {
        status: "clarification",
        question: nearUser ?
          "I can't see your current location right now. Could you check your location access, or tell me an area to search around?" :
          "Where should I look? Tell me an area, or turn on location access.",
        issues: [{
          code: "search_origin_required",
          message: "A current or selected search location is required.",
          fields: ["location_query"],
        }],
      };
    } else {
      const found = await search(nextState, reduced.chatbot);
      if ("clarification" in found) {
        responseWithoutSession = found.clarification;
      } else {
        const recommendation = found.recommendation;
        lastRecommendation = createRecommendationReference(recommendation);
        delete nextState.shownList;
        // Only an app that can show the answer separately gets one.
        const display = answerFocus === undefined || client === undefined || lastRecommendation === null ?
          undefined : firstDisplay(recommendation, answerFocus);
        if (lastRecommendation !== null) {
          nextState.shownList = firstShown(lastRecommendation, display);
          if (display?.answer.length) shownRanks = groupRanks(lastRecommendation, nextState.shownList.shown);
        }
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
            ...(answerFocus === undefined || client === undefined ? {} : {answerFocus}),
            ...(display === undefined ? {} : {display}),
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
        ...(shownRanks === undefined ? {} : {shownRanks}),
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
