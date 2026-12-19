/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  AssistantInterpretation,
  AssistantSessionCommit,
  AssistantSessionConflictError,
  AssistantSessionDeletion,
  AssistantSessionRecord,
  AssistantSessionRepository,
  AssistantTurnFailure,
  AssistantInterpretationValidationError,
  NamedLocationResolver,
  MockAssistantInterpretationTransport,
  VertexAssistantTransportError,
  assistantInterpretationResponseSchema,
  assistantSystemInstruction,
  buildGroundedExplanation,
  assistantProcessingDiagnostic,
  createAssistantConversationState,
  interpretAssistantMessage,
  orchestrateAssistantTurn,
  parseAssistantInterpretationEnvelope,
  requireAssistantResponseText,
  validateAssistantInterpretation,
  validateAssistantTurnRequest,
  vertexAssistantDiagnostic,
} from "../src/assistant/index.js";
import {
  GooglePlacesPage,
  PlacesTransport,
} from "../src/recommendation/retrieval/contracts.js";
import {safeStoredRecommendation} from "../src/assistant/stored-safety.js";
import {isRecommendationReference} from "../src/assistant/recommendation-reference.js";
import {earlierAnswerText} from "../src/assistant/orchestrator.js";

const origin = {source: "gps" as const, latitude: 3, longitude: 101};
const sessionId = "00000000-0000-4000-8000-000000000001";
const now = new Date("2026-11-17T00:00:00.000Z");

test("Vertex interpretation schema uses only the supported OpenAPI subset", () => {
  const supported = new Set([
    "anyOf", "description", "enum", "items", "maximum", "maxItems",
    "minimum", "minItems", "nullable", "properties", "required", "type",
  ]);
  const visit = (value: unknown, path: string): void => {
    if (Array.isArray(value)) {
      value.forEach((entry, index) => visit(entry, `${path}[${index}]`));
      return;
    }
    if (typeof value !== "object" || value === null) return;
    for (const [key, entry] of Object.entries(value)) {
      if (key === "properties") {
        for (const [property, schema] of Object.entries(
          entry as Record<string, unknown>,
        )) {
          visit(schema, `${path}.properties.${property}`);
        }
      } else if (key === "items" || key === "anyOf") {
        visit(entry, `${path}.${key}`);
      } else {
        assert.equal(supported.has(key), true, `${path}.${key} is unsupported`);
      }
    }
  };

  visit(assistantInterpretationResponseSchema, "schema");
  const serialized = JSON.stringify(assistantInterpretationResponseSchema);
  for (const unsupported of [
    "additionalProperties", "$defs", "$ref", "maxLength", "responseJsonSchema",
  ]) {
    assert.equal(serialized.includes(unsupported), false);
  }
  assert.deepEqual(assistantInterpretationResponseSchema.required, [
    "interpretationJson",
  ]);
  assert.deepEqual(
    Object.keys(assistantInterpretationResponseSchema.properties ?? {}),
    ["interpretationJson"],
  );
});

test("Gemini instruction documents the strict interpretation contract", () => {
  for (const requiredText of [
    "interpretationJson",
    "soft_cuisines: [cuisine id, ...]",
    "hard_cuisines: {\"cuisineIds\"",
    "hard_budget: {\"amountMyr\"",
    "hard_halal_required: exactly true",
    "hard_open_now_required: exactly true",
    "set\": use only when conversationState does not contain the field",
    "replace\": use only when conversationState already contains the field",
    "remove\": use only when the user explicitly removes",
    "keep\": use only when the user explicitly says to retain",
    "{\"kind\":\"most_important\",\"criteria\":[1 to 5 unique criteria ids]}",
    "{\"kind\":\"equally_important\",\"criteria\":[2 to 5 unique criteria ids]}",
    "Find Japanese restaurants near Sunway University.",
    "\"field\":\"soft_cuisines\",\"value\":[\"japanese\"]",
    "\"field\":\"location_query\",\"value\":\"Sunway University\"",
  ]) {
    assert.equal(assistantSystemInstruction.includes(requiredText), true);
  }
});

// Checks the written instruction only, not how Gemini responds to it.
test("Gemini instruction separates preferred budgets from limits", () => {
  for (const requiredText of [
    "such as \"around RM30\", \"about RM30\" or \"prefer restaurants around RM30\", is soft_budget_myr, never hard_budget",
    "such as \"under RM30\", \"maximum RM30\" or \"do not exceed RM30\", is hard_budget",
    "mode \"flexible\" for ordinary upper-budget wording",
    "\"strict\" only when the user explicitly requires sufficient valid MYR upper-bound evidence, such as \"only recommend restaurants confirmed to be within RM30\"",
  ]) {
    assert.equal(assistantSystemInstruction.includes(requiredText), true, requiredText);
  }
});

test("Vertex envelope returns its decoded interpretation", () => {
  const expected = interpretation();
  const parsed = parseAssistantInterpretationEnvelope(JSON.stringify({
    interpretationJson: JSON.stringify(expected),
  }));
  assert.deepEqual(parsed, expected);
});

type SafeDiagnostic = Parameters<NonNullable<
  Parameters<typeof parseAssistantInterpretationEnvelope>[1]
>>[0];

function captureDiagnostic(): {
  diagnostics: SafeDiagnostic[];
  report: (diagnostic: SafeDiagnostic) => void;
  } {
  const diagnostics: SafeDiagnostic[] = [];
  return {diagnostics, report: (diagnostic) => diagnostics.push(diagnostic)};
}

test("missing Gemini response emits only the safe empty-response stage", () => {
  const captured = captureDiagnostic();
  assert.throws(
    () => requireAssistantResponseText(undefined, captured.report),
    VertexAssistantTransportError,
  );
  assert.deepEqual(captured.diagnostics, [assistantProcessingDiagnostic(
    "gemini_response_empty",
    "missing_response_text",
    "gemini-3.5-flash",
    "global",
    true,
    false,
  )]);
});

test("outer response parse failure emits its safe stage", () => {
  const captured = captureDiagnostic();
  assert.throws(
    () => parseAssistantInterpretationEnvelope("not-json", captured.report),
    VertexAssistantTransportError,
  );
  assert.equal(captured.diagnostics[0]?.stage, "outer_response_parse");
  assert.equal(captured.diagnostics[0]?.responseReceived, true);
  assert.equal(captured.diagnostics[0]?.parsingSucceeded, false);
});

test("Vertex envelope rejects malformed inner JSON", () => {
  const captured = captureDiagnostic();
  assert.throws(() => parseAssistantInterpretationEnvelope(JSON.stringify({
    interpretationJson: "{not-json}",
  }), captured.report), (error) => error instanceof VertexAssistantTransportError &&
    error.kind === "invalid_output");
  assert.equal(captured.diagnostics[0]?.stage, "inner_json_parse");
});

test("Vertex envelope rejects missing and unsupported outer fields", () => {
  for (const envelope of [
    {},
    {interpretationJson: JSON.stringify(interpretation()), extra: true},
  ]) {
    assert.throws(
      () => parseAssistantInterpretationEnvelope(JSON.stringify(envelope)),
      (error) => error instanceof VertexAssistantTransportError &&
        error.kind === "invalid_output",
    );
  }
});

test("invalid interpretation envelope emits its safe stage", () => {
  const captured = captureDiagnostic();
  assert.throws(
    () => parseAssistantInterpretationEnvelope("{}", captured.report),
    VertexAssistantTransportError,
  );
  assert.equal(captured.diagnostics[0]?.stage, "interpretation_envelope");
});

test("decoded Vertex interpretation still passes through strict gateway validation", async () => {
  const invalid = parseAssistantInterpretationEnvelope(JSON.stringify({
    interpretationJson: JSON.stringify({
      ...interpretation(),
      unexpected: "must not pass",
    }),
  }));
  await assert.rejects(() => interpretAssistantMessage({
    interpret: async () => invalid,
  }, {
    message: "Japanese food",
    language: "en",
    state: createAssistantConversationState(),
  }), AssistantInterpretationValidationError);
});

test("Phase 1 validation failure reports only a safe reason code", async () => {
  const reasonCodes: string[] = [];
  await assert.rejects(() => interpretAssistantMessage({
    interpret: async () => ({...interpretation(), privateValue: "hidden"}),
  }, {
    message: "Japanese food",
    language: "en",
    state: createAssistantConversationState(),
  }, (reasonCode) => {
    reasonCodes.push(reasonCode);
  }), AssistantInterpretationValidationError);
  assert.deepEqual(reasonCodes, ["unsupported_field"]);
  assert.equal(JSON.stringify(reasonCodes).includes("hidden"), false);
});

test("strict validation still rejects malformed structured output", () => {
  assert.throws(() => validateAssistantInterpretation({
    ...interpretation(),
    unexpected: "must not pass",
  }), AssistantInterpretationValidationError);
});

test("strict validation exposes privacy-safe mismatch categories", () => {
  const cases: Array<{
    value: unknown;
    reason: string;
  }> = [
    {
      value: {...interpretation(), operations: [{
        kind: "set", field: "hard_cuisines", value: ["japanese"],
      }]},
      reason: "invalid_operation_value",
    },
    {
      value: {...interpretation(), operations: [{
        kind: "set", field: "unknown_field", value: true,
      }]},
      reason: "unsupported_field",
    },
    {
      value: {...interpretation(), operations: [{
        kind: "set", field: "soft_cuisines", value: ["martian"],
      }]},
      reason: "unsupported_enum",
    },
    {
      value: {...interpretation(), operations: [{
        kind: "set", field: "soft_cuisines",
      }]},
      reason: "missing_required_field",
    },
    {
      value: {...interpretation(), intent: "explain"},
      reason: "intent_contract_mismatch",
    },
  ];

  for (const item of cases) {
    assert.throws(
      () => validateAssistantInterpretation(item.value),
      (error) => error instanceof AssistantInterpretationValidationError &&
        error.reasonCode === item.reason,
    );
  }
});

test("canonical Japanese location interpretation passes strict validation", () => {
  const value = validateAssistantInterpretation({
    ...interpretation(),
    operations: [
      {
        kind: "set",
        field: "soft_cuisines",
        value: ["japanese"],
        evidenceText: "Japanese",
      },
      {
        kind: "set",
        field: "location_query",
        value: "Sunway University",
        evidenceText: "near Sunway University",
      },
    ],
  });
  assert.equal(value.operations.length, 2);
});

test("Vertex diagnostics contain only approved non-sensitive fields", () => {
  const diagnostic = vertexAssistantDiagnostic({
    name: "ApiError",
    status: 403,
    code: "PERMISSION_DENIED",
    message: "prompt=private dining request at 3.123,101.456",
    response: {
      body: "secret response body",
      headers: {authorization: "Bearer private-token"},
    },
    apiKey: "private-api-key",
  }, "gemini-3.5-flash", "global");

  assert.deepEqual(diagnostic, {
    stage: "vertex_generate_content",
    errorCategory: "ApiError",
    modelId: "gemini-3.5-flash",
    vertexLocation: "global",
    responseReceived: false,
    parsingSucceeded: false,
  });
  const serialized = JSON.stringify(diagnostic);
  for (const sensitiveValue of [
    "private dining", "3.123", "101.456", "secret response",
    "private-token", "private-api-key",
  ]) {
    assert.equal(serialized.includes(sensitiveValue), false);
  }
});

test("Vertex diagnostics reject unsafe error identifiers", () => {
  const diagnostic = vertexAssistantDiagnostic({
    name: "ApiError prompt=private",
    statusCode: 503,
    code: "PRIVATE TOKEN VALUE",
  }, "gemini-3.5-flash", "global");

  assert.equal(diagnostic.errorCategory, "upstream_error");
});

test("internal processing diagnostic contains no exception details", () => {
  const diagnostic = assistantProcessingDiagnostic(
    "assistant_internal_processing",
    "internal_failure",
    "gemini-3.5-flash",
    "global",
    false,
    false,
  );
  assert.deepEqual(Object.keys(diagnostic).sort(), [
    "errorCategory",
    "modelId",
    "parsingSucceeded",
    "responseReceived",
    "stage",
    "vertexLocation",
  ]);
});

function interpretation(
  overrides: Partial<AssistantInterpretation> = {},
): AssistantInterpretation {
  return {
    schemaVersion: 1,
    language: "en",
    intent: "recommend",
    operations: [],
    ambiguities: [],
    contradictions: [],
    clarificationQuestion: null,
    explanationTarget: null,
    ...overrides,
  };
}

function place(
  id: string,
  overrides: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    id,
    displayName: {text: id},
    formattedAddress: `${id} address`,
    location: {latitude: 3, longitude: 101},
    primaryType: "restaurant",
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    rating: 4.5,
    userRatingCount: 100,
    ...overrides,
  };
}

class MockPlaces implements PlacesTransport {
  calls = 0;
  nearbyBodies: unknown[] = [];
  textBodies: unknown[] = [];
  constructor(private readonly places: unknown[]) {}
  async searchNearby(body: unknown): Promise<GooglePlacesPage> {
    this.calls += 1;
    this.nearbyBodies.push(structuredClone(body));
    return {places: this.places};
  }
  async searchText(body: unknown): Promise<GooglePlacesPage> {
    this.calls += 1;
    this.textBodies.push(structuredClone(body));
    return {places: this.places};
  }
}

class MemorySessions implements AssistantSessionRepository {
  value: AssistantSessionRecord | null = null;
  commits: AssistantSessionCommit[] = [];

  async create(userId?: string, createdAt?: Date): Promise<AssistantSessionRecord> {
    void userId;
    void createdAt;
    this.value = {
      sessionId,
      revision: 0,
      state: createAssistantConversationState(),
      lastRecommendation: null,
      createdAt: now,
      updatedAt: now,
      expiresAt: new Date("2026-12-17T00:00:00.000Z"),
    };
    return structuredClone(this.value);
  }

  async load(): Promise<AssistantSessionRecord | null> {
    return this.value === null ? null : structuredClone(this.value);
  }

  async list(): Promise<AssistantSessionRecord[]> {
    return this.value === null ? [] : [structuredClone(this.value)];
  }

  async listPage(_userId: string, current: Date): Promise<{sessions: AssistantSessionRecord[]; nextCursor: string | null}> {
    return {sessions: this.value && this.value.expiresAt > current ? [structuredClone(this.value)] : [], nextCursor: null};
  }

  async loadMessages(): Promise<Array<{
    role: "user" | "assistant";
    text: string;
    responseKind: string | null;
    createdAt: Date;
    messageId?: string;
    recommendationGenerationId?: string;
    followupReference?: AssistantSessionCommit["followupReference"];
  }>> {
    let previousGeneration: string | undefined;
    return this.commits.flatMap((commit, index) => {
      const reference = commit.lastRecommendation;
      const newReference = isRecommendationReference(reference) &&
        reference.generationId !== previousGeneration ? reference : undefined;
      if (newReference) previousGeneration = newReference.generationId;
      return [
        {
          role: "user" as const,
          text: commit.userMessage,
          responseKind: null,
          createdAt: commit.now,
        },
        {
          role: "assistant" as const,
          text: commit.assistantMessage,
          responseKind: commit.responseKind,
          createdAt: commit.now,
          messageId: newReference?.messageId ?? `assistant-${index}`,
          recommendationGenerationId: newReference?.generationId,
          followupReference: commit.followupReference,
        },
      ];
    });
  }

  async commit(
    userId: string,
    requestedSessionId: string,
    commit: AssistantSessionCommit,
  ): Promise<AssistantSessionRecord> {
    void userId;
    assert.equal(requestedSessionId, sessionId);
    if (this.value === null) throw new Error("missing");
    if (this.value.revision !== commit.expectedRevision) {
      throw new AssistantSessionConflictError();
    }
    this.commits.push(structuredClone(commit));
    this.value = {
      ...this.value,
      ...(this.value.title ? {title: this.value.title} : this.value.revision === 0 ? {title: commit.userMessage.trim().replace(/\s+/g, " ").slice(0, 60)} : {}),
      revision: this.value.revision + 1,
      state: structuredClone(commit.state),
      lastRecommendation: structuredClone(commit.lastRecommendation),
      updatedAt: commit.now,
      expiresAt: new Date(commit.now.getTime() + 30 * 86400000),
    };
    return structuredClone(this.value);
  }

  async rename(_uid: string, _id: string, title: string, current: Date): Promise<AssistantSessionRecord> {
    if (!this.value || this.value.expiresAt <= current) throw new Error("missing");
    this.value = {...this.value, title};
    return structuredClone(this.value);
  }

  async delete(): Promise<AssistantSessionDeletion> {
    if (this.value === null) return "not_found";
    this.value = null;
    return "complete";
  }

  // Message paging is exercised against the real repository in the emulator tests.
  async loadTurnRange(): Promise<never> {
    throw new Error("loadTurnRange is not used by these tests.");
  }

  async loadLegacySegment(): Promise<never> {
    throw new Error("loadLegacySegment is not used by these tests.");
  }

  async loadMessagesByIds(): Promise<never> {
    throw new Error("loadMessagesByIds is not used by these tests.");
  }
}

function dependencies(
  outputs: unknown[],
  places: MockPlaces,
  sessions = new MemorySessions(),
  profile: Record<string, unknown> = {},
  locationResolver?: NamedLocationResolver,
) {
  return {
    dependencies: {
      transport: new MockAssistantInterpretationTransport(outputs),
      sessions,
      recommendation: {
        loadProfile: async () => ({exists: true, data: profile}),
        placesTransport: places,
      },
      ...(locationResolver === undefined ? {} : {locationResolver}),
      now: () => now,
    },
    sessions,
  };
}

test("assistant request contract rejects untrusted fields and oversized input", () => {
  assert.throws(() => validateAssistantTurnRequest({
    action: "turn",
    sessionId,
    expectedRevision: 0,
    message: "hello",
    profile: {halalRequired: false},
  }), /unsupported fields/);
  assert.throws(() => validateAssistantTurnRequest({
    action: "turn",
    sessionId,
    expectedRevision: 0,
    message: "x".repeat(1001),
  }), /1000/);
});

test("new chat creates a persistent 30-day session", async () => {
  const setup = dependencies([], new MockPlaces([]));
  const response = await orchestrateAssistantTurn(
    "user-1",
    {action: "new_chat"},
    setup.dependencies,
  );
  assert.equal(response.status, "session_created");
  if (response.status !== "session_created") return;
  assert.equal(response.session.revision, 0);
  assert.equal(response.session.expiresAt, "2026-12-17T00:00:00.000Z");
});

test("assistant recommendation reuses the engine and enforces Profile Halal", async () => {
  const places = new MockPlaces([
    place("google-halal", {types: ["restaurant", "halal_restaurant"]}),
    place("unknown-halal"),
  ]);
  const setup = dependencies([interpretation()], places, undefined, {
    halalRequired: true,
  });
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn",
    sessionId,
    expectedRevision: 0,
    message: "Recommend somewhere for dinner",
    origin,
  }, setup.dependencies);

  assert.equal(response.status, "recommendation");
  if (response.status !== "recommendation") return;
  assert.deepEqual(
    response.recommendation.mainResults.map((item) => item.restaurant.placeId),
    ["google-halal"],
  );
  assert.equal(response.recommendation.counts.excluded, 1);
  assert.equal(setup.sessions.value?.revision, 1);
});

test("assistant uses official registry evidence for returned candidates", async () => {
  const setup = dependencies([interpretation()], new MockPlaces([
    place("official-outlet"), place("other-branch"),
  ]), undefined, {halalRequired: true});
  await setup.sessions.create("user-1", now);
  const requested: string[][] = [];
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend somewhere for dinner", origin,
  }, {
    ...setup.dependencies,
    recommendation: {
      ...setup.dependencies.recommendation,
      now: () => now,
      halalVerificationRepository: {
        loadByPlaceIds: async (ids) => {
          requested.push(ids);
          return new Map([["official-outlet", {
            schemaVersion: 1,
            status: "active",
            googlePlaceId: "official-outlet",
            matchStatus: "confirmed",
            officialHolderName: "Test Holder",
            officialPremiseName: "Test Outlet",
            officialPremiseAddress: "Test Address",
            branchDescriptor: "Test Unit",
            sourceUrl: "https://www.halal.gov.my/",
            evidenceReference: "private-reference",
            reviewerId: "private-reviewer",
            sourceCheckedAt: "2026-11-16T00:00:00.000Z",
            certificateValidThrough: "2028-04-30",
            nextReviewAt: "2027-02-14T00:00:00.000Z",
            placeIdLastConfirmedAt: "2026-11-16T00:00:00.000Z",
            certificationStatusCheck: "not_explicitly_shown",
            reviewerAttestation: {
              noKnownConflictingOfficialEvidence: true,
              reviewerId: "private-reviewer",
              sourceCheckedAt: "2026-11-16T00:00:00.000Z",
              attestedAt: "2026-11-16T01:00:00.000Z",
            },
            verificationMethod: "manual_official_directory",
          }]]);
        },
      },
    },
  });
  assert.equal(response.status, "recommendation");
  if (response.status !== "recommendation") return;
  assert.deepEqual(response.recommendation.mainResults.map((item) =>
    item.restaurant.placeId), ["official-outlet"]);
  assert.equal(response.recommendation.mainResults[0].halalStatus,
    "officially_verified");
  const publicJson = JSON.stringify(response);
  for (const privateValue of ["officialHalalCheckedAt", "2026-11-16T00:00:00.000Z",
    "2028-04-30", "private-reviewer", "evidenceReference", "nextReviewAt"]) {
    assert.equal(publicJson.includes(privateValue), false);
  }
  assert.deepEqual(requested, [["official-outlet", "other-branch"]]);
});

function resolvedLocation(
  expectedQuery: string,
  latitude: number,
  longitude: number,
  queries: string[] = [],
): NamedLocationResolver {
  return async (query) => {
    queries.push(query);
    assert.equal(query, expectedQuery);
    return {
      status: "resolved",
      placeId: `location-${expectedQuery}`,
      origin: {
        source: "selected_area",
        latitude,
        longitude,
        label: expectedQuery,
      },
    };
  };
}

test("named Sunway location replaces Sungai Buloh GPS for Japanese discovery", async () => {
  const places = new MockPlaces([place("sunway-japanese", {
    location: {latitude: 3.0682, longitude: 101.6035},
    primaryType: "japanese_restaurant",
    types: ["restaurant", "japanese_restaurant"],
  })]);
  const setup = dependencies([interpretation({operations: [
    {kind: "set", field: "soft_cuisines", value: ["japanese"]},
    {kind: "set", field: "location_query", value: "Sunway University"},
  ]})], places, undefined, {}, resolvedLocation(
    "Sunway University", 3.068, 101.603,
  ));
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Japanese restaurants near Sunway University",
    origin: {source: "gps", latitude: 3.2, longitude: 101.58},
  }, setup.dependencies);

  assert.equal(response.status, "recommendation");
  if (response.status !== "recommendation") return;
  assert.equal(response.recommendation.origin.source, "selected_area");
  assert.equal(response.recommendation.origin.label, "Sunway University");
  assert.deepEqual(response.recommendation.explanationContext?.soft.cuisineIds,
    ["japanese"]);
  assert.doesNotMatch(JSON.stringify(setup.sessions.commits),
    /explanationContext/);
  const distance = response.recommendation.mainResults[0].distanceKm;
  assert.ok(distance !== null && distance < 1);
  const nearby = places.nearbyBodies[0] as {
    includedTypes: string[];
    locationRestriction: {circle: {center: {latitude: number}}};
  };
  assert.ok(nearby.includedTypes.includes("japanese_restaurant"));
  assert.equal(nearby.locationRestriction.circle.center.latitude, 3.068);
});

test("cafes near Pavilion KL and Korean around SS15 use named origins", async () => {
  const cases = [
    {
      query: "Pavilion KL",
      cuisine: "cafe_dessert",
      type: "cafe",
      latitude: 3.149,
      longitude: 101.713,
    },
    {
      query: "SS15",
      cuisine: "korean",
      type: "korean_restaurant",
      latitude: 3.075,
      longitude: 101.588,
    },
  ] as const;
  for (const item of cases) {
    const places = new MockPlaces([place(item.query, {
      location: {latitude: item.latitude, longitude: item.longitude},
      primaryType: item.type,
      types: ["restaurant", item.type],
    })]);
    const setup = dependencies([interpretation({operations: [
      {kind: "set", field: "soft_cuisines", value: [item.cuisine]},
      {kind: "set", field: "location_query", value: item.query},
    ]})], places, undefined, {}, resolvedLocation(
      item.query, item.latitude, item.longitude,
    ));
    await setup.sessions.create("user-1", now);
    const response = await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0,
      message: `${item.cuisine} near ${item.query}`,
      origin,
    }, setup.dependencies);
    assert.equal(response.status, "recommendation");
    if (response.status === "recommendation") {
      assert.equal(response.recommendation.origin.label, item.query);
    }
  }
});

test("near me keeps GPS and does not resolve a named location", async () => {
  let resolutions = 0;
  const places = new MockPlaces([place("near-me")]);
  const setup = dependencies([interpretation()], places, undefined, {},
    async () => {
      resolutions += 1;
      return {status: "not_found"};
    });
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Restaurants near me", origin,
  }, setup.dependencies);
  assert.equal(response.status, "recommendation");
  if (response.status === "recommendation") {
    assert.deepEqual(response.recommendation.origin, origin);
  }
  assert.equal(resolutions, 0);
});

test("ambiguous or unresolved named locations clarify without discovery", async () => {
  for (const status of ["ambiguous", "not_found"] as const) {
    const places = new MockPlaces([place("unused")]);
    const setup = dependencies([interpretation({operations: [{
      kind: "set", field: "location_query", value: "Central",
    }]})], places, undefined, {}, async () => ({status}));
    await setup.sessions.create("user-1", now);
    const response = await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0,
      message: "Restaurants near Central", origin,
    }, setup.dependencies);
    assert.equal(response.status, "clarification");
    if (response.status === "clarification") {
      assert.equal(response.issues[0].fields[0], "location_query");
    }
    assert.equal(places.calls, 0);
  }
});

test("an unclear location keeps every other dining preference", async () => {
  for (const status of ["ambiguous", "not_found"] as const) {
    const queries: string[] = [];
    const found = resolvedLocation("SS15", 3.07, 101.58);
    const setup = dependencies([
      interpretation({operations: [
        {kind: "set", field: "soft_cuisines", value: ["japanese"]},
        {kind: "set", field: "hard_budget", value: {amountMyr: 30, mode: "flexible"}},
        {kind: "set", field: "hard_halal_required", value: true},
        {kind: "set", field: "location_query", value: "Central"},
      ]}),
      interpretation({intent: "refine", operations: [
        {kind: "replace", field: "location_query", value: "SS15"},
      ]}),
    ], new MockPlaces([place("candidate")]), undefined, {},
    async (query, signal) => {
      queries.push(query);
      return query === "Central" ? {status} : found(query, signal);
    });
    await setup.sessions.create("user-1", now);
    const ask = (message: string, expectedRevision: number) =>
      orchestrateAssistantTurn("user-1", {
        action: "turn", sessionId, expectedRevision, message, origin,
      }, setup.dependencies);
    assert.equal((await ask("Halal Japanese under RM30 near Central", 0)).status, "clarification");
    const before = setup.sessions.value?.state;
    await ask("SS15", 1);
    const after = setup.sessions.value?.state;
    assert.deepEqual(queries, ["Central", "SS15"]);
    assert.deepEqual(before?.soft.cuisineIds, ["japanese"]);
    assert.equal(before?.hard.halalRequired, true);
    assert.equal(before?.hard.budget?.amountMyr, 30);
    assert.deepEqual(after?.soft, before?.soft);
    assert.deepEqual(after?.hard, before?.hard);
    assert.equal(after?.locationQuery, "SS15");
  }
});

test("location follow-ups retain and replace the named search area", async () => {
  const queries: string[] = [];
  const resolver: NamedLocationResolver = async (query) => {
    queries.push(query);
    return {
      status: "resolved",
      placeId: `location-${query}`,
      origin: {
        source: "selected_area",
        latitude: query === "SS15" ? 3.075 : 3.149,
        longitude: query === "SS15" ? 101.588 : 101.713,
        label: query,
      },
    };
  };
  const setup = dependencies([
    interpretation({operations: [{
      kind: "set", field: "location_query", value: "SS15",
    }]}),
    interpretation({intent: "refine", operations: [{
      kind: "keep", field: "location_query",
    }]}),
    interpretation({intent: "refine", operations: [{
      kind: "replace", field: "location_query", value: "Pavilion KL",
    }]}),
  ], new MockPlaces([place("candidate")]), undefined, {}, resolver);
  await setup.sessions.create("user-1", now);
  for (const [index, message] of [
    "Korean near SS15", "Something cheaper there", "Try Pavilion KL",
  ].entries()) {
    await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: index, message, origin,
    }, setup.dependencies);
  }
  assert.deepEqual(queries, ["SS15", "SS15", "Pavilion KL"]);
  assert.equal(setup.sessions.value?.state.locationQuery, "Pavilion KL");
});

test("cuisine follow-up replaces cuisine while retaining named location", async () => {
  const queries: string[] = [];
  const resolver: NamedLocationResolver = async (query) => {
    queries.push(query);
    return {
      status: "resolved",
      placeId: "sunway-university",
      origin: {
        source: "selected_area",
        latitude: 3.068,
        longitude: 101.603,
        label: query,
      },
    };
  };
  const setup = dependencies([
    interpretation({operations: [
      {kind: "set", field: "soft_cuisines", value: ["japanese"]},
      {kind: "set", field: "location_query", value: "Sunway University"},
    ]}),
    interpretation({intent: "refine", operations: [
      {kind: "replace", field: "soft_cuisines", value: ["korean"]},
      {kind: "keep", field: "location_query"},
    ]}),
  ], new MockPlaces([place("candidate", {
    primaryType: "korean_restaurant",
    types: ["restaurant", "korean_restaurant"],
  })]), undefined, {}, resolver);
  await setup.sessions.create("user-1", now);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Japanese near Sunway University", origin,
  }, setup.dependencies);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1,
    message: "How about Korean instead?", origin,
  }, setup.dependencies);

  assert.deepEqual(setup.sessions.value?.state.soft.cuisineIds, ["korean"]);
  assert.equal(
    setup.sessions.value?.state.locationQuery,
    "Sunway University",
  );
  assert.deepEqual(queries, ["Sunway University", "Sunway University"]);
});

test("follow-up retains hard cuisine and explicitly removes budget", async () => {
  const setup = dependencies([
    interpretation({operations: [
      {
        kind: "set",
        field: "hard_cuisines",
        value: {cuisineIds: ["japanese"], matchMode: "any"},
      },
      {
        kind: "set",
        field: "hard_budget",
        value: {amountMyr: 30, mode: "flexible"},
      },
    ]}),
    interpretation({intent: "refine", operations: [
      {kind: "remove", field: "hard_budget"},
    ]}),
  ], new MockPlaces([
    place("ramen", {types: ["restaurant", "japanese_restaurant"]}),
  ]));
  await setup.sessions.create("user-1", now);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Only Japanese under RM30", origin,
  }, setup.dependencies);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1,
    message: "Remove the budget", origin,
  }, setup.dependencies);

  assert.deepEqual(
    setup.sessions.value?.state.hard.cuisine?.cuisineIds,
    ["japanese"],
  );
  assert.equal(setup.sessions.value?.state.hard.budget, undefined);
});

test("ordinal history follow-up uses one details lookup without changing recommendations", async () => {
  const places = new MockPlaces([place("ramen")]);
  const setup = dependencies([interpretation()], places);
  let calls = 0;
  const deps = {...setup.dependencies, history: {details: async (id: string) => {
    calls++;
    return {id, name: "Current Restaurant", types: []};
  }}};
  await setup.sessions.create("user-1", now);
  const initial = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0, message: "Recommend", origin,
  }, deps);
  assert.equal(initial.status, "recommendation");
  const searchCalls = places.calls;
  await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, deps);
  assert.equal(calls, 0);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1,
    message: "Why did you recommend the first restaurant?",
  }, deps);
  assert.equal(response.status, "explanation");
  if (response.status !== "explanation") return;
  assert.equal(response.explanation.placeId, "ramen");
  assert.match(response.explanation.points.join(" "), /original ranking reasons/);
  assert.equal(calls, 1);
  assert.equal(places.calls, searchCalls);
});

test("reopened first and second follow-ups use fresh facts without persisting them", async () => {
  for (const [message, expectedId, cuisine] of [
    ["Why did you recommend the first restaurant?", "place-one", "Japanese"],
    ["Why did you recommend the second restaurant?", "place-two", "Korean"],
  ]) {
    const setup = dependencies([], new MockPlaces([]));
    await setup.sessions.create("user-1", now);
    assert.ok(setup.sessions.value);
    const reference = {kind: "recommendation_reference" as const, version: 1 as const,
      generationId: "generation-1", messageId: "message-1",
      mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: []};
    setup.sessions.value.lastRecommendation = reference;
    const checked: string[][] = [];
    const deps = {...setup.dependencies, history: {
      details: async (id: string) => ({id, name: "Current Place", types: [id === "place-one" ? "japanese_restaurant" : "korean_restaurant"], rating: 4.2, priceLevel: "PRICE_LEVEL_MODERATE"}),
      registry: {loadByPlaceIds: async (ids: string[]) => {
        checked.push(ids);
        return new Map<string, unknown>();
      }},
    }};
    await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, deps);
    const response = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId, expectedRevision: 0, message}, deps);
    assert.equal(response.status, "explanation");
    if (response.status !== "explanation") continue;
    assert.equal(response.explanation.placeId, expectedId);
    assert.match(response.explanation.points.join(" "), new RegExp(`${cuisine}.*4\\.2.*moderate`));
    assert.match(response.explanation.points.join(" "), /original ranking reasons or Match score/);
    assert.deepEqual(checked, [[expectedId]]);
    assert.equal(setup.sessions.commits[0].assistantMessage, "An explanation was provided.");
    assert.deepEqual(setup.sessions.commits[0].lastRecommendation, reference);
  }
});

test("requested follow-up phrasings resolve saved ordinals after reopening", async () => {
  for (const [message, expectedId] of [
    ["Tell me more about the first restaurant.", "place-one"],
    ["What about the second restaurant? What cuisine does it serve, and what is its current rating and price level?", "place-two"],
    ["Why did you recommend the first restaurant? Was its Match score based on cuisine, price, or rating?", "place-one"],
    ["Is the first restaurant officially Halal-certified? Please verify its current status.", "place-one"],
    ["Can you tell me more about the second restaurant you recommended earlier?", "place-two"],
  ]) {
    const setup = dependencies([], new MockPlaces([]));
    await setup.sessions.create("user-1", now);
    assert.ok(setup.sessions.value);
    const reference = {kind: "recommendation_reference" as const, version: 1 as const,
      generationId: "generation-1", messageId: "message-1",
      mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: []};
    setup.sessions.value.lastRecommendation = reference;
    const checked: string[][] = [];
    const deps = {...setup.dependencies, history: {
      details: async (id: string) => ({id, name: id, types: ["japanese_restaurant", "halal_restaurant"], rating: 4.2, priceLevel: "PRICE_LEVEL_MODERATE"}),
      registry: {loadByPlaceIds: async (ids: string[]) => {
        checked.push(ids);
        return new Map<string, unknown>();
      }},
    }};
    await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, deps);
    const response = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId, expectedRevision: 0, message}, deps);
    assert.equal(response.status, "explanation");
    if (response.status !== "explanation") continue;
    assert.equal(response.explanation.placeId, expectedId);
    if (/why/i.test(message)) assert.match(response.explanation.points.join(" "), /original ranking reasons or Match score/);
    if (/halal/i.test(message)) assert.match(response.explanation.points.join(" "), /can't confirm official Halal/);
    assert.deepEqual(checked, [[expectedId]]);
    assert.deepEqual(setup.sessions.commits[0].lastRecommendation, reference);
    assert.equal(setup.sessions.commits[0].assistantMessage, "An explanation was provided.");
  }
});

test("resume reconstructs matching first and second explanations with fresh facts and rejects mismatches", async () => {
  const setup = dependencies([], new MockPlaces([]));
  await setup.sessions.create("user-1", now);
  assert.ok(setup.sessions.value);
  setup.sessions.value.lastRecommendation = {kind: "recommendation_reference", version: 1,
    generationId: "generation-1", messageId: "message-1",
    mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: []};
  let detailsCount = 0;
  const deps = {...setup.dependencies, history: {
    details: async (id: string) => {
      detailsCount++; return {id, name: `Fresh ${id}`,
        types: ["japanese_restaurant"], rating: 4.7};
    },
    registry: {loadByPlaceIds: async () => new Map<string, unknown>()},
  }};
  for (const [revision, message] of ["Tell me more about the first restaurant.",
    "Why did you recommend the second restaurant?"].entries()) {
    await orchestrateAssistantTurn("user-1", {action: "turn", sessionId,
      expectedRevision: revision, message}, deps);
  }
  const stored = JSON.stringify(setup.sessions.commits);
  assert.doesNotMatch(stored, /Fresh place|4\.7|Japanese food/);
  const original = setup.sessions.loadMessages.bind(setup.sessions);
  setup.sessions.loadMessages = async () => {
    const messages = await original();
    messages.unshift({role: "assistant", text: "ready", responseKind: "recommendation",
      messageId: "message-1", recommendationGenerationId: "generation-1", createdAt: now});
    messages.push({role: "assistant", text: "An explanation was provided.", responseKind: "explanation",
      followupReference: {placeId: "place-one", generationId: "wrong-generation", recommendationMessageId: "message-1"}, createdAt: now});
    return messages;
  };
  const before = detailsCount;
  const resumed = await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, deps);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status !== "session_loaded") return;
  const explanations = resumed.messages.filter((message) => message.explanation);
  assert.deepEqual(explanations.map((message) => message.explanation?.placeId), ["place-one", "place-two"]);
  assert.ok(explanations[0].explanation);
  assert.match(explanations[0].explanation.points.join(" "), /4\.7/);
  assert.equal(resumed.messages[resumed.messages.length - 1]?.text, earlierAnswerText.restaurant);
  assert.equal(detailsCount - before, 2);
  assert.ok(setup.sessions.value);
  setup.sessions.value.lastRecommendation = {kind: "recommendation_reference", version: 1,
    generationId: "generation-2", messageId: "message-2", mainPlaceIds: ["place-new"], alternativePlaceIds: []};
  const resumedAfterReplacement = await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, deps);
  assert.equal(resumedAfterReplacement.status, "session_loaded");
  if (resumedAfterReplacement.status === "session_loaded") {
    assert.deepEqual(resumedAfterReplacement.messages.filter((message) => message.explanation)
      .map((message) => message.explanation?.placeId), ["place-one", "place-two"]);
  }
});

test("explicit ordinal follow-up without saved recommendations asks for a new search", async () => {
  const setup = dependencies([], new MockPlaces([]));
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId,
    expectedRevision: 0, message: "Tell me more about the first restaurant."}, setup.dependencies);
  assert.equal(response.status, "clarification");
  if (response.status === "clarification") assert.match(response.question, /new recommendations/);
  assert.equal(setup.dependencies.transport.calls.length, 0);
});

test("common follow-ups resolve their exact saved ID and check its registry record", async () => {
  for (const [message, expected] of [
    ["Tell me more about the second one.", "place-two"],
    ["What about Sushi King?", "place-one"],
    ["Is the first restaurant still officially Halal verified?", "place-one"],
  ]) {
    const places = new MockPlaces([]);
    // A name needs the interpreter; positions and Halal checks do not.
    const setup = dependencies(message.startsWith("What about") ? [{...interpretation({intent: "details"}),
      followup: {references: [{kind: "name", text: "Sushi King"}]}}] : [], places);
    await setup.sessions.create("user-1", now);
    assert.ok(setup.sessions.value);
    setup.sessions.value.lastRecommendation = {
      kind: "recommendation_reference", version: 1,
      generationId: "generation-1", messageId: "message-1",
      mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: [],
    };
    const registryIds: string[][] = [];
    const deps = {...setup.dependencies, history: {
      details: async (id: string) => ({id, name: id === "place-one" ? "Sushi King" : "Second Place", types: []}),
      registry: {loadByPlaceIds: async (ids: string[]) => {
        registryIds.push(ids);
        return new Map<string, unknown>();
      }},
    }};
    const response = await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0, message,
    }, deps);
    assert.deepEqual(registryIds, [[expected]]);
    assert.equal(response.status, "explanation");
    if (response.status === "explanation") {
      assert.equal(response.explanation.placeId, expected);
      if (/halal/i.test(message)) assert.match(response.explanation.points.join(" "), /can't confirm official Halal/);
    }
    assert.equal(setup.sessions.commits[0].assistantMessage, "An explanation was provided.");
    assert.equal(setup.sessions.commits[0].userMessage, message);
    assert.equal(places.calls, 0);
  }
});

test("null stored recommendation resumes safely, allows new searches, and cannot explain old cards", async () => {
  const places = new MockPlaces([place("ramen")]);
  const setup = dependencies([{...interpretation({intent: "details"}),
    followup: {aspect: "reason", refersToShownList: true}}, interpretation()], places);
  await setup.sessions.create("user-1", now);
  const resumed = await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, setup.dependencies);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status !== "session_loaded") return;
  assert.equal(resumed.lastRecommendation, null);
  const followup = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId,
    expectedRevision: 0, message: "Why this restaurant?"}, setup.dependencies);
  assert.equal(followup.status, "clarification");
  assert.equal(places.calls, 0);
  const fresh = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId,
    expectedRevision: 1, message: "Find restaurants", origin}, setup.dependencies);
  assert.equal(fresh.status, "recommendation");
  assert.ok(places.calls > 0);
});

test("new recommendation requests continue through the interpreter and search", async () => {
  for (const message of ["Find more Korean restaurants.", "Can you recommend something cheaper?",
    "Other than these, what else can you recommend?"]) {
    const places = new MockPlaces([place("ramen")]);
    const setup = dependencies([interpretation()], places);
    await setup.sessions.create("user-1", now);
    assert.ok(setup.sessions.value);
    setup.sessions.value.lastRecommendation = {
      kind: "recommendation_reference", version: 1,
      generationId: "generation-1", messageId: "message-1",
      mainPlaceIds: ["place-one"], alternativePlaceIds: [],
    };
    let detailsCalls = 0;
    const deps = {...setup.dependencies, history: {details: async () => {
      detailsCalls++;
      return null;
    }}};
    const response = await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0, message, origin,
    }, deps);
    assert.equal(response.status, "recommendation");
    assert.equal(detailsCalls, 0);
    assert.ok(places.calls > 0);
    assert.equal(setup.dependencies.transport.calls.length, 1);
  }
});

test("reference-only follow-up explains the limitation without another Places call", async () => {
  const places = new MockPlaces([place("ramen")]);
  const setup = dependencies([
    interpretation(),
    interpretation({
      intent: "explain",
      explanationTarget: {kind: "restaurant_reason", placeId: "ramen"},
    }),
  ], places);
  await setup.sessions.create("user-1", now);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend somewhere", origin,
  }, setup.dependencies);
  const callsAfterRecommendation = places.calls;
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1,
    message: "Why did you recommend this restaurant?",
  }, setup.dependencies);

  assert.equal(response.status, "clarification");
  if (response.status !== "clarification") return;
  assert.match(response.question, /can't access the details/i);
  assert.equal(setup.sessions.value?.lastRecommendation &&
    "kind" in setup.sessions.value.lastRecommendation &&
    setup.sessions.value.lastRecommendation.kind, "recommendation_reference");
  assert.equal(places.calls, callsAfterRecommendation);
});

test("stored official evidence is never reused on resume or explanation", async () => {
  const places = new MockPlaces([place("outlet")]);
  const setup = dependencies([
    interpretation(),
    interpretation({
      intent: "explain",
      explanationTarget: {kind: "restaurant_reason", placeId: "outlet"},
    }),
  ], places);
  await setup.sessions.create("user-1", now);
  const first = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend somewhere", origin,
  }, setup.dependencies);
  assert.equal(first.status, "recommendation");
  if (first.status !== "recommendation" || !setup.sessions.value) return;
  const stored = structuredClone(first.recommendation);
  setup.sessions.value.lastRecommendation = stored;
  stored.mainResults[0].halalStatus = "officially_verified";
  stored.mainResults[0].explanations.push({
    code: "officially_verified_halal",
    text: "Old verification must not be displayed.",
    evidenceSource: "manual_official_directory",
  });
  const count = places.calls;
  const resumed = await orchestrateAssistantTurn("user-1", {
    action: "resume_chat", sessionId,
  }, setup.dependencies);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status !== "session_loaded") return;
  assert.equal(resumed.lastRecommendation, null);
  assert.equal(resumed.recommendationRefreshRequired, true);
  const explained = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1,
    message: "Why this restaurant?",
  }, setup.dependencies);
  assert.equal(explained.status, "clarification");
  if (explained.status !== "clarification") return;
  assert.match(explained.question, /new recommendations/i);
  assert.equal(setup.sessions.value?.lastRecommendation, null);
  assert.equal(places.calls, count);
});

test("legacy stored response fields and official explanation dates are not returned", async () => {
  const setup = dependencies([interpretation()], new MockPlaces([place("a")]));
  await setup.sessions.create("user-1", now);
  const first = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0, message: "Recommend", origin,
  }, setup.dependencies);
  assert.equal(first.status, "recommendation");
  if (first.status !== "recommendation" || !setup.sessions.value) return;
  const stored = structuredClone(first.recommendation);
  setup.sessions.value.lastRecommendation = stored;
  const item = stored.mainResults[0] as typeof stored.mainResults[number] & {
    officialHalalCheckedAt?: string;
  };
  item.officialHalalCheckedAt = "2026-11-16T00:00:00.000Z";
  item.explanations.push({code: "officially_verified_halal",
    text: "Listed in the official Halal directory when checked on 2026-11-16; status may have changed since the check.",
    evidenceSource: "manual_official_directory"});
  const explained = buildGroundedExplanation({kind: "restaurant_reason", placeId: "a"}, stored);
  assert.ok(explained);
  assert.equal(JSON.stringify(explained).includes("2026-11-16"), false);
  const resumed = await orchestrateAssistantTurn("user-1", {
    action: "resume_chat", sessionId,
  }, setup.dependencies);
  assert.equal(JSON.stringify(resumed).includes("officialHalalCheckedAt"), false);
  assert.equal(JSON.stringify(resumed).includes("2026-11-16"), false);
  assert.equal(item.officialHalalCheckedAt, "2026-11-16T00:00:00.000Z");
});

test("successful zero eligible restaurants is a structured no-results response", async () => {
  const setup = dependencies([interpretation({operations: [{
    kind: "set", field: "hard_minimum_rating", value: 5,
  }]})], new MockPlaces([place("low", {rating: 4})]));
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Only places rated at least 5", origin,
  }, setup.dependencies);
  assert.equal(response.status, "no_results");
  if (response.status === "no_results") {
    assert.equal(response.recommendation.counts.excluded, 1);
  }
});

test("ambiguity returns clarification without running Google Places", async () => {
  const places = new MockPlaces([place("unused")]);
  const setup = dependencies([interpretation({
    intent: "clarify",
    ambiguities: [{
      code: "unclear_distance",
      message: "The requested distance is unclear.",
      fields: ["hard_max_distance_km"],
    }],
    clarificationQuestion: "How far should I search?",
  })], places);
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Somewhere not too far",
  }, setup.dependencies);
  assert.equal(response.status, "clarification");
  if (response.status === "clarification") {
    assert.equal(response.question, "How far should I search?");
  }
  assert.equal(setup.sessions.commits[0].userMessage, "Somewhere not too far");
  assert.equal(setup.sessions.commits[0].assistantMessage, "More information was requested.");
  const resumed = await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, setup.dependencies);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status === "session_loaded") {
    assert.equal(resumed.messages[0].text, "Somewhere not too far");
    assert.equal(resumed.messages[1].text, "More information was requested.");
  }
  assert.equal(places.calls, 0);
});

test("accepted legacy snapshots never ground Gemini with restaurant data", async () => {
  const places = new MockPlaces([place("legacy-place")]);
  const setup = dependencies([interpretation(), interpretation()], places);
  await setup.sessions.create("user-1", now);
  const first = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0, message: "Recommend somewhere", origin,
  }, setup.dependencies);
  assert.equal(first.status, "recommendation");
  if (first.status !== "recommendation" || !setup.sessions.value) return;
  assert.ok(first.recommendation.explanationContext);
  assert.doesNotMatch(
    JSON.stringify(setup.sessions.commits), /explanationContext/,
  );
  const legacy = structuredClone(first.recommendation);
  assert.ok(legacy.explanationContext);
  delete legacy.explanationContext; // Legacy snapshots predate this transient field.
  assert.equal(safeStoredRecommendation(legacy).recommendation, null);
  for (const result of [...legacy.mainResults, ...legacy.alternatives]) {
    // The legacy schema predates photo-source metadata.
    delete (result.restaurant as Partial<typeof result.restaurant>).photoGoogleMapsUri;
  }
  assert.notEqual(safeStoredRecommendation(legacy).recommendation, null);
  setup.sessions.value.lastRecommendation = legacy;
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1, message: "Find more", origin,
  }, setup.dependencies);
  const call = setup.dependencies.transport.calls[1];
  assert.deepEqual(call.grounding, {restaurants: []});
  assert.doesNotMatch(JSON.stringify(call), /legacy-place/);
});

test("a single most important criterion reaches ranking and is saved", async () => {
  // Evaluation request RW05. The near place is rated lower than the far one.
  const search = async (priority: boolean) => {
    const setup = dependencies([interpretation({operations: [
      {kind: "set", field: "hard_halal_required", value: true},
      ...(priority ? [{
        kind: "set", field: "ahp_priorities",
        value: [{kind: "most_important", criteria: ["distance"]}],
      }] : []),
    ] as never})], new MockPlaces([
      place("near", {
        types: ["halal_restaurant", "restaurant"],
        location: {latitude: 3.01, longitude: 101},
        rating: 3, userRatingCount: 5,
      }),
      place("far", {
        types: ["halal_restaurant", "restaurant"],
        location: {latitude: 3.02, longitude: 101},
        rating: 5, userRatingCount: 5000,
      }),
      place("no-halal", {location: {latitude: 3.001, longitude: 101}}),
    ]));
    await setup.sessions.create("user-1", now);
    const response = await orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0,
      message: "Halal is required and distance is the most important criterion.",
      origin,
    }, setup.dependencies);
    assert.equal(response.status, "recommendation");
    if (response.status !== "recommendation") throw new Error("unexpected");
    const items = response.recommendation.mainResults;
    assert.deepEqual(items.map((item) => item.restaurant.placeId).sort(),
      ["far", "near"]);
    return {
      saved: setup.sessions.value?.state.ahpPriorities,
      near: items.find((item) => item.restaurant.placeId === "near")
        ?.relativeCloseness ?? 0,
    };
  };
  const usual = await search(false);
  const prioritised = await search(true);
  assert.deepEqual(usual.saved, []);
  assert.deepEqual(prioritised.saved,
    [{kind: "most_important", criteria: ["distance"]}]);
  assert.ok(prioritised.near > usual.near + 0.05);
});

test("deterministic AHP conflict becomes a safe clarification", async () => {
  const places = new MockPlaces([place("unused")]);
  const setup = dependencies([interpretation({operations: [{
    kind: "set",
    field: "ahp_priorities",
    value: [
      {
        kind: "more_important_than",
        criterion: "price",
        otherCriterion: "distance",
      },
      {
        kind: "more_important_than",
        criterion: "distance",
        otherCriterion: "price",
      },
    ],
  }]})], places);
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Price above distance and distance above price",
    origin,
  }, setup.dependencies);
  assert.equal(response.status, "clarification");
  if (response.status === "clarification") {
    assert.equal(response.issues[0]?.code, "priority_conflict");
  }
  assert.equal(places.calls, 0);
  assert.deepEqual(setup.sessions.value?.state.ahpPriorities, []);
});

test("stale expected revision is rejected before another model call", async () => {
  const setup = dependencies([interpretation()], new MockPlaces([place("outlet")]));
  await setup.sessions.create("user-1", now);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend something", origin,
  }, setup.dependencies);
  await assert.rejects(
    orchestrateAssistantTurn("user-1", {
      action: "turn", sessionId, expectedRevision: 0,
      message: "Something else", origin,
    }, setup.dependencies),
    AssistantSessionConflictError,
  );
  assert.equal(setup.dependencies.transport.calls.length, 1);
});

test("bounded interpretation timeout aborts transport and returns safe failure", async () => {
  let aborted = false;
  const transport = {
    interpret: async (input: {signal?: AbortSignal}): Promise<unknown> =>
      new Promise((resolve, reject) => {
        void resolve;
        input.signal?.addEventListener("abort", () => {
          aborted = true;
          reject(new VertexAssistantTransportError("timeout", "timed out"));
        }, {once: true});
      }),
  };
  const sessions = new MemorySessions();
  await sessions.create("user-1", now);
  await assert.rejects(orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend something", origin,
  }, {
    transport,
    sessions,
    recommendation: {
      loadProfile: async () => ({exists: false, data: undefined}),
      placesTransport: new MockPlaces([]),
    },
    now: () => now,
    interpretationTimeoutMs: 5,
  }), (error: unknown) => error instanceof AssistantTurnFailure &&
    error.kind === "timeout");
  assert.equal(aborted, true);
});

test("user-controlled deletion removes the authenticated user's session", async () => {
  const setup = dependencies([], new MockPlaces([]));
  await setup.sessions.create("user-1", now);
  const response = await orchestrateAssistantTurn("user-1", {
    action: "delete_session", sessionId,
  }, setup.dependencies);
  assert.deepEqual(response, {status: "session_deleted", sessionId, physicalDeletion: "complete"});
  assert.equal(setup.sessions.value, null);
});

test("persisted chats can be listed and resumed after an app restart", async () => {
  const setup = dependencies([interpretation()], new MockPlaces([place("outlet")]));
  await setup.sessions.create("user-1", now);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 0,
    message: "Recommend something", origin,
  }, setup.dependencies);

  const listed = await orchestrateAssistantTurn("user-1", {
    action: "list_chats",
  }, setup.dependencies);
  assert.equal(listed.status, "session_list");
  if (listed.status === "session_list") {
    assert.equal(listed.sessions[0]?.sessionId, sessionId);
  }

  const resumed = await orchestrateAssistantTurn("user-1", {
    action: "resume_chat", sessionId,
  }, setup.dependencies);
  assert.equal(resumed.status, "session_loaded");
  if (resumed.status === "session_loaded") {
    assert.equal(resumed.messages.length, 2);
    assert.equal(resumed.lastRecommendation, null);
    assert.equal(resumed.recommendationRefreshRequired, true);
  }
});

test("title derives from first message and rename preserves retention and later turns", async () => {
  const setup = dependencies([interpretation(), interpretation()], new MockPlaces([place("outlet")]));
  const created = await setup.sessions.create("user-1", now);
  const first = await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: created.revision,
    message: "  Recommend   something  ", origin,
  }, setup.dependencies);
  assert.ok("session" in first);
  if ("session" in first) assert.equal(first.session.title, "Recommend something");
  const originalExpiry = setup.sessions.value!.expiresAt.getTime();
  const renamed = await orchestrateAssistantTurn("user-1", {
    action: "rename_chat", sessionId, title: "  Favourite lunch  ",
  }, setup.dependencies);
  assert.equal(renamed.status, "session_renamed");
  if (renamed.status === "session_renamed") assert.equal(renamed.session.title, "Favourite lunch");
  assert.equal(setup.sessions.value!.expiresAt.getTime(), originalExpiry);
  await orchestrateAssistantTurn("user-1", {
    action: "turn", sessionId, expectedRevision: 1, message: "More", origin,
  }, setup.dependencies);
  assert.equal(setup.sessions.value!.title, "Favourite lunch");
});
