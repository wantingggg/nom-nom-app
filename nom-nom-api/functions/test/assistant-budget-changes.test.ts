/* eslint-disable valid-jsdoc, require-jsdoc, max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {createAssistantConversationState, conversationChatbotPreferences, reduceAssistantConversation} from "../src/assistant/reducer.js";
import {AssistantConversationState, AssistantPreferenceOperation} from "../src/assistant/contracts.js";
import {CuisineId} from "../src/recommendation/contracts.js";
import {orchestrateRecommendation} from "../src/recommendation/orchestrator.js";
import {toPublicRecommendationResponse} from "../src/recommendation/public-response.js";
import {GooglePlacesPage, PlacesTransport, TextSearchBody} from "../src/recommendation/retrieval/contracts.js";

// The operations stand in for Gemini's output; these tests do not call it.

type Operation = AssistantPreferenceOperation;
const op = (kind: string, field: string, value?: unknown) =>
  ({kind, field, ...(value === undefined ? {} : {value})}) as Operation;
const soft = (amount: number, kind = "set") => op(kind, "soft_budget_myr", amount);
const hard = (amountMyr: number, kind = "set", mode = "flexible") =>
  op(kind, "hard_budget", {amountMyr, mode});

/** Applies one list of operations per user message. */
function chat(...turns: Operation[][]): AssistantConversationState {
  return turns.reduce((state, operations) => {
    const result = reduceAssistantConversation(state, {
      schemaVersion: 1, language: "en", intent: "refine", operations,
      ambiguities: [], contradictions: [], clarificationQuestion: null, explanationTarget: null,
    }, {profileHalalRequired: false});
    assert.equal(result.kind, "applied");
    return result.state;
  }, createAssistantConversationState());
}
const budgets = (state: AssistantConversationState) =>
  [state.soft.budgetMyr ?? null, state.hard.budget?.amountMyr ?? null];

const myr = (units: number) => ({currencyCode: "MYR", units: String(units)});
const place = (id: string, types: string[], price?: [number, number], index = 0) => ({
  id, displayName: {text: id}, location: {latitude: 3.001 + index * 0.001, longitude: 101},
  primaryType: types[0], types: [...types, "restaurant", "food"], businessStatus: "OPERATIONAL",
  rating: 4.3, userRatingCount: 120,
  ...(price === undefined ? {} : {priceRange: {startPrice: myr(price[0]), endPrice: myr(price[1])}}),
});
const priced = [
  place("10-20", ["cafe"], [10, 20], 0), place("20-30", ["cafe"], [20, 30], 1),
  place("20-40", ["cafe"], [20, 40], 2), place("31-38", ["cafe"], [31, 38], 3),
  place("45-60", ["cafe"], [45, 60], 4), place("unknown", ["cafe"], undefined, 5),
];

class Transport implements PlacesTransport {
  readonly calls: string[] = [];
  readonly bodies: TextSearchBody[] = [];
  constructor(private readonly byPhrase: Record<string, unknown[]> = {}, private readonly nearby: unknown[] = priced) {}
  async searchNearby(): Promise<GooglePlacesPage> {
    this.calls.push("nearby");
    return {places: this.nearby};
  }
  async searchText(body: TextSearchBody): Promise<GooglePlacesPage> {
    this.calls.push(`text:${body.textQuery}`);
    this.bodies.push(body);
    return {places: body.locationBias === undefined ? this.byPhrase[body.textQuery] ?? [] : []};
  }
}

async function search(state: AssistantConversationState, profileBudget?: number, transport = new Transport()) {
  const response = toPublicRecommendationResponse(await orchestrateRecommendation("user", {
    mode: "ai", origin: {source: "selected_area", latitude: 3, longitude: 101, label: "Testville"},
    chatbot: conversationChatbotPreferences(state),
    ...(state.searchQuery === undefined ? {} : {searchQuery: state.searchQuery}),
  }, {
    loadProfile: async () => profileBudget === undefined ? {exists: false, data: null} :
      {exists: true, data: {budgetPerPerson: profileBudget}},
    placesTransport: transport,
  }), true);
  return {
    response,
    main: response.mainResults.map((item) => item.restaurant.placeId).sort(),
    alternatives: response.alternatives.map((item) => item.restaurant.placeId).sort(),
    ranking: [...response.mainResults, ...response.alternatives].map((item) =>
      [item.restaurant.placeId, item.topsisRank, item.relativeCloseness, item.budgetGroup]),
    assessed: new Set(response.mainResults.concat(response.alternatives)
      .flatMap((item) => item.priceAssessments.map((value) => value.budgetMyr))),
    preferred: response.explanationContext?.soft.budgetMyr,
    limits: response.explanationContext?.constraints.budgets.map((item) => item.amountMyr),
  };
}

test("a new budget of the same type replaces the old amount", () => {
  assert.deepEqual(budgets(chat([soft(30)], [soft(50, "replace")])), [50, null]);
  assert.deepEqual(budgets(chat([hard(30)], [hard(25, "replace")])), [null, 25]);
  assert.equal(chat([hard(30)], [hard(30, "replace", "strict")]).hard.budget?.mode, "strict");
});

test("changing the budget type clears the old budget, however it is interpreted", () => {
  for (const turn of [
    [hard(25)], [hard(25, "replace")],
    [op("remove", "soft_budget_myr"), hard(25)], [hard(25), op("remove", "soft_budget_myr")],
    [op("remove", "soft_budget_myr"), hard(25, "replace")],
  ]) assert.deepEqual(budgets(chat([soft(30)], turn)), [null, 25], JSON.stringify(turn));
  for (const turn of [
    [soft(40)], [soft(40, "replace")],
    [op("remove", "hard_budget"), soft(40)], [soft(40), op("remove", "hard_budget")],
  ]) assert.deepEqual(budgets(chat([hard(30)], turn)), [40, null], JSON.stringify(turn));
});

test("a preferred and a maximum budget named together are both kept", () => {
  assert.deepEqual(budgets(chat([soft(25), hard(30)])), [25, 30]);
  assert.deepEqual(budgets(chat([hard(40)], [soft(25), hard(30, "replace")])), [25, 30]);
  assert.deepEqual(budgets(chat([soft(40)], [soft(25, "replace"), hard(30)])), [25, 30]);
  // "Keep around RM25, but no more than RM30."
  assert.deepEqual(budgets(chat([soft(25)], [op("keep", "soft_budget_myr"), hard(30)])), [25, 30]);
  // Updating or removing one of the two leaves the other alone.
  const both = [soft(25), hard(30)];
  assert.deepEqual(budgets(chat(both, [soft(20, "replace")])), [20, 30]);
  assert.deepEqual(budgets(chat(both, [hard(35, "replace")])), [25, 35]);
  assert.deepEqual(budgets(chat(both, [op("remove", "hard_budget")])), [25, null]);
  assert.deepEqual(budgets(chat(both, [op("remove", "soft_budget_myr")])), [null, 30]);
});

test("removing the budget clears whichever type the chat has", () => {
  for (const field of ["soft_budget_myr", "hard_budget"]) {
    assert.deepEqual(budgets(chat([soft(30)], [op("remove", field)])), [null, null]);
    assert.deepEqual(budgets(chat([hard(30)], [op("remove", field)])), [null, null]);
  }
  const all = [op("remove", "soft_budget_myr"), op("remove", "hard_budget")];
  for (const start of [[soft(30)], [hard(30)], [soft(25), hard(30)], []]) {
    assert.deepEqual(budgets(chat(start, all)), [null, null]);
  }
});

test("a removal naming the wrong type never clears a budget this turn keeps or changes", () => {
  assert.deepEqual(budgets(chat([soft(30)], [op("remove", "hard_budget"), op("keep", "soft_budget_myr")])), [30, null]);
  assert.deepEqual(budgets(chat([soft(30)], [op("remove", "hard_budget"), soft(50, "replace")])), [50, null]);
  assert.deepEqual(budgets(chat([hard(30)], [op("remove", "soft_budget_myr"), op("keep", "hard_budget")])), [null, 30]);
});

test("unrelated changes keep the budget", () => {
  const unrelated = [
    op("set", "soft_cuisines", ["japanese"]), op("set", "hard_max_distance_km", 3),
    op("set", "hard_halal_required", true), op("set", "location_query", "Klang"),
    op("set", "search_query", "ramen"), op("set", "hard_minimum_rating", 4),
    op("set", "ahp_priorities", [{kind: "most_important", criteria: ["distance"]}]),
    op("remove", "hard_cuisines"),
  ];
  for (const change of unrelated) {
    assert.deepEqual(budgets(chat([soft(30)], [change])), [30, null], change.field);
    assert.deepEqual(budgets(chat([hard(30)], [change])), [null, 30], change.field);
    assert.deepEqual(budgets(chat([soft(25), hard(30)], [change])), [25, 30], change.field);
  }
});

test("other fields still reject a replace without a saved value", () => {
  assert.throws(() => chat([soft(30)], [op("replace", "hard_max_distance_km", 3)]), /does not exist/);
  assert.throws(() => chat([], [hard(30, "replace")]), /does not exist/);
  assert.throws(() => chat([soft(30)], [soft(50)]), /already exists/);
});

test("after each change, results match a new chat that only had the final budget", async () => {
  const changes: Array<[string, Operation[][], Operation[]]> = [
    ["soft to soft", [[soft(30)], [soft(50, "replace")]], [soft(50)]],
    ["hard to hard", [[hard(30)], [hard(40, "replace")]], [hard(40)]],
    ["soft to hard", [[soft(20)], [hard(40)]], [hard(40)]],
    ["hard to soft", [[hard(30)], [soft(40)]], [soft(40)]],
    ["hard to strict", [[hard(40)], [hard(40, "replace", "strict")]], [hard(40, "set", "strict")]],
    ["removed", [[hard(30)], [op("remove", "hard_budget")]], []],
  ];
  for (const [name, turns, only] of changes) {
    for (const profile of [undefined, 25]) {
      const after = await search(chat(...turns), profile);
      const fresh = await search(chat(only), profile);
      assert.deepEqual(after.ranking, fresh.ranking, name);
      assert.deepEqual(after.response.explanationContext, fresh.response.explanationContext, name);
    }
  }
});

test("eligibility, Alternatives and explained budgets follow the latest budget", async () => {
  const everything = ["10-20", "20-30", "20-40", "31-38", "45-60", "unknown"];
  const softer = await search(chat([hard(30)], [soft(40)]), 25);
  assert.deepEqual([softer.main, softer.alternatives], [everything, []]);
  assert.deepEqual([softer.preferred, softer.limits, [...softer.assessed]], [40, [], []]);

  const limit = await search(chat([soft(20)], [hard(40)]));
  assert.deepEqual([limit.main, limit.alternatives], [["10-20", "20-30", "20-40", "31-38"], ["unknown"]]);
  assert.deepEqual([limit.preferred, limit.limits, [...limit.assessed]], [null, [40], [40]]);

  const strict = await search(chat([soft(30)], [hard(30, "set", "strict")]));
  assert.deepEqual([strict.main, strict.alternatives], [["10-20", "20-30"], []]);

  const both = await search(chat([soft(20), hard(30)]));
  assert.deepEqual([both.main, both.alternatives], [["10-20", "20-30"], ["20-40", "unknown"]]);
  assert.deepEqual([both.preferred, both.limits], [20, [30]]);

  // Without a chat budget the saved Profile budget is the preference again.
  const removed = await search(chat([hard(30)], [op("remove", "hard_budget")]), 25);
  assert.deepEqual([removed.main, removed.alternatives], [everything, []]);
  assert.deepEqual([removed.preferred, removed.limits], [25, []]);
});

const foods: Array<[string, CuisineId | null, string]> = [
  ["dessert", "cafe_dessert", "dessert_shop"], ["bingsu", "cafe_dessert", "dessert_shop"],
  ["waffles", "cafe_dessert", "cafe"], ["ramen", "japanese", "ramen_restaurant"],
  ["fast food", null, "fast_food_restaurant"],
];
const ask = (food: string, cuisine: CuisineId | null) => [
  op("set", "search_query", food), ...(cuisine === null ? [] : [op("set", "soft_cuisines", [cuisine])]),
];

test("budgets never replace or broaden a named food search", async () => {
  for (const [food, cuisine, type] of foods) {
    const found = {[food]: Array.from({length: 8}, (_, index) => place(`${food}-${index}`, [type], [10, 20], index))};
    const plain = new Transport(found);
    await search(chat(ask(food, cuisine)), undefined, plain);
    assert.deepEqual(plain.calls, [`text:${food}`]);
    for (const turns of [
      [[...ask(food, cuisine), soft(30)]], [[...ask(food, cuisine), hard(30)]],
      [ask(food, cuisine), [soft(30)]], [ask(food, cuisine), [hard(30)]],
      [[...ask(food, cuisine), soft(30)], [hard(25)]], [[...ask(food, cuisine), hard(30)], [soft(40)]],
      [[...ask(food, cuisine), hard(30)], [op("remove", "soft_budget_myr")]],
    ]) {
      const state = chat(...turns);
      assert.equal(state.searchQuery, food);
      const transport = new Transport(found);
      const result = await search(state, 25, transport);
      assert.deepEqual(transport.bodies, plain.bodies, food);
      assert.deepEqual(transport.calls, plain.calls, food);
      assert.equal(result.response.mainResults.length, 8);
      assert.ok(result.response.mainResults.every((item) => item.broaderSuggestion === undefined));
    }
  }
});

test("a replaced budget limit no longer causes broader suggestions", async () => {
  // All eight bingsu shops cost more than the old RM20 limit.
  const found = {bingsu: Array.from({length: 8}, (_, index) => place(`bingsu-${index}`, ["dessert_shop"], [25, 35], index))};
  const limited = new Transport(found);
  const first = await search(chat([...ask("bingsu", "cafe_dessert"), hard(20)]), undefined, limited);
  assert.equal(limited.calls.length, 3);
  assert.ok(first.response.mainResults.every((item) => item.broaderSuggestion === true));

  const changed = new Transport(found);
  const second = await search(chat([...ask("bingsu", "cafe_dessert"), hard(20)], [soft(40)]), undefined, changed);
  assert.deepEqual(changed.calls, ["text:bingsu"]);
  assert.equal(second.response.mainResults.length, 8);
  assert.ok(second.response.mainResults.every((item) => item.broaderSuggestion === undefined));
});

test("switching cuisine drops the old food and keeps the budget", () => {
  for (const [food, cuisine] of foods) {
    if (cuisine === null) continue;
    for (const [budget, expected] of [[soft(30), [30, null]], [hard(30), [null, 30]]] as const) {
      const start = [...ask(food, cuisine), budget];
      const korean = chat(start, [op("replace", "soft_cuisines", ["korean"])]);
      assert.deepEqual([korean.searchQuery, korean.soft.cuisineIds], [undefined, ["korean"]]);
      assert.deepEqual(budgets(korean), expected);
      const both = chat(start, [op("replace", "soft_cuisines", ["korean"]), hard(25, budget.field === "hard_budget" ? "replace" : "set")]);
      assert.deepEqual([both.searchQuery, ...budgets(both)], [undefined, null, 25]);
      const named = chat(start, [op("replace", "soft_cuisines", ["korean"]), op("replace", "search_query", "tteokbokki")]);
      assert.deepEqual([named.searchQuery, ...budgets(named)], ["tteokbokki", ...expected]);
    }
  }
});
