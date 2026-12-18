/* eslint-disable valid-jsdoc, require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {
  AssistantInterpretation,
  MockAssistantInterpretationTransport,
  createAssistantConversationState,
  interpretAssistantMessage,
  reduceAssistantConversation,
  validateAssistantInterpretation,
} from "../src/assistant/index.js";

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

test("strict schema rejects unsupported fields and invented cuisines", () => {
  assert.throws(() => validateAssistantInterpretation({
    ...interpretation(),
    unsupported: true,
  }), /unsupported fields/);
  assert.throws(() => validateAssistantInterpretation(interpretation({
    operations: [{
      kind: "set",
      field: "soft_cuisines",
      value: ["martian_food"],
    } as never],
  })), /not supported/);
});

test("validator keeps soft, hard, and AHP meaning separate", () => {
  const result = validateAssistantInterpretation(interpretation({
    operations: [
      {kind: "set", field: "soft_cuisines", value: ["japanese"]},
      {kind: "set", field: "hard_max_distance_km", value: 3},
      {kind: "set", field: "hard_halal_required", value: true},
      {
        kind: "set",
        field: "ahp_priorities",
        value: [{kind: "most_important", criteria: ["distance", "price"]}],
      },
    ],
  }));

  assert.deepEqual(result.operations, [
    {kind: "set", field: "soft_cuisines", value: ["japanese"]},
    {kind: "set", field: "hard_max_distance_km", value: 3},
    {kind: "set", field: "hard_halal_required", value: true},
    {
      kind: "set",
      field: "ahp_priorities",
      value: [{kind: "most_important", criteria: ["distance", "price"]}],
    },
  ]);
});

test("most_important takes one criterion; equally_important needs two", () => {
  const parse = (kind: string, criteria: unknown) =>
    validateAssistantInterpretation(interpretation({operations: [{
      kind: "set", field: "ahp_priorities", value: [{kind, criteria}],
    } as never]}));

  for (const criterion of [
    "cuisine_match", "distance", "price", "rating", "popularity",
  ]) {
    assert.deepEqual(parse("most_important", [criterion]).operations[0].value,
      [{kind: "most_important", criteria: [criterion]}]);
    assert.throws(() => parse("equally_important", [criterion]),
      /between 2 and 5 criteria/);
  }
  assert.doesNotThrow(() => parse("equally_important", ["distance", "price"]));
  for (const criteria of [
    [], "distance", ["distance", "distance"], ["location"],
    ["cuisine_match", "distance", "price", "rating", "popularity", "distance"],
  ]) {
    assert.throws(() => parse("most_important", criteria));
  }
});

test("an accepted pairwise priority is applied, not called a conflict", () => {
  const result = reduceAssistantConversation(
    createAssistantConversationState(),
    validateAssistantInterpretation(interpretation({operations: [{
      kind: "set",
      field: "ahp_priorities",
      value: [{
        kind: "more_important_than",
        criterion: "distance",
        otherCriterion: "cuisine_match",
      }],
    }]})),
    {profileHalalRequired: false},
  );
  assert.equal(result.kind, "applied");
});

test("vague cheap and closer preferences do not invent numeric limits", () => {
  const parsed = validateAssistantInterpretation(interpretation({
    operations: [
      {kind: "set", field: "soft_price_preference", value: "lower"},
      {kind: "set", field: "soft_distance_preference", value: "closer"},
    ],
  }));
  const result = reduceAssistantConversation(
    createAssistantConversationState(),
    parsed,
    {profileHalalRequired: false},
  );

  assert.equal(result.kind, "applied");
  if (result.kind !== "applied") return;
  assert.equal(result.state.soft.preferLowerPrice, true);
  assert.equal(result.state.soft.preferCloser, true);
  assert.equal(result.state.soft.budgetMyr, undefined);
  assert.equal(result.state.hard.budget, undefined);
});

test("follow-up retains old constraints and replaces only named fields", () => {
  const initial = reduceAssistantConversation(
    createAssistantConversationState(),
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
    {profileHalalRequired: false},
  );
  assert.equal(initial.kind, "applied");
  if (initial.kind !== "applied") return;

  const refined = reduceAssistantConversation(initial.state, interpretation({
    intent: "refine",
    operations: [{
      kind: "replace",
      field: "hard_budget",
      value: {amountMyr: 20, mode: "flexible"},
    }],
  }), {profileHalalRequired: false});
  assert.equal(refined.kind, "applied");
  if (refined.kind !== "applied") return;
  assert.deepEqual(refined.state.hard.cuisine?.cuisineIds, ["japanese"]);
  assert.equal(refined.state.hard.budget?.amountMyr, 20);
});

test("explicit removal clears chat budget but Profile Halal stays mandatory", () => {
  const state = createAssistantConversationState();
  state.hard.budget = {amountMyr: 30, mode: "strict"};
  state.hard.halalRequired = true;
  const result = reduceAssistantConversation(state, interpretation({
    intent: "refine",
    operations: [
      {kind: "remove", field: "hard_budget"},
      {kind: "remove", field: "hard_halal_required"},
    ],
  }), {profileHalalRequired: true});

  assert.equal(result.kind, "applied");
  if (result.kind !== "applied") return;
  assert.equal(result.state.hard.budget, undefined);
  assert.equal(result.state.hard.halalRequired, undefined);
  assert.equal(result.effectiveHalalRequired, true);
  assert.deepEqual(result.notices, ["Saved Profile Halal remains mandatory."]);
});

test("set and replace semantics reject stale follow-up mutations", () => {
  const state = createAssistantConversationState();
  state.hard.maxDistanceKm = 5;
  assert.throws(() => reduceAssistantConversation(state, interpretation({
    intent: "refine",
    operations: [{kind: "set", field: "hard_max_distance_km", value: 3}],
  }), {profileHalalRequired: false}), /already exists/);
  assert.throws(() => reduceAssistantConversation(
    createAssistantConversationState(),
    interpretation({
      intent: "refine",
      operations: [{
        kind: "replace",
        field: "hard_max_distance_km",
        value: 3,
      }],
    }),
    {profileHalalRequired: false},
  ), /does not exist/);
});

test("ambiguity and contradiction preserve state and request clarification", () => {
  const state = createAssistantConversationState();
  state.hard.maxDistanceKm = 3;
  const parsed = validateAssistantInterpretation(interpretation({
    intent: "clarify",
    operations: [],
    ambiguities: [{
      code: "unclear_budget",
      message: "Cheap has no numeric limit.",
      fields: ["hard_budget"],
    }],
    contradictions: [{
      code: "distance_conflict",
      message: "Two incompatible distance limits were requested.",
      fields: ["hard_max_distance_km"],
    }],
    clarificationQuestion: "Which distance and budget should I use?",
  }));
  const result = reduceAssistantConversation(
    state,
    parsed,
    {profileHalalRequired: false},
  );

  assert.equal(result.kind, "clarification_required");
  assert.equal(result.state.revision, 0);
  assert.equal(result.state.hard.maxDistanceKm, 3);
});

test("ambiguous output cannot mutate preferences before clarification", () => {
  assert.throws(() => validateAssistantInterpretation(interpretation({
    intent: "clarify",
    operations: [{kind: "set", field: "hard_max_distance_km", value: 3}],
    ambiguities: [{
      code: "unclear_distance",
      message: "Distance is unclear.",
      fields: ["hard_max_distance_km"],
    }],
    clarificationQuestion: "Did you mean within 3 km?",
  })), /cannot mutate preferences/);
});

test("contradictory AHP relationships are rejected before recommendation", () => {
  assert.throws(() => reduceAssistantConversation(
    createAssistantConversationState(),
    interpretation({operations: [{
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
    }]}),
    {profileHalalRequired: false},
  ), /constraints|priority/i);
});

test("explain intent is grounded and never changes recommendation state", () => {
  const state = createAssistantConversationState();
  state.hard.maxDistanceKm = 2;
  const parsed = validateAssistantInterpretation(interpretation({
    intent: "explain",
    explanationTarget: {kind: "restaurant_reason", placeId: "place-123"},
  }));
  const result = reduceAssistantConversation(
    state,
    parsed,
    {profileHalalRequired: false},
  );

  assert.equal(result.kind, "explanation");
  if (result.kind !== "explanation") return;
  assert.deepEqual(result.target, {
    kind: "restaurant_reason",
    placeId: "place-123",
  });
  assert.equal(result.state.hard.maxDistanceKm, 2);
  assert.equal(result.state.revision, 0);
});

test("match explanation requires no new recommendation operation", () => {
  const parsed = validateAssistantInterpretation(interpretation({
    intent: "explain",
    explanationTarget: {kind: "match_score"},
  }));
  assert.equal(parsed.explanationTarget?.kind, "match_score");
  assert.throws(() => validateAssistantInterpretation(interpretation({
    intent: "explain",
    explanationTarget: {kind: "match_score"},
    operations: [{kind: "set", field: "search_query", value: "ramen"}],
  })), /no preference operations/);
});

test("New Chat reset clears conversation but keeps effective Profile Halal", () => {
  const state = createAssistantConversationState();
  state.soft.cuisineIds = ["japanese"];
  state.hard.maxDistanceKm = 3;
  state.revision = 4;
  const result = reduceAssistantConversation(state, interpretation({
    intent: "reset",
  }), {profileHalalRequired: true});

  assert.equal(result.kind, "applied");
  if (result.kind !== "applied") return;
  assert.deepEqual(result.state.soft, {});
  assert.deepEqual(result.state.hard, {});
  assert.equal(result.state.revision, 5);
  assert.equal(result.effectiveHalalRequired, true);
});

test("mocked Gemini transport records input without a live API", async () => {
  const output = interpretation();
  const transport = new MockAssistantInterpretationTransport([output]);
  const state = createAssistantConversationState();
  const received = await interpretAssistantMessage(transport, {
    message: "Find Japanese food",
    state,
    language: "en",
  });

  assert.deepEqual(received, output);
  assert.equal(transport.calls.length, 1);
  assert.equal(transport.calls[0].message, "Find Japanese food");
  assert.notEqual(transport.calls[0].state, state);
});

test("transport gateway rejects malformed Gemini output", async () => {
  const transport = new MockAssistantInterpretationTransport([{
    ...interpretation(),
    operations: [{kind: "set", field: "hard_budget", value: {amountMyr: -1}}],
  }]);

  await assert.rejects(() => interpretAssistantMessage(transport, {
    message: "Keep it under minus one ringgit",
    state: createAssistantConversationState(),
    language: "en",
  }), /amountMyr|unsupported fields/);
});
