/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  AssistantSessionCommit, AssistantSessionConflictError, AssistantSessionRecord, AssistantSessionRepository,
  MockAssistantInterpretationTransport, createAssistantConversationState, orchestrateAssistantTurn,
  validateAssistantInterpretation,
} from "../src/assistant/index.js";
import {CurrentPlace} from "../src/assistant/history-followup.js";
import {isRecommendationReference} from "../src/assistant/recommendation-reference.js";
import {compareWithFreshDetails, firstDisplay, nextBatch, resolveReferences, shownEntries} from "../src/assistant/shown-list.js";
import {GooglePlacesPage} from "../src/recommendation/retrieval/contracts.js";
import {earlierAnswerText} from "../src/assistant/orchestrator.js";

const sessionId = "123e4567-e89b-42d3-a456-426614174000";
const now = new Date("2026-12-16T00:00:00.000Z");
const origin = {source: "gps", latitude: 3.1, longitude: 101.6};

/** Gemini's reply is always mocked here: these tests do not prove wording. */
function reply(intent: string, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {schemaVersion: 1, language: "en", intent, operations: [], ambiguities: [], contradictions: [],
    clarificationQuestion: null, explanationTarget: null, ...extra};
}
const compare = (followup: Record<string, unknown>) => reply("compare", {followup});

/** Keeps messages the way the Firestore repository does. */
class Sessions {
  value: AssistantSessionRecord = {sessionId, revision: 0, state: createAssistantConversationState(),
    lastRecommendation: null, createdAt: now, updatedAt: now, expiresAt: new Date("2027-01-15T00:00:00.000Z")};
  commits: AssistantSessionCommit[] = [];
  messages = new Map<string, Record<string, unknown>>();

  async load() {
    return structuredClone(this.value);
  }
  async commit(_user: string, _session: string, commit: AssistantSessionCommit) {
    if (commit.expectedRevision !== this.value.revision) throw new AssistantSessionConflictError("stale");
    const before = this.value.lastRecommendation;
    const after = commit.lastRecommendation;
    const source = commit.batch ?? (isRecommendationReference(after) &&
      (!isRecommendationReference(before) || before.generationId !== after.generationId) ? after : undefined);
    if (source !== undefined) {
      this.messages.set(source.messageId, {recommendationPlaces: {version: 1, generationId: source.generationId,
        mainPlaceIds: source.mainPlaceIds, alternativePlaceIds: source.alternativePlaceIds}});
    }
    this.commits.push(structuredClone(commit));
    this.value = {...this.value, revision: this.value.revision + 1, state: structuredClone(commit.state), lastRecommendation: structuredClone(after)};
    return structuredClone(this.value);
  }
  async loadTurnRange(_user: string, _session: string, from: number) {
    return {turns: [{turn: from, source: "sequenced", messages: [{text: this.commits[from - 1].userMessage}, {text: ""}]}], complete: true, issues: []};
  }
  async loadMessagesByIds(_user: string, _session: string, ids: string[]) {
    return new Map(ids.flatMap((id) => this.messages.has(id) ? [[id, {message: this.messages.get(id), turnRevision: 1}]] : []));
  }
}

function place(index: number, overrides: Record<string, unknown> = {}) {
  return {id: `place-${String(index).padStart(2, "0")}`, displayName: {text: `Restaurant ${index}`}, formattedAddress: "Address",
    location: {latitude: 3.1 + index * 0.001, longitude: 101.6}, primaryType: "restaurant", types: ["restaurant"],
    businessStatus: "OPERATIONAL", rating: 4.5, userRatingCount: 100, ...overrides};
}
const range = (from: number, to: number) => Array.from({length: to - from + 1}, (_, i) => place(from + i));

class Places {
  nearby = 0;
  text: Record<string, unknown>[] = [];
  nearbyBodies: Record<string, unknown>[] = [];
  constructor(private readonly first: unknown[], private readonly pages: unknown[][] = []) {}
  async searchNearby(body: unknown): Promise<GooglePlacesPage> {
    this.nearby += 1;
    this.nearbyBodies.push(body as Record<string, unknown>);
    return {places: this.first};
  }
  async searchText(body: unknown): Promise<GooglePlacesPage> {
    const index = this.text.push(body as Record<string, unknown>) - 1;
    return {places: this.pages[index] ?? [], ...(index + 1 < this.pages.length ? {nextPageToken: `page-${index + 2}`} : {})};
  }
  get calls() {
    return this.nearby + this.text.length;
  }
}

function chat(outputs: unknown[], places = new Places(range(1, 12)), options: {
  profile?: Record<string, unknown>; details?: (id: string) => Promise<CurrentPlace | null>;
  locationResolver?: (query: string) => Promise<never>;
} = {}) {
  const sessions = new Sessions();
  const transport = new MockAssistantInterpretationTransport(outputs);
  const lookups: string[] = [];
  let live: string | undefined;
  const send = async (message: string, request: Record<string, unknown> = {}) => {
    const response = await orchestrateAssistantTurn("user-1", {action: "turn", sessionId,
      expectedRevision: sessions.value.revision, message, origin,
      client: live === undefined ? {} : {generationId: live, searchOrigin: origin}, ...request,
    }, {
      transport, sessions: sessions as unknown as AssistantSessionRepository, historyReferences: true, now: () => now,
      recommendation: {loadProfile: async () => ({exists: true, data: options.profile ?? {}}), placesTransport: places},
      history: {details: async (id) => {
        lookups.push(id);
        return options.details ? options.details(id) : {id, name: `Fresh ${id}`, types: [], rating: 4.2, userRatingCount: Number(id.slice(-2)) * 10};
      }},
      ...(options.locationResolver ? {locationResolver: options.locationResolver} : {}),
    });
    if (response.status === "recommendation") live = response.recommendationReference?.generationId;
    return response;
  };
  return {send, sessions, transport, places, lookups, reopen: () => {
    live = undefined;
  }};
}

test("small talk uses neither the interpreter nor a search", async () => {
  const {send, transport, places, sessions} = chat([]);
  for (const message of ["Hi!", "How are you?", "Thank you", "What can you do?", "I'm hungry"]) {
    const response = await send(message);
    assert.equal(response.status, "clarification", message);
  }
  assert.equal(transport.calls.length + places.calls, 0);
  assert.match(sessions.commits[0].assistantMessage, /craving today|Hungry for something/);
});

test("other wording of small talk is answered without a search, and requests still search", async () => {
  const {send, places} = chat([reply("converse", {topic: "off_topic"}), reply("recommend")]);
  assert.equal((await send("what's the weather like")).status, "clarification");
  assert.equal(places.calls, 0);
  assert.equal((await send("Hi, recommend Japanese food near me")).status, "recommendation");
  assert.ok(places.calls > 0);
});

test("the interpreter gets counts and the user's words, never restaurant data", async () => {
  const {send, transport} = chat([reply("recommend"), compare({metric: "most_reviews"})]);
  await send("Recommend food");
  await send("Which one has the most reviews?");
  const call = transport.calls[1];
  assert.deepEqual(call.context, {recommendationList: {shownCount: 5, batchCount: 1, lastSearchWasEmpty: false},
    previousUserMessage: "Recommend food", pendingQuestion: null});
  assert.doesNotMatch(JSON.stringify(call), /place-\d|Restaurant \d|generationId|shownList/);
});

test("a live comparison is passed to the app without any Places call", async () => {
  const {send, places, lookups, sessions} = chat([reply("recommend"), compare({metric: "nearest", distanceFrom: "user"})]);
  await send("Recommend food");
  const before = places.calls;
  const response = await send("which is closest to me");
  assert.equal(response.status === "followup" && response.followup.metric, "nearest");
  assert.equal(places.calls - before + lookups.length, 0);
  assert.equal(sessions.commits[1].assistantMessage, "Earlier recommendations were reviewed.");
  const first = await send("Tell me more about the second one.");
  assert.deepEqual(first.status === "followup" && first.followup.references, [{kind: "position", index: 2, from: "start"}]);
});

test("highest review asks, and a plain answer keeps its scope without the interpreter", async () => {
  const asked = {metric: "reviews_or_rating", scope: "latest_batch", references: [{kind: "range", count: 2, from: "start"}]};
  const {send, transport, sessions, places} = chat([reply("recommend"), compare(asked)]);
  await send("Recommend food");
  const searches = places.calls;
  const question = await send("highest review of the first two");
  assert.match(question.status === "clarification" ? question.question : "", /highest rating or the most reviews/);
  const before = structuredClone(sessions.value);
  for (const [message, metric] of [[" Rating! ", "highest_rating"], ["most reviews", "most_reviews"]]) {
    sessions.value = structuredClone(before);
    const answer = await send(message);
    assert.equal(answer.status, "followup");
    if (answer.status !== "followup") return;
    assert.equal(answer.followup.metric, metric);
    assert.equal(answer.followup.scope, "latest_batch");
    assert.deepEqual(answer.followup.references, asked.references);
    assert.equal(sessions.value.state.pending, undefined);
    assert.equal(sessions.value.state.pendingTarget, undefined);
  }
  assert.equal(transport.calls.length, 2);
  assert.equal(places.calls, searches);
});

test("longer answers, unasked answers, names and new searches still use the interpreter", async () => {
  const ask = compare({metric: "reviews_or_rating"});
  const named = compare({metric: "reviews_or_rating", references: [{kind: "name", text: "My place"}]});
  const rating = compare({metric: "highest_rating"});
  const {send, transport, sessions} = chat([reply("recommend", {answerFocus: "reviews_or_rating"}), reply("recommend"), rating, ask, rating, named, rating]);
  await send("highest review ramen near me");
  await send("rating");
  assert.equal(transport.calls.length, 2);
  await send("rating");
  assert.equal(transport.calls.length, 3);
  await send("highest review");
  await send("rating but only the halal ones");
  assert.equal(transport.calls.length, 5);
  assert.equal(transport.calls[4].context?.pendingQuestion, "reviews_or_rating");
  assert.doesNotMatch(JSON.stringify(transport.calls[4].state), /pendingTarget/);
  await send("highest review of My place");
  assert.equal(sessions.value.state.pendingTarget, undefined);
  await send("rating");
  assert.equal(transport.calls.length, 7);
});

test("a comparison without a list searches once, but not when a list is meant", async () => {
  const {send, places} = chat([compare({metric: "most_reviews", refersToShownList: true}), compare({metric: "most_reviews"})]);
  assert.equal((await send("which of these has the most reviews")).status, "clarification");
  assert.equal(places.calls, 0);
  const response = await send("most reviewed restaurant from my preferences");
  assert.equal(response.status === "recommendation" && response.answerFocus, "most_reviews");
});

test("more options continue one list in order, without searching or overwriting it", async () => {
  const more = reply("more");
  const {send, places, sessions, transport} = chat([reply("recommend"), more, more, compare({metric: "overview"})]);
  const first = await send("Recommend food");
  assert.equal(first.status, "recommendation");
  const reference = structuredClone(sessions.value.lastRecommendation);
  assert.ok(isRecommendationReference(reference));
  const searches = places.calls;
  const batches = [];
  for (const message of ["Show me more option", "any others?"]) {
    const response = await send(message);
    assert.equal(response.status, "more_results");
    if (response.status !== "more_results") return;
    batches.push(response.more.mainPlaceIds);
    assert.notEqual(response.recommendationReference?.messageId, reference.messageId);
  }
  assert.deepEqual(batches, [reference.mainPlaceIds.slice(5, 10), reference.mainPlaceIds.slice(10)]);
  assert.equal(places.calls, searches);
  assert.deepEqual(sessions.value.lastRecommendation, reference);
  assert.deepEqual(sessions.value.state.shownList?.batchSizes, [5, 5, 2]);
  assert.equal(sessions.commits[1].responseKind, "recommendation");
  await send("compare all");
  assert.equal(transport.calls[3].context?.recommendationList.shownCount, 12);
});

test("one further search excludes everything shown, keeps the area and is then exhausted", async () => {
  const more = reply("more");
  const places = new Places(range(1, 5), [range(1, 5), range(6, 7)]);
  const {send, sessions} = chat([reply("recommend"), more, more], places, {profile: {halalRequired: false}});
  await send("Recommend food");
  const searches = places.calls;
  const extra = await send("more please");
  assert.equal(extra.status, "recommendation");
  if (extra.status !== "recommendation") return;
  assert.equal(extra.additionalSearch, "same_area");
  assert.deepEqual(extra.recommendation.mainResults.map((item) => item.restaurant.placeId).sort(), ["place-06", "place-07"]);
  assert.ok(places.calls - searches <= 3);
  assert.equal(places.text[1].pageToken, "page-2");
  assert.equal(sessions.value.state.shownList?.previous?.length, 1);
  const after = places.calls;
  const done = await send("more");
  assert.match(done.status === "clarification" ? done.question : "", /explored all the matching options.*further away, up to about 10 km/);
  assert.equal(places.calls, after);
  assert.equal(sessions.value.state.pending, "wider_search");
  assert.equal(sessions.value.state.soft.preferredDistanceKm, undefined);
});

test("an empty further search keeps the list and never runs twice", async () => {
  const more = reply("more");
  const places = new Places(range(1, 4), [range(1, 4)]);
  const {send, sessions} = chat([reply("recommend"), more, more], places);
  await send("Recommend food");
  const reference = structuredClone(sessions.value.lastRecommendation);
  assert.match(JSON.stringify(await send("more")), /found nothing new/);
  assert.deepEqual(sessions.value.lastRecommendation, reference);
  const calls = places.calls;
  await send("more");
  assert.equal(places.calls, calls);
});

test("the area widens only after agreement, and never past the user's limit", async () => {
  const more = reply("more");
  const wider = reply("more", {followup: {widerArea: true}});
  const places = new Places(range(1, 4), [range(1, 4)]);
  const {send, sessions} = chat([reply("recommend"), more, wider], places);
  await send("Recommend food");
  await send("more");
  const radius = () => (places.nearbyBodies[places.nearbyBodies.length - 1].locationRestriction as {circle: {radius: number}}).circle.radius;
  assert.equal(radius(), 5000);
  await send("yes please");
  assert.equal(radius(), 10000);
  // Nothing new was found, so the wider distance is not kept.
  assert.equal(sessions.value.state.soft.preferredDistanceKm, undefined);

  const limited = chat([reply("recommend", {operations: [{kind: "set", field: "hard_max_distance_km", value: 3}]}), more, wider],
    new Places(range(1, 4), [range(1, 4)]));
  await limited.send("Within 3 km");
  assert.match(JSON.stringify(await limited.send("more")), /3 km limit/);
  const calls = limited.places.calls;
  assert.match(JSON.stringify(await limited.send("look further")), /new maximum/);
  assert.equal(limited.places.calls, calls);
});

test("Halal and cuisine filters stay on the further search", async () => {
  const halal = (index: number) => place(index, {primaryType: "halal_restaurant", types: ["halal_restaurant", "restaurant"]});
  const places = new Places([halal(1), halal(2)], [[halal(1), place(8), halal(9)]]);
  const {send} = chat([reply("recommend"), reply("more")], places, {profile: {halalRequired: true}});
  await send("Recommend food");
  const extra = await send("more");
  assert.equal(extra.status, "recommendation");
  if (extra.status !== "recommendation") return;
  assert.deepEqual([...extra.recommendation.mainResults, ...extra.recommendation.alternatives].map((item) => item.restaurant.placeId), ["place-09"]);
  assert.equal(places.text[0].includedType, "halal_restaurant");
  assert.equal(places.text[0].strictTypeFiltering, true);
});

test("near me replaces an earlier named area with GPS, or asks", async () => {
  let resolved = 0;
  const locationResolver = (async () => {
    resolved += 1;
    return {status: "resolved", placeId: "kl", origin: {source: "selected_area", latitude: 3.14, longitude: 101.69, label: "Kuala Lumpur"}};
  }) as unknown as (query: string) => Promise<never>;
  const named = reply("recommend", {operations: [{kind: "set", field: "location_query", value: "Kuala Lumpur"}]});
  const {send, sessions} = chat([named, reply("recommend"), named, reply("recommend")], undefined, {locationResolver});
  await send("food in KL");
  const near = await send("Recommend restaurants near me");
  assert.equal(near.status === "recommendation" && near.recommendation.origin.latitude, 3.1);
  assert.equal(resolved, 1);
  assert.equal(sessions.value.state.locationQuery, undefined);
  await send("food in KL");
  const blocked = await send("food near me", {origin: undefined});
  assert.match(blocked.status === "clarification" ? blocked.question : "", /can't see your current location/);
});

test("a failed search is not answered from an older list", async () => {
  const places = new Places(range(1, 6));
  const {send} = chat([reply("recommend"), reply("recommend", {operations: [{kind: "set", field: "hard_minimum_rating", value: 5}]}),
    compare({metric: "most_reviews"}), reply("more")], places);
  await send("Recommend food");
  assert.equal((await send("only 5 stars")).status, "no_results");
  assert.match(JSON.stringify(await send("which has the most reviews", {client: {}})), /didn't find any restaurants/);
  assert.match(JSON.stringify(await send("more")), /didn't find any restaurants/);
});

test("a reopened chat compares with current details, within the lookup limit", async () => {
  const {send, reopen, lookups, sessions, places} = chat([reply("recommend"), reply("more"),
    compare({metric: "most_reviews"}), compare({metric: "best_match"}),
    compare({metric: "overview", references: [{kind: "position", index: 2}, {kind: "position", index: 1, from: "end"}]})]);
  await send("Recommend food");
  await send("more");
  reopen();
  const reference = sessions.value.lastRecommendation;
  assert.ok(isRecommendationReference(reference));
  const ids = reference.mainPlaceIds;
  const searches = places.calls;
  const reviews = await send("most reviews?");
  assert.equal(reviews.status, "explanation");
  assert.equal(lookups.length, 5);
  assert.match(JSON.stringify(reviews), /covers 5 of the 10/);
  assert.match(JSON.stringify(reviews), /current Google details/);
  lookups.length = 0;
  const top = await send("highest ranking?");
  assert.deepEqual(lookups, [ids[0]]);
  assert.match(JSON.stringify(top), /first in Nom Nom's original order/);
  assert.match(JSON.stringify(top), /Match scores aren't kept/);
  lookups.length = 0;
  await send("compare the second and the last");
  assert.deepEqual(lookups, [ids[1], ids[9]]);
  assert.equal(places.calls, searches);
  assert.doesNotMatch(JSON.stringify(sessions.commits), /Fresh place|4\.2 stars/);
});

test("saved answers get a friendly text when loaded, without lookups or new storage", async () => {
  const {sessions, lookups, transport, places} = chat([]);
  const legacy = (text: string, responseKind: string, extra = {}) => [
    {role: "user", text: "Compare the first two", responseKind: null, createdAt: now},
    {role: "assistant", text, responseKind, createdAt: now, ...extra},
  ];
  const stored = [
    ...legacy("Earlier recommendations were reviewed.", "followup"),
    ...legacy("An explanation was provided.", "explanation"),
    ...legacy("An explanation was provided.", "explanation", {followupReference: {
      placeId: "place-01", generationId: "generation-x", recommendationMessageId: "message-x"}}),
    ...legacy("Restaurant recommendations are ready.", "recommendation"),
    {role: "user", text: "Earlier recommendations were reviewed.", responseKind: null, createdAt: now},
  ];
  const before = JSON.stringify(stored);
  const load = {...sessions, load: async () => sessions.value, loadMessages: async () => stored};
  const response = await orchestrateAssistantTurn("user-1", {action: "resume_chat", sessionId}, {
    transport, sessions: load as unknown as AssistantSessionRepository, now: () => now,
    recommendation: {loadProfile: async () => ({exists: true, data: {}}), placesTransport: places},
    history: {details: async (id) => {
      lookups.push(id);
      return null;
    }},
  });
  assert.equal(response.status, "session_loaded");
  if (response.status !== "session_loaded") return;
  assert.deepEqual(response.messages.map((message) => message.text), [
    "Compare the first two", earlierAnswerText.followup,
    "Compare the first two", earlierAnswerText.explanation,
    "Compare the first two", earlierAnswerText.restaurant,
    "Compare the first two", "Restaurant recommendations are ready.",
    "Earlier recommendations were reviewed.",
  ], "the user's own words are never replaced");
  assert.equal(JSON.stringify(stored), before);
  assert.deepEqual([lookups.length, places.calls, transport.calls.length, sessions.commits.length], [0, 0, 0, 0]);
});

test("older apps get a text answer and never an unknown status", async () => {
  const {send, lookups} = chat([reply("recommend"), compare({metric: "highest_rating"}), reply("more")]);
  const client = {client: undefined};
  await send("Recommend food", client);
  assert.equal((await send("best rated?", client)).status, "explanation");
  assert.equal(lookups.length, 5);
  assert.equal((await send("more", client)).status, "clarification");
});

test("positions resolve across batches and reject what was not shown", () => {
  const entries = shownEntries([{generationId: "g", placeIds: range(1, 10).map((item) => item.id), batchSizes: [5, 5]}]);
  const pick = (references: unknown[], scope = "shown") => {
    const result = resolveReferences(entries, {references, scope} as never);
    return "problem" in result ? result.problem : result.entries.map((entry) => entry.position);
  };
  assert.deepEqual(pick([{kind: "position", index: 1, from: "start"}, {kind: "position", index: 1, from: "end"}]), [1, 10]);
  assert.deepEqual(pick([{kind: "range", count: 2, from: "start"}], "latest_batch"), [6, 7]);
  assert.deepEqual(pick([{kind: "range", count: 2, from: "start", batch: "previous"}]), [1, 2]);
  assert.deepEqual(pick([{kind: "position", index: 2, from: "start", batch: 1}, {kind: "position", index: 3, from: "start", batch: 2}]), [2, 8]);
  assert.equal((pick([]) as number[]).length, 10);
  assert.match(String(pick([{kind: "position", index: 11, from: "start"}])), /can't find that position/);
});

test("batches keep the main and alternative grouping", () => {
  const reference = {kind: "recommendation_reference" as const, version: 1 as const, generationId: "gen-1", messageId: "msg-1",
    mainPlaceIds: range(1, 7).map((item) => item.id), alternativePlaceIds: range(8, 11).map((item) => item.id)};
  const first = (count: number) => Array.from({length: count}, (_, index) => index);
  assert.deepEqual(nextBatch(reference, first(5)), {positions: [5, 6, 7, 8, 9], generationId: "gen-1", mainPlaceIds: ["place-06", "place-07"],
    alternativePlaceIds: ["place-08", "place-09", "place-10"], mainRanks: [6, 7], alternativeRanks: [1, 2, 3]});
  assert.deepEqual(nextBatch(reference, first(10))?.alternativePlaceIds, ["place-11"]);
  assert.equal(nextBatch(reference, first(11)), null);
  // Already shown as an answer: skipped, with the original ranks kept.
  assert.deepEqual(nextBatch(reference, [0, 1, 2, 3, 8], 4), {positions: [4, 5, 6, 7], generationId: "gen-1",
    mainPlaceIds: ["place-05", "place-06", "place-07"], alternativePlaceIds: ["place-08"], mainRanks: [5, 6, 7], alternativeRanks: [1]});
});

test("fresh comparisons report ties, missing data and mixed prices honestly", async () => {
  const data: Record<string, Partial<CurrentPlace>> = {
    "place-01": {rating: 4.5, priceRangeMyr: {start: 10, end: 20}, location: {latitude: 3.11, longitude: 101.6}},
    "place-02": {rating: 4.5, priceRangeMyr: {start: 30, end: 40}, location: {latitude: 3.2, longitude: 101.6}},
    "place-03": {priceLevel: "PRICE_LEVEL_INEXPENSIVE"},
  };
  const ask = async (metric: string, location?: {latitude: number; longitude: number}, more = {}) =>
    JSON.stringify(await compareWithFreshDetails([{generationId: "g", placeIds: Object.keys(data), batchSizes: [3]}],
      {metric, scope: "shown", references: [], distanceFrom: "unspecified", aspect: "about", refersToShownList: true, widerArea: false, ...more} as never,
      {details: async (id) => ({id, name: id, types: [], ...data[id]})}, location));
  assert.match(await ask("highest_rating"), /place-01 and place-02 are tied.*left out place-03/);
  assert.match(await ask("cheapest"), /place-01 looks the cheapest \(about RM10–20\).*left out place-03/);
  assert.match(await ask("most_reviews"), /can't tell/);
  assert.match(await ask("nearest"), /don't have a reliable current location/);
  assert.match(await ask("nearest", {latitude: 3.1, longitude: 101.6}), /place-01 is the nearest to you/);
  assert.match(await ask("overview", undefined, {references: [{kind: "name", text: "nowhere"}]}), /can't find/);
});

test("follow-up output is validated strictly, with safe defaults", () => {
  assert.deepEqual(validateAssistantInterpretation(reply("more")).followup?.widerArea, false);
  assert.equal(validateAssistantInterpretation(reply("compare")).followup?.metric, "overview");
  for (const bad of [
    compare({metric: "cleanest"}), compare({placeId: "place-01"}), compare({references: [{kind: "position", index: 0}]}),
    reply("more", {followup: {count: 0}}), reply("more", {followup: {count: 2.5}}),
    compare({references: [{kind: "position", index: 1.5}]}), reply("converse", {topic: "politics"}),
    reply("more", {operations: [{kind: "set", field: "soft_price_preference", value: "lower"}]}),
  ]) assert.throws(() => validateAssistantInterpretation(bad));
});

test("a requested number is respected, up to five, and the list stays cumulative", async () => {
  const more = (count?: number) => reply("more", {followup: count === undefined ? {} : {count}});
  const {send, sessions, places, transport, reopen} = chat([reply("recommend"), more(2), more(3), more(9), more(5),
    compare({scope: "latest_batch"}), compare({references: [{kind: "position", index: 1, batch: 2}]})], new Places(range(1, 18)));
  await send("Recommend food");
  const reference = sessions.value.lastRecommendation;
  assert.ok(isRecommendationReference(reference));
  const searches = places.calls;
  const shown: string[][] = [];
  for (const message of ["Give me 2 more", "Give me 3 more", "9 more", "5 more"]) {
    const response = await send(message);
    assert.equal(response.status, "more_results");
    if (response.status === "more_results") shown.push(response.more.mainPlaceIds);
  }
  assert.deepEqual(shown.map((batch) => batch.length), [2, 3, 5, 3]);
  assert.deepEqual(shown.flat(), reference.mainPlaceIds.slice(5));
  assert.equal(places.calls, searches);
  reopen();
  assert.match(JSON.stringify(await send("compare the latest ones")), new RegExp(`Fresh ${reference.mainPlaceIds[15]}`));
  assert.deepEqual(transport.calls[5].context?.recommendationList, {shownCount: 18, batchCount: 5, lastSearchWasEmpty: false});
  const second = JSON.stringify(await send("first one of the second batch"));
  assert.match(second, new RegExp(`Fresh ${reference.mainPlaceIds[5]}`));
});

test("a requested number also applies to the further search, without repeats", async () => {
  const more = (count: number) => reply("more", {followup: {count}});
  const places = new Places(range(1, 5), [range(1, 12)]);
  const {send, sessions} = chat([reply("recommend"), more(2), more(3)], places);
  await send("Recommend food");
  const extra = await send("2 more");
  assert.equal(extra.status, "recommendation");
  if (extra.status !== "recommendation") return;
  assert.deepEqual(extra.display, {answer: [], list: [0, 1]});
  assert.deepEqual(sessions.commits[1].shownRanks, {main: [1, 2], alternative: []});
  const ids = extra.recommendation.mainResults.map((item) => item.restaurant.placeId);
  const calls = places.calls;
  const next = await send("3 more");
  assert.deepEqual(next.status === "more_results" && next.more.mainPlaceIds, ids.slice(2, 5));
  assert.equal(places.calls, calls);
});

test("a direct answer from below the first five is not offered again", async () => {
  const places = new Places(range(1, 12).map((item, index) => index === 11 ? {...item, rating: 5, userRatingCount: 1} : item));
  const focus = reply("recommend", {answerFocus: "highest_rating"});
  const {send, sessions, reopen} = chat([focus, reply("more"), reply("more"),
    compare({references: [{kind: "position", index: 5}]}), focus], places);
  const first = await send("Find the highest-rated ramen restaurant near me");
  assert.equal(first.status, "recommendation");
  if (first.status !== "recommendation") return;
  const ids = first.recommendation.mainResults.map((item) => item.restaurant.placeId);
  const winner = ids.indexOf("place-12");
  assert.ok(first.display);
  const shown = [...first.display.answer, ...first.display.list];
  assert.equal(shown.length, 5);
  assert.ok(shown.includes(winner));
  for (const message of ["more", "more"]) {
    const response = await send(message);
    assert.equal(response.status, "more_results");
    if (response.status === "more_results") shown.push(...response.more.positions);
  }
  assert.deepEqual([...shown].sort((a, b) => a - b), ids.map((_, index) => index));
  // It can still be asked about by position or name.
  reopen();
  assert.equal((await send("tell me about number five")).status, "explanation");
  // Apps that cannot show a separate answer keep the usual first five.
  const old = await send("highest rated ramen", {client: undefined});
  assert.equal(old.status === "recommendation" && old.display, undefined);
  assert.deepEqual(sessions.value.state.shownList?.shown, [0, 1, 2, 3, 4]);
});

test("the first display answers every metric from all matches and never exceeds five", () => {
  const item = (index: number, restaurant: Record<string, unknown> = {}, extra: Record<string, unknown> = {}) => ({restaurant: {
    placeId: `place-${index}`, rating: 4, userRatingCount: 10, priceLevel: null, priceRange: null, ...restaurant}, distanceKm: 3, topsisRank: index + 1, ...extra});
  const myr = (low: number) => ({startPrice: {currencyCode: "MYR", units: String(low)}, endPrice: {currencyCode: "MYR", units: String(low + 10)}});
  const show = (metric: string | undefined, changes: Record<number, unknown[]>, requested?: number) => firstDisplay({
    mainResults: Array.from({length: 6}, (_, index) => item(index, ...(changes[index] ?? []) as [])),
    alternatives: Array.from({length: 3}, (_, index) => item(index + 6, ...(changes[index + 6] ?? []) as []))} as never, metric as never, requested);
  assert.deepEqual(show("most_reviews", {7: [{userRatingCount: 900}]}), {answer: [7], list: [0, 1, 2, 3]});
  assert.deepEqual(show("highest_rating", {2: [{rating: 4.9}], 8: [{rating: 4.9}]}), {answer: [8], list: [0, 1, 2, 3]});
  assert.deepEqual(show("nearest", {4: [{}, {distanceKm: 0.2}], 5: [{}, {distanceKm: 0.21}]}), {answer: [5], list: [0, 1, 2, 4]});
  assert.deepEqual(show("cheapest", {1: [{priceRange: myr(20)}], 6: [{priceRange: myr(5)}], 3: [{priceLevel: "PRICE_LEVEL_FREE"}]}), {answer: [6], list: [0, 1, 2, 3]});
  assert.deepEqual(show("best_match", {0: [{}, {topsisRank: 7}], 6: [{}, {topsisRank: 1}], 1: [{}, {topsisRank: 2}]}), {answer: [6], list: [0, 1, 2, 3]});
  assert.deepEqual(show("cheapest", {}), {answer: [], list: [0, 1, 2, 3, 4]});
  assert.deepEqual(show("highest_rating", {}), {answer: [], list: [0, 1, 2, 3, 4]});
  assert.deepEqual(show(undefined, {}, 2), {answer: [], list: [0, 1]});
});

test("untrusted shown positions fall back to the first five", async () => {
  const {send, sessions} = chat([reply("recommend"), reply("more")]);
  await send("Recommend food");
  for (const shownList of [{shown: 9}, {shown: [0, 0], batchSizes: [2]}, {shown: [0, 99], batchSizes: [2]}, {shown: [0, 1], batchSizes: [5]}]) {
    const before = structuredClone(sessions.value);
    sessions.value.state.shownList = {generationId: before.state.shownList?.generationId, ...shownList} as never;
    const {nextBatch: next, shownListFor} = await import("../src/assistant/shown-list.js");
    assert.ok(isRecommendationReference(before.lastRecommendation));
    assert.deepEqual(next(before.lastRecommendation, shownListFor(before.lastRecommendation, sessions.value.state).shown)?.positions, [5, 6, 7, 8, 9]);
    sessions.value = before;
  }
});

test("a rejected or repeated request changes nothing", async () => {
  const {send, sessions, transport, places} = chat([reply("recommend")]);
  // How an older backend answers a new app: refused before any work.
  await assert.rejects(send("Recommend food", {unknownField: {}}), /unsupported fields/);
  assert.equal(transport.calls.length + places.calls + sessions.commits.length, 0);
  await send("Recommend food");
  const calls = places.calls;
  // The same turn again (for example a resend after it was saved).
  await assert.rejects(send("Recommend food", {expectedRevision: 0, client: undefined}), AssistantSessionConflictError);
  assert.equal(transport.calls.length, 1);
  assert.equal(places.calls, calls);
  assert.equal(sessions.commits.length, 1);
});

test("no Google content reaches Gemini or storage in any follow-up", async () => {
  const more = reply("more", {followup: {count: 2}});
  const {send, sessions, transport, reopen} = chat([reply("recommend", {answerFocus: "most_reviews"}), more, compare({metric: "highest_rating"}),
    compare({metric: "overview", references: [{kind: "range", count: 2}]}), reply("details", {followup: {references: [{kind: "position", index: 2}]}}), more]);
  await send("most reviewed food near me");
  await send("2 more");
  await send("best rated?");
  reopen();
  await send("compare the first two");
  await send("the second one?");
  await send("2 more again");
  const google = /Restaurant \d|Fresh place|Address|OPERATIONAL|userRatingCount|"rating"|priceLevel|latitude|relativeCloseness|topsis/i;
  assert.equal(transport.calls.length, 6);
  for (const call of transport.calls) {
    assert.deepEqual(call.grounding, {restaurants: []});
    assert.doesNotMatch(JSON.stringify(call), google);
    assert.doesNotMatch(JSON.stringify(call), /place-\d/);
  }
  assert.doesNotMatch(JSON.stringify(sessions.commits), google);
});
