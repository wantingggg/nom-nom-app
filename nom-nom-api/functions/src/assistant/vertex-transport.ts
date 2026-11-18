/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {GoogleGenAI} from "@google/genai";
import {
  AssistantInterpretationTransport,
  AssistantTransportInput,
} from "./contracts.js";

export const DEFAULT_ASSISTANT_MODEL = "gemini-3.5-flash";
export const DEFAULT_ASSISTANT_LOCATION = "global";

const interpretationSchema = {
  type: "object",
  additionalProperties: false,
  required: [
    "schemaVersion", "language", "intent", "operations", "ambiguities",
    "contradictions", "clarificationQuestion", "explanationTarget",
  ],
  properties: {
    schemaVersion: {type: "integer", enum: [1]},
    language: {type: "string", enum: ["en"]},
    intent: {
      type: "string",
      enum: ["recommend", "refine", "explain", "reset", "clarify"],
    },
    operations: {
      type: "array",
      maxItems: 20,
      items: {
        type: "object",
        additionalProperties: false,
        required: ["kind", "field"],
        properties: {
          kind: {type: "string", enum: ["set", "replace", "remove", "keep"]},
          field: {
            type: "string",
            enum: [
              "soft_cuisines", "soft_budget_myr",
              "soft_preferred_distance_km", "soft_price_preference",
              "soft_distance_preference", "hard_cuisines", "hard_budget",
              "hard_max_distance_km", "hard_minimum_rating",
              "hard_halal_required", "hard_open_now_required",
              "ahp_priorities", "search_query",
            ],
          },
          value: {},
          evidenceText: {type: "string", maxLength: 160},
        },
      },
    },
    ambiguities: {type: "array", maxItems: 10, items: {$ref: "#/$defs/issue"}},
    contradictions: {type: "array", maxItems: 10, items: {$ref: "#/$defs/issue"}},
    clarificationQuestion: {
      anyOf: [{type: "string", maxLength: 240}, {type: "null"}],
    },
    explanationTarget: {
      anyOf: [
        {
          type: "object",
          additionalProperties: false,
          required: ["kind"],
          properties: {
            kind: {
              type: "string",
              enum: [
                "restaurant_reason", "match_score", "ranking_method",
                "evidence_limit",
              ],
            },
            placeId: {type: "string", maxLength: 240},
            topic: {
              type: "string",
              enum: ["price", "halal", "opening_hours"],
            },
          },
        },
        {type: "null"},
      ],
    },
  },
  $defs: {
    issue: {
      type: "object",
      additionalProperties: false,
      required: ["code", "message", "fields"],
      properties: {
        code: {type: "string", maxLength: 80},
        message: {type: "string", maxLength: 240},
        fields: {
          type: "array",
          minItems: 1,
          maxItems: 13,
          items: {type: "string"},
        },
      },
    },
  },
} as const;

const systemInstruction = `You are Nom Nom's English restaurant-request interpreter.
Return only the requested JSON object. Never recommend or invent restaurants, prices, ratings, coordinates, halal certification, opening hours, or match scores.

Interpret preference language into operations. Existing fields require replace; absent fields require set. Use remove only when the user explicitly removes a constraint, and keep when explicitly retaining one. Do not emit duplicate fields in one turn.

Saved profile preferences are not in your control. In particular, removing conversational halal never removes a mandatory saved-profile halal requirement.

Cuisine ids: local_food, chinese, indian, japanese, korean, thai, western, indonesian, vietnamese, italian, mexican, middle_eastern, cafe_dessert.
Vague words such as cheap or nearby must not invent numeric values. Represent them as soft_price_preference="lower" or soft_distance_preference="closer". A comparative follow-up such as "something cheaper" or "closer" may also explicitly prioritise price or distance through ahp_priorities when the wording expresses importance.
Use hard constraints only for explicit requirements such as only, must, within, under, at least, halal, or open now. Use hard_budget mode flexible unless strict certainty is explicitly required.

AHP criteria: cuisine_match, distance, price, rating, popularity. Allowed priority kinds: most_important, more_important_than, much_more_important_than, times_as_important, equally_important. Do not infer priorities merely because a hard filter exists.

If the request is ambiguous or contradictory, use clarify, make no mutating operations, describe the affected fields, and ask one concise question.

Explain intent only identifies a grounded target. It must have no operations. Use only restaurant placeIds supplied in grounding. If the referenced restaurant is unclear, return clarify. The backend, not you, creates the explanation from stored evidence.

Reset clears conversational preferences only. It does not alter the saved profile.`;

export class VertexAssistantTransportError extends Error {
  constructor(
    readonly kind: "timeout" | "unavailable" | "invalid_output",
    message: string,
  ) {
    super(message);
  }
}

export interface VertexAssistantTransportOptions {
  projectId: string;
  location?: string;
  model?: string;
  onDiagnostic?: (diagnostic: VertexAssistantDiagnostic) => void;
}

export interface VertexAssistantDiagnostic {
  stage: "vertex_generate_content";
  httpStatus: number | null;
  errorCode: string | null;
  errorCategory: string;
  modelId: string;
  vertexLocation: string;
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
  const statusValue = value?.status ?? value?.statusCode;
  const httpStatus = typeof statusValue === "number" &&
    Number.isInteger(statusValue) && statusValue >= 100 && statusValue <= 599 ?
    statusValue : null;
  const errorCode = safeIdentifier(value?.code);
  const errorName = safeIdentifier(value?.name);
  return {
    stage: "vertex_generate_content",
    httpStatus,
    errorCode,
    errorCategory: errorName ?? "upstream_error",
    modelId,
    vertexLocation,
  };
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
      grounding: input.grounding ?? {restaurants: []},
    });
    try {
      const response = await this.client.models.generateContent({
        model: this.model,
        contents: prompt,
        config: {
          systemInstruction,
          responseMimeType: "application/json",
          responseJsonSchema: interpretationSchema,
          temperature: 0,
          maxOutputTokens: 3000,
          seed: 1,
          abortSignal: input.signal,
        },
      });
      if (typeof response.text !== "string" || response.text.length === 0) {
        throw new VertexAssistantTransportError(
          "invalid_output",
          "Gemini returned no structured interpretation.",
        );
      }
      try {
        return JSON.parse(response.text) as unknown;
      } catch {
        throw new VertexAssistantTransportError(
          "invalid_output",
          "Gemini returned invalid structured JSON.",
        );
      }
    } catch (error) {
      if (error instanceof VertexAssistantTransportError) throw error;
      if (input.signal?.aborted === true ||
          (error instanceof Error && error.name === "AbortError")) {
        throw new VertexAssistantTransportError(
          "timeout",
          "Gemini interpretation timed out.",
        );
      }
      try {
        this.onDiagnostic?.(vertexAssistantDiagnostic(
          error,
          this.model,
          this.location,
        ));
      } catch {
        // Diagnostic reporting must never replace the controlled user error.
      }
      throw new VertexAssistantTransportError(
        "unavailable",
        "Gemini interpretation is temporarily unavailable.",
      );
    }
  }
}
