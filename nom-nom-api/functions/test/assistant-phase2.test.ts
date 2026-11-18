/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  AssistantInterpretation,
  AssistantSessionCommit,
  AssistantSessionConflictError,
  AssistantSessionRecord,
  AssistantSessionRepository,
  AssistantTurnFailure,
  MockAssistantInterpretationTransport,
  VertexAssistantTransportError,
  createAssistantConversationState,
  orchestrateAssistantTurn,
  validateAssistantTurnRequest,
  vertexAssistantDiagnostic,
} from "../src/assistant/index.js";
import {
  GooglePlacesPage,
  PlacesTransport,
} from "../src/recommendation/retrieval/contracts.js";

const origin = {source: "gps" as const, latitude: 3, longitude: 101};
const sessionId = "00000000-0000-4000-8000-000000000001";
const now = new Date("2026-11-17T00:00:00.000Z");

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
    httpStatus: 403,
    errorCode: "PERMISSION_DENIED",
    errorCategory: "ApiError",
    modelId: "gemini-3.5-flash",
    vertexLocation: "global",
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

  assert.equal(diagnostic.httpStatus, 503);
  assert.equal(diagnostic.errorCode, null);
  assert.equal(diagnostic.errorCategory, "upstream_error");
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
  constructor(private readonly places: unknown[]) {}
  async searchNearby(): Promise<GooglePlacesPage> {
    this.calls += 1;
    return {places: this.places};
  }
  async searchText(): Promise<GooglePlacesPage> {
    this.calls += 1;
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

  async loadMessages(): Promise<Array<{
    role: "user" | "assistant";
    text: string;
    responseKind: string | null;
    createdAt: Date;
  }>> {
    return this.commits.flatMap((commit) => [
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
      },
    ]);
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
      revision: this.value.revision + 1,
      state: structuredClone(commit.state),
      lastRecommendation: structuredClone(commit.lastRecommendation),
      updatedAt: commit.now,
      expiresAt: new Date(commit.now.getTime() + 30 * 86400000),
    };
    return structuredClone(this.value);
  }

  async delete(): Promise<boolean> {
    if (this.value === null) return false;
    this.value = null;
    return true;
  }
}

function dependencies(
  outputs: unknown[],
  places: MockPlaces,
  sessions = new MemorySessions(),
  profile: Record<string, unknown> = {},
) {
  return {
    dependencies: {
      transport: new MockAssistantInterpretationTransport(outputs),
      sessions,
      recommendation: {
        loadProfile: async () => ({exists: true, data: profile}),
        placesTransport: places,
      },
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

test("grounded explanation uses stored evidence without another Places call", async () => {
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

  assert.equal(response.status, "explanation");
  if (response.status !== "explanation") return;
  assert.equal(response.explanation.placeId, "ramen");
  assert.ok(response.explanation.points.length > 0);
  assert.equal(places.calls, callsAfterRecommendation);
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
  assert.equal(places.calls, 0);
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
  const setup = dependencies([interpretation()], new MockPlaces([place("a")]));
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
  assert.deepEqual(response, {status: "session_deleted", sessionId});
  assert.equal(setup.sessions.value, null);
});

test("persisted chats can be listed and resumed after an app restart", async () => {
  const setup = dependencies([interpretation()], new MockPlaces([place("a")]));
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
    assert.equal(resumed.lastRecommendation?.mainResults[0]?.restaurant.placeId, "a");
  }
});
