import {
  AhpPriorityStatement,
  ChatbotPreferences,
  CuisineId,
  SearchOrigin,
} from "../recommendation/contracts.js";
import {ConversationTopic} from "./conversation-replies.js";
import {PublicRecommendationResponse}
  from "../recommendation/public-response.js";

export const assistantIntentKinds = [
  "recommend",
  "refine",
  "explain",
  "reset",
  "clarify",
  "converse",
  "compare",
  "details",
  "more",
] as const;

export type AssistantIntent = typeof assistantIntentKinds[number];
export type AssistantOperationKind = "set" | "replace" | "remove" | "keep";

export type AssistantPreferenceField =
  | "soft_cuisines"
  | "soft_budget_myr"
  | "soft_preferred_distance_km"
  | "soft_price_preference"
  | "soft_distance_preference"
  | "hard_cuisines"
  | "hard_budget"
  | "hard_max_distance_km"
  | "hard_minimum_rating"
  | "hard_halal_required"
  | "hard_open_now_required"
  | "ahp_priorities"
  | "location_query"
  | "search_query";

export interface HardCuisineValue {
  cuisineIds: CuisineId[];
  matchMode: "any" | "all";
}

export interface HardBudgetValue {
  amountMyr: number;
  mode: "flexible" | "strict";
}

export type AssistantOperationValue =
  | CuisineId[]
  | number
  | boolean
  | "lower"
  | "closer"
  | HardCuisineValue
  | HardBudgetValue
  | AhpPriorityStatement[]
  | string;

export interface AssistantPreferenceOperation {
  kind: AssistantOperationKind;
  field: AssistantPreferenceField;
  value?: AssistantOperationValue;
  evidenceText?: string;
}

export interface AssistantInterpretationIssue {
  code: string;
  message: string;
  fields: AssistantPreferenceField[];
}

export type AssistantExplanationTarget =
  | {kind: "restaurant_reason"; placeId: string}
  | {kind: "match_score"; placeId?: string}
  | {kind: "ranking_method"}
  | {kind: "evidence_limit"; topic: "price" | "halal" | "opening_hours"};

export const comparisonMetrics = [
  "most_reviews",
  "highest_rating",
  "nearest",
  "cheapest",
  "best_match",
  "reviews_or_rating",
  "overview",
] as const;

export type ComparisonMetric = typeof comparisonMetrics[number];

/** One of the five-card batches: relative, or its number in this list. */
export type ShownBatch = "latest" | "previous" | number;

/**
 * What the user pointed at, in their own terms. Never a Place ID or a Google
 * name: the app or backend resolves it against the restaurants it has shown.
 */
export type ShownReference =
  | {
    kind: "position";
    index: number;
    from: "start" | "end";
    batch?: ShownBatch;
  }
  | {
    kind: "range";
    count: number;
    from: "start" | "end";
    batch?: ShownBatch;
  }
  | {kind: "name"; text: string};

export const followupScopes = [
  "shown", "latest_batch", "previous_batch", "previous_search",
] as const;

export interface AssistantFollowup {
  metric: ComparisonMetric | null;
  scope: typeof followupScopes[number];
  /** Empty means everything in the scope. */
  references: ShownReference[];
  distanceFrom: "user" | "search_area" | "unspecified";
  aspect: "about" | "reason";
  /** The user clearly means restaurants already shown ("which of these"). */
  refersToShownList: boolean;
  /** Only for "more": the user agreed to look further away. */
  widerArea: boolean;
  /** Only for "more": how many the user asked for, when they said. */
  count?: number;
}

export interface AssistantInterpretation {
  schemaVersion: 1;
  language: "en";
  intent: AssistantIntent;
  operations: AssistantPreferenceOperation[];
  ambiguities: AssistantInterpretationIssue[];
  contradictions: AssistantInterpretationIssue[];
  clarificationQuestion: string | null;
  explanationTarget: AssistantExplanationTarget | null;
  /** Present only for "compare", "details" and "more". */
  followup?: AssistantFollowup;
  /** Present only for "converse". */
  topic?: ConversationTopic;
  /** For a search that asks one question ("the best rated ramen near me"). */
  answerFocus?: ComparisonMetric;
}

/** An earlier, separately ranked part of the same list. */
export interface ShownListSegment {
  messageId: string;
  generationId: string;
  shown: number[];
  batchSizes: number[];
}

/**
 * Which restaurants of the current recommendation reference the user has
 * seen. Positions and Nom Nom's own ids only: the Place IDs stay in the
 * reference.
 */
export interface ShownListState {
  generationId: string;
  /** 0-based positions in the reference (main, then alternatives). */
  shown: number[];
  /** How many of `shown` each batch added, in order. */
  batchSizes: number[];
  extraSearchUsed?: true;
  previous?: ShownListSegment[];
}

export type PendingQuestion = "wider_search" | "reviews_or_rating";

export interface AssistantConversationState {
  schemaVersion: 1;
  revision: number;
  soft: {
    cuisineIds?: CuisineId[];
    budgetMyr?: number;
    preferredDistanceKm?: number;
    preferLowerPrice?: boolean;
    preferCloser?: boolean;
  };
  hard: {
    cuisine?: HardCuisineValue;
    budget?: HardBudgetValue;
    maxDistanceKm?: number;
    minimumRating?: number;
    halalRequired?: boolean;
    openNowRequired?: boolean;
  };
  ahpPriorities: AhpPriorityStatement[];
  locationQuery?: string;
  searchQuery?: string;
  shownList?: ShownListState;
  pending?: PendingQuestion;
  /** Which shown restaurants a pending "rating or reviews?" was about. */
  pendingTarget?: Pick<AssistantFollowup, "scope" | "references">;
}

export interface AssistantReducerContext {
  profileHalalRequired: boolean;
}

export type AssistantReducerResult =
  | {
    kind: "applied";
    state: AssistantConversationState;
    chatbot: ChatbotPreferences;
    effectiveHalalRequired: boolean;
    notices: string[];
  }
  | {
    kind: "clarification_required";
    state: AssistantConversationState;
    question: string;
    ambiguities: AssistantInterpretationIssue[];
    contradictions: AssistantInterpretationIssue[];
  }
  | {
    kind: "explanation";
    state: AssistantConversationState;
    target: AssistantExplanationTarget;
  };

export interface AssistantTransportInput {
  message: string;
  state: AssistantConversationState;
  language: "en";
  grounding?: AssistantGroundingContext;
  context?: AssistantConversationContext;
  signal?: AbortSignal;
}

/** Conversation facts for the model. Never Google content or Place IDs. */
export interface AssistantConversationContext {
  recommendationList: {
    shownCount: number;
    batchCount: number;
    lastSearchWasEmpty: boolean;
  };
  previousUserMessage: string | null;
  pendingQuestion: PendingQuestion | null;
}

export interface AssistantGroundingRestaurant {
  placeId: string;
  name: string | null;
}

export interface AssistantGroundingContext {
  restaurants: AssistantGroundingRestaurant[];
}

export interface AssistantInterpretationTransport {
  interpret(input: AssistantTransportInput): Promise<unknown>;
}

export interface AssistantSessionRecord {
  sessionId: string;
  title?: string;
  revision: number;
  state: AssistantConversationState;
  lastRecommendation: PublicRecommendationResponse |
    import("./recommendation-reference.js").RecommendationReference | null;
  /** Stored sequencing boundary, unvalidated; see planHistoryPage. */
  messageSequenceStartRevision?: unknown;
  createdAt: Date;
  updatedAt: Date;
  expiresAt: Date;
  /** Set when deletion was requested; the session is never usable again. */
  deletedAt?: Date;
}

export type AssistantTurnRequest =
  | {action: "rename_chat"; sessionId: string; title: string}
  | {action: "new_chat"}
  | {action: "list_chats"}
  | {action: "list_chats_page"; cursor?: string}
  | {action: "resume_chat"; sessionId: string}
  | {action: "load_messages_page"; sessionId: string; beforeTurn?: number}
  | {action: "delete_session"; sessionId: string}
  | {
    action: "turn";
    sessionId: string;
    expectedRevision: number;
    message: string;
    origin?: unknown;
    client?: AssistantClientContext;
  };

/**
 * Sent only by apps that understand follow-up responses. Identifies the live
 * list the app still holds; nothing here authorizes or is stored.
 */
export interface AssistantClientContext {
  /** Generation of the live list, when the app still holds its details. */
  generationId?: string;
  /** Where that live list was searched from. */
  searchOrigin?: SearchOrigin;
  /** A recent, accurate GPS fix of the user's own device. */
  currentLocation?: {latitude: number; longitude: number};
}

export interface AssistantSessionSummary {
  sessionId: string;
  title?: string;
  revision: number;
  updatedAt: string;
  expiresAt: string;
}

export interface AssistantSessionMessage {
  role: "user" | "assistant";
  text: string;
  createdAt: string;
  responseKind: string | null;
  explanation?: AssistantGroundedExplanation;
}

/** A message in a paged history response; ordered by (turn, turnPart). */
export interface AssistantPagedMessage extends AssistantSessionMessage {
  /** Stable Firestore message id, for de-duplication and anchoring. */
  messageId: string;
  turn: number;
  turnPart: 0 | 1;
  /**
   * "legacy_timestamp": position recovered from timestamps, not verified
   * commit order.
   */
  orderSource: "sequenced" | "legacy_timestamp";
  /**
   * Present only on the exact message that produced the session's current
   * recommendation reference.
   */
  currentRecommendation?: true;
  /**
   * Phase 3F, only when ASSISTANT_HISTORY_REFERENCES_ENABLED, and only on
   * recommendation messages: the Place IDs that this message recommended, in
   * their original order and grouping, with the message's generation. Not an
   * authorization by itself: Group Dining re-reads the stored message
   * (Phase 3F.2B). No scores, ranks or restaurant details.
   */
  historicalRecommendation?:
    | {
      status: "available";
      generationId: string;
      mainPlaceIds: string[];
      alternativePlaceIds: string[];
      /** 1-based places in the original groups, when not simply 1, 2, 3. */
      mainRanks?: number[];
      alternativeRanks?: number[];
    }
    | {status: "unavailable"};
}

/** The next cards of the current list: Place IDs only, as in history. */
export interface AssistantMoreResults {
  /** 0-based positions of these cards in the whole list. */
  positions: number[];
  generationId: string;
  mainPlaceIds: string[];
  alternativePlaceIds: string[];
  mainRanks: number[];
  alternativeRanks: number[];
}

/**
 * Which results to show first, when that is not simply the first five: 0-based
 * positions in the whole list, at most five in total.
 */
export interface AssistantFirstDisplay {
  /** Answers to the user's one question that the list would not show yet. */
  answer: number[];
  list: number[];
}

export type AssistantHistoryIncompleteReason =
  | "invalid_records"
  | "legacy_limit_exceeded";

export type AssistantTurnResponse =
  | {status: "session_renamed"; session: AssistantSessionSummary}
  | {status: "session_created"; session: AssistantSessionSummary}
  | {status: "session_list"; sessions: AssistantSessionSummary[]}
  | {
    status: "session_page";
    sessions: AssistantSessionSummary[];
    nextCursor: string | null;
  }
  | {
    status: "session_loaded";
    session: AssistantSessionSummary;
    messages: AssistantSessionMessage[];
    lastRecommendation: PublicRecommendationResponse | null;
    recommendationRefreshRequired?: boolean;
  }
  | {
    status: "message_page";
    session: AssistantSessionSummary;
    messages: AssistantPagedMessage[];
    /** beforeTurn for the next older page; null when nothing older exists. */
    olderCursor: number | null;
    historyIncomplete?: AssistantHistoryIncompleteReason;
    /** Newest page only, with the same meaning as session_loaded. */
    lastRecommendation?: PublicRecommendationResponse | null;
    recommendationRefreshRequired?: boolean;
  }
  | {
    status: "session_deleted";
    sessionId: string;
    /** "pending": hidden and closed; stored documents remain for cleanup. */
    physicalDeletion: "complete" | "pending";
  }
  | {
    status: "clarification";
    session: AssistantSessionSummary;
    question: string;
    issues: AssistantInterpretationIssue[];
    /** The user cleared the chat, so the app drops its earlier lists too. */
    conversationReset?: true;
  }
  | {
    status: "recommendation" | "no_results" | "priority_conflict";
    session: AssistantSessionSummary;
    recommendation: PublicRecommendationResponse;
    notices: string[];
    /**
     * Phase 3F.2B, only with ASSISTANT_HISTORY_REFERENCES_ENABLED and only
     * for "recommendation": the committed message and generation, which
     * Group Dining resolves server-side before any selection.
     */
    recommendationReference?: {messageId: string; generationId: string};
    /** The search was asked one question; the app answers it from the cards. */
    answerFocus?: ComparisonMetric;
    display?: AssistantFirstDisplay;
    /** A separately ranked continuation of the list already shown. */
    additionalSearch?: "same_area" | "wider_area";
  }
  | {
    /** Only for apps holding the live list, which answer from memory. */
    status: "followup";
    session: AssistantSessionSummary;
    followup: AssistantFollowup & {intent: "compare" | "details"};
  }
  | {
    status: "more_results";
    session: AssistantSessionSummary;
    more: AssistantMoreResults;
    recommendationReference?: {messageId: string; generationId: string};
  }
  | {
    status: "explanation";
    session: AssistantSessionSummary;
    explanation: AssistantGroundedExplanation;
  }
  | {
    status: "controlled_error";
    session: AssistantSessionSummary;
    error: {code: string; message: string};
  };

export interface AssistantGroundedExplanation {
  kind: AssistantExplanationTarget["kind"] | "comparison";
  title: string;
  points: string[];
  placeId: string | null;
}
