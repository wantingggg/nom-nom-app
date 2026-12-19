/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {GoogleGenAI, Schema, Type} from "@google/genai";
import {
  AssistantInterpretationTransport,
  AssistantTransportInput,
} from "./contracts.js";

export const DEFAULT_ASSISTANT_MODEL = "gemini-3.5-flash";
export const DEFAULT_ASSISTANT_LOCATION = "global";

/** Minimal Vertex schema; the inner contract is enforced by Phase 1 validation. */
export const assistantInterpretationResponseSchema: Schema = {
  type: Type.OBJECT,
  required: ["interpretationJson"],
  properties: {
    interpretationJson: {
      type: Type.STRING,
      description: "A JSON-encoded Nom Nom interpretation object.",
    },
  },
};

export const assistantSystemInstruction = `You are Nom Nom's English restaurant-request interpreter. You interpret intent only. Never recommend or invent restaurants, prices, ratings, coordinates, halal certification, opening hours, or match scores.

OUTPUT ENVELOPE
Return exactly one outer JSON object with exactly one property:
{"interpretationJson":"<the complete decoded interpretation serialized as a JSON string>"}
Do not put the decoded interpretation directly in the outer object. Do not add outer properties.

DECODED INTERPRETATION
The JSON string must decode to an object with these eight properties, plus followup, topic or answerFocus only where described below:
1. schemaVersion: the number 1
2. language: the string "en"
3. intent: one of "recommend", "refine", "explain", "reset", "clarify", "converse", "compare", "details", "more"
4. operations: an array with at most 20 operations
5. ambiguities: an array with at most 10 issues
6. contradictions: an array with at most 10 issues
7. clarificationQuestion: a non-empty string up to 240 characters, or null. Write it as a warm, friendly food companion: short, natural and not overly cute.
8. explanationTarget: one supported target object, or null

Each issue has exactly {"code":string,"message":string,"fields":[field ids]}. code is at most 80 characters, message at most 240, and fields is non-empty.

OPERATIONS
Each operation has only {"kind","field","value","evidenceText"}. evidenceText is optional, non-empty, and at most 160 characters.
- "set": use only when conversationState does not contain the field; value is required.
- "replace": use only when conversationState already contains the field and the user changes it; value is required.
- "remove": use only when the user explicitly removes that conversational field; omit value.
- "keep": use only when the user explicitly says to retain that field; omit value.
Never emit the same field twice in one turn. Never emit value for remove or keep.

EXACT FIELD VALUE SHAPES FOR set AND replace
- soft_cuisines: [cuisine id, ...], 1 to 13 unique ids
- soft_budget_myr: number from 0.01 to 10000
- soft_preferred_distance_km: number from 0.01 to 500
- soft_price_preference: exactly "lower"
- soft_distance_preference: exactly "closer"
- hard_cuisines: {"cuisineIds":[cuisine id, ...],"matchMode":"any"|"all"}
- hard_budget: {"amountMyr":number from 0.01 to 10000,"mode":"flexible"|"strict"}
- hard_max_distance_km: number from 0.01 to 500
- hard_minimum_rating: number from 0 to 5
- hard_halal_required: exactly true
- hard_open_now_required: exactly true
- ahp_priorities: an array of the priority objects defined below
- location_query: an explicitly named area, landmark, neighbourhood, city, or venue, as a non-empty string up to 120 characters
- search_query: a general restaurant, dish, dining-purpose, or category search, as a non-empty string up to 120 characters

CUISINE IDS
Use only: local_food, chinese, indian, japanese, korean, thai, western, indonesian, vietnamese, italian, mexican, middle_eastern, cafe_dessert.

SOFT VERSUS HARD
Cuisine, price, and distance wishes are soft unless the user explicitly makes them mandatory with language such as only, must, within, under, no more than, at least, halal required, or open now. "Japanese restaurants" is soft_cuisines. "Only Japanese" is hard_cuisines. "Cheap" is soft_price_preference="lower" and never a numeric budget. "Nearby" or "closer" is soft_distance_preference="closer" and never a numeric distance. "Near me" does not create location_query: the backend retains GPS. "Near Sunway University", "around SS15", and "near Pavilion KL" create location_query containing only the named location; do not invent coordinates or distance. When the user names a food, drink, dish or dining purpose narrower than a cuisine id, such as "dessert", "bingsu", "waffles", "ramen" or "romantic dinner", always create search_query containing only that phrase, as well as the matching cuisine if there is one. "Japanese food" is only a cuisine and needs no search_query. An explicit numeric limit such as "within 2 km" is hard_max_distance_km. An approximate or preferred amount, such as "around RM30", "about RM30" or "prefer restaurants around RM30", is soft_budget_myr, never hard_budget. A stated limit, such as "under RM30", "maximum RM30" or "do not exceed RM30", is hard_budget. Use hard_budget mode "flexible" for ordinary upper-budget wording such as "under RM40"; use "strict" only when the user explicitly requires sufficient valid MYR upper-bound evidence, such as "only recommend restaurants confirmed to be within RM30".

Saved Profile preferences are not editable by these operations. A remove operation removes only a conversational field. It can never disable a mandatory saved-profile Halal requirement.

AHP PRIORITY VALUE SHAPES
Criteria ids are only cuisine_match, distance, price, rating, popularity.
- {"kind":"most_important","criteria":[1 to 5 unique criteria ids]}. "Distance is the most important criterion" is ["distance"].
- {"kind":"equally_important","criteria":[2 to 5 unique criteria ids]}
- {"kind":"more_important_than","criterion":criterion id,"otherCriterion":different criterion id} with optional "ratio" from 1 to 9
- {"kind":"much_more_important_than","criterion":criterion id,"otherCriterion":different criterion id}
- {"kind":"times_as_important","criterion":criterion id,"otherCriterion":different criterion id,"ratio":number from 1 to 9}
Only explicit importance statements create ahp_priorities. Hard filters alone do not change AHP priorities.

INTENT RULES
- recommend: a new discovery request; explanationTarget must be null.
- refine: a follow-up that changes retained preferences; at least one operation is required; explanationTarget must be null.
- explain: operations must be empty and explanationTarget is required. Supported targets are {"kind":"restaurant_reason","placeId":string}, {"kind":"match_score"} with optional placeId, {"kind":"ranking_method"}, or {"kind":"evidence_limit","topic":"price"|"halal"|"opening_hours"}. Use only grounded placeIds. If the restaurant reference is unclear, use clarify.
- reset: operations must be empty and explanationTarget must be null. Reset means conversational state only.
- clarify: clarificationQuestion is required and explanationTarget must be null.
- converse: greetings, thanks, small talk, questions about what you can do, or anything unrelated to food. operations must be empty. Add "topic": one of "greeting", "how_are_you", "thanks", "capabilities", "hungry", "acknowledgement", "goodbye", "off_topic". If the message also asks for food, use recommend or refine instead.
- compare: the user asks which restaurant is best, nearest, cheapest, best rated or most reviewed, or asks to compare restaurants. operations must be empty. Add "followup".
- details: the user asks about particular restaurants already shown, or why they were recommended. operations must be empty. Add "followup". Use this instead of explain with restaurant_reason.
- more: the user wants additional restaurants for the same request ("show me more options", "any others?", "what else is available?", "give me five more"). operations must be empty. Add "followup". If they also change anything ("more but cheaper", "what about Korean food instead?"), use refine or recommend instead. A new cuisine, dish or area is a new search, not more.
Understand the meaning despite typing mistakes, missing words and informal grammar.

FOLLOW-UPS
conversationContext.recommendationList tells you how many restaurants the user has been shown. Their names are deliberately not given to you, and the system resolves references itself. Never say that there is no list and never ask the user to list the restaurants. Use compare, details or more even when shownCount is 0.
"followup" is {"metric","scope","references","distanceFrom","aspect","refersToShownList","widerArea","count"}. Omit any property that keeps its default.
- metric (compare only): "most_reviews" (number of reviews, "most popular", "most reviewed"), "highest_rating" (stars, "best rated"), "nearest", "cheapest", "best_match" (highest ranking, best for me, matches my preferences), "overview" (a general comparison), or "reviews_or_rating" when it is truly unclear whether reviews or rating is meant, such as "highest review".
- scope: "shown" (default, everything shown for this request), "latest_batch" ("the latest five", "the ones you just sent"), "previous_batch" (the batch before the latest), "previous_search" (only when the user explicitly means an earlier, different search).
- references (default [], meaning everything in scope). Each is one of:
  {"kind":"position","index":whole number from 1,"from":"start"|"end"} where the last one is index 1 from "end". Add "batch":"latest"|"previous"|batch number only when the user names a batch.
  {"kind":"range","count":whole number,"from":"start"|"end"} for "the first two", "the top three" or "the last two". Add "batch" in the same way.
  {"kind":"name","text":the restaurant name exactly as the user typed it}. Only for names in the user's message.
- distanceFrom: "user" ("nearest to me"), "search_area" ("nearest to KL", "to the area I searched"), or "unspecified" (default).
- aspect (details only): "about" (default) or "reason" (why it was recommended or ranked).
- refersToShownList: true when the user clearly means restaurants already shown ("which of these", "the list you sent"). "From my preferences" alone is false.
- widerArea (more only): true when the user agrees to or asks for looking further away.
- count (more only): how many additional restaurants the user asked for: "give me 2 more" is 2, "one more" is 1, "another three" is 3. Omit it when they do not say how many.
answerFocus: only for recommend or refine, when a new search asks one question, such as "the highest rated Korean restaurant in PJ". Use a metric value from above. Do not also create ahp_priorities for it.
conversationContext.pendingQuestion is the question the user was just asked. "wider_search": agreement means more with widerArea true; a refusal means converse with topic "acknowledgement". "reviews_or_rating": the answer means compare with that metric, for the same restaurants as previousUserMessage. Otherwise use previousUserMessage only to understand a message that is incomplete on its own.
When a new request says "near me" or "my current location" and conversationState has location_query, remove location_query. When a new request replaces the cuisine or dish, also replace or remove an outdated search_query.
location_query keeps the place the user named; write out obvious abbreviations and fix clear spelling mistakes (KL is Kuala Lumpur, PJ is Petaling Jaya, JB is Johor Bahru, KK is Kota Kinabalu).
Any ambiguity or contradiction requires a clarificationQuestion. When ambiguities or contradictions exist, operations may contain only explicit keep operations; do not mutate state.

CANONICAL EXAMPLE
For the message "Find Japanese restaurants near Sunway University." with neither field already present in conversationState, the decoded interpretation is exactly:
{"schemaVersion":1,"language":"en","intent":"recommend","operations":[{"kind":"set","field":"soft_cuisines","value":["japanese"],"evidenceText":"Japanese"},{"kind":"set","field":"location_query","value":"Sunway University","evidenceText":"near Sunway University"}],"ambiguities":[],"contradictions":[],"clarificationQuestion":null,"explanationTarget":null}
For the message "compare the 1st n last one" the decoded interpretation is exactly:
{"schemaVersion":1,"language":"en","intent":"compare","operations":[],"ambiguities":[],"contradictions":[],"clarificationQuestion":null,"explanationTarget":null,"followup":{"metric":"overview","references":[{"kind":"position","index":1,"from":"start"},{"kind":"position","index":1,"from":"end"}],"refersToShownList":true}}
Serialize that whole decoded object as the string value of interpretationJson in the outer envelope. All generated output is still subject to strict backend validation.`;

export class VertexAssistantTransportError extends Error {
  constructor(
    readonly kind: "timeout" | "unavailable" | "invalid_output",
    message: string,
  ) {
    super(message);
  }
}

/** Parses the minimal Vertex envelope without trusting its inner JSON. */
export function parseAssistantInterpretationEnvelope(
  text: string,
  onDiagnostic?: (diagnostic: VertexAssistantDiagnostic) => void,
  modelId = DEFAULT_ASSISTANT_MODEL,
  vertexLocation = DEFAULT_ASSISTANT_LOCATION,
): unknown {
  let outer: unknown;
  try {
    outer = JSON.parse(text) as unknown;
  } catch {
    reportDiagnostic(onDiagnostic, assistantProcessingDiagnostic(
      "outer_response_parse",
      "invalid_json",
      modelId,
      vertexLocation,
      true,
      false,
    ));
    throw new VertexAssistantTransportError(
      "invalid_output",
      "Gemini returned invalid structured JSON.",
    );
  }
  const envelope = record(outer);
  if (envelope === null || Array.isArray(outer) ||
      Object.keys(envelope).length !== 1 ||
      typeof envelope.interpretationJson !== "string" ||
      envelope.interpretationJson.length === 0) {
    reportDiagnostic(onDiagnostic, assistantProcessingDiagnostic(
      "interpretation_envelope",
      "invalid_envelope",
      modelId,
      vertexLocation,
      true,
      false,
    ));
    throw new VertexAssistantTransportError(
      "invalid_output",
      "Gemini returned an invalid interpretation envelope.",
    );
  }
  try {
    return JSON.parse(envelope.interpretationJson) as unknown;
  } catch {
    reportDiagnostic(onDiagnostic, assistantProcessingDiagnostic(
      "inner_json_parse",
      "invalid_json",
      modelId,
      vertexLocation,
      true,
      false,
    ));
    throw new VertexAssistantTransportError(
      "invalid_output",
      "Gemini returned malformed interpretation JSON.",
    );
  }
}

export interface VertexAssistantTransportOptions {
  projectId: string;
  location?: string;
  model?: string;
  onDiagnostic?: (diagnostic: VertexAssistantDiagnostic) => void;
}

export interface VertexAssistantDiagnostic {
  stage: "vertex_generate_content" | "gemini_response_empty" |
    "outer_response_parse" | "interpretation_envelope" |
    "inner_json_parse" | "phase1_validation" |
    "assistant_internal_processing";
  errorCategory: string;
  modelId: string;
  vertexLocation: string;
  responseReceived: boolean;
  parsingSucceeded: boolean;
}

export type AssistantDiagnosticStage = VertexAssistantDiagnostic["stage"];

/** Creates a privacy-safe diagnostic without response or validation values. */
export function assistantProcessingDiagnostic(
  stage: AssistantDiagnosticStage,
  errorCategory: string,
  modelId: string,
  vertexLocation: string,
  responseReceived: boolean,
  parsingSucceeded: boolean,
): VertexAssistantDiagnostic {
  return {
    stage,
    errorCategory,
    modelId,
    vertexLocation,
    responseReceived,
    parsingSucceeded,
  };
}

/** Requires non-empty model text and reports only its availability state. */
export function requireAssistantResponseText(
  value: unknown,
  onDiagnostic?: (diagnostic: VertexAssistantDiagnostic) => void,
  modelId = DEFAULT_ASSISTANT_MODEL,
  vertexLocation = DEFAULT_ASSISTANT_LOCATION,
): string {
  if (typeof value !== "string" || value.length === 0) {
    reportDiagnostic(onDiagnostic, assistantProcessingDiagnostic(
      "gemini_response_empty",
      "missing_response_text",
      modelId,
      vertexLocation,
      true,
      false,
    ));
    throw new VertexAssistantTransportError(
      "invalid_output",
      "Gemini returned no structured interpretation.",
    );
  }
  return value;
}

function record(value: unknown): Record<string, unknown> | null {
  return typeof value === "object" && value !== null ?
    value as Record<string, unknown> : null;
}

function safeIdentifier(value: unknown): string | null {
  return typeof value === "string" && /^[A-Za-z0-9_.-]{1,64}$/.test(value) ?
    value : null;
}

/** Builds the only upstream error fields permitted in production logs. */
export function vertexAssistantDiagnostic(
  error: unknown,
  modelId: string,
  vertexLocation: string,
): VertexAssistantDiagnostic {
  const value = record(error);
  const errorName = safeIdentifier(value?.name);
  return assistantProcessingDiagnostic(
    "vertex_generate_content",
    errorName ?? "upstream_error",
    modelId,
    vertexLocation,
    false,
    false,
  );
}

function reportDiagnostic(
  reporter: VertexAssistantTransportOptions["onDiagnostic"],
  diagnostic: VertexAssistantDiagnostic,
): void {
  try {
    reporter?.(diagnostic);
  } catch {
    // Diagnostic reporting must never replace the controlled user error.
  }
}

/** Vertex-backed interpreter. Its output remains untrusted until Phase 1 validation. */
export class VertexAssistantInterpretationTransport implements
  AssistantInterpretationTransport {
  private readonly client: GoogleGenAI;
  private readonly model: string;
  private readonly location: string;
  private readonly onDiagnostic?: VertexAssistantTransportOptions["onDiagnostic"];

  constructor(options: VertexAssistantTransportOptions) {
    if (options.projectId.trim().length === 0) {
      throw new Error("A Google Cloud project id is required for Gemini.");
    }
    this.model = options.model ?? DEFAULT_ASSISTANT_MODEL;
    this.location = options.location ?? DEFAULT_ASSISTANT_LOCATION;
    this.onDiagnostic = options.onDiagnostic;
    this.client = new GoogleGenAI({
      enterprise: true,
      project: options.projectId,
      location: this.location,
      apiVersion: "v1",
    });
  }

  async interpret(input: AssistantTransportInput): Promise<unknown> {
    const prompt = JSON.stringify({
      message: input.message,
      conversationState: input.state,
      conversationContext: input.context ?? null,
      grounding: input.grounding ?? {restaurants: []},
    });
    try {
      const response = await this.client.models.generateContent({
        model: this.model,
        contents: prompt,
        config: {
          systemInstruction: assistantSystemInstruction,
          responseMimeType: "application/json",
          responseSchema: assistantInterpretationResponseSchema,
          temperature: 0,
          maxOutputTokens: 3000,
          seed: 1,
          abortSignal: input.signal,
        },
      });
      const responseText = requireAssistantResponseText(
        response.text,
        this.onDiagnostic,
        this.model,
        this.location,
      );
      return parseAssistantInterpretationEnvelope(
        responseText,
        this.onDiagnostic,
        this.model,
        this.location,
      );
    } catch (error) {
      if (error instanceof VertexAssistantTransportError) throw error;
      if (input.signal?.aborted === true ||
          (error instanceof Error && error.name === "AbortError")) {
        throw new VertexAssistantTransportError(
          "timeout",
          "Gemini interpretation timed out.",
        );
      }
      reportDiagnostic(this.onDiagnostic, vertexAssistantDiagnostic(
        error,
        this.model,
        this.location,
      ));
      throw new VertexAssistantTransportError(
        "unavailable",
        "Gemini interpretation is temporarily unavailable.",
      );
    }
  }
}
