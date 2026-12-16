/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {answerHistoryQuestion, currentPlaceFacts, googleHistoryDetails, parseHistoryQuestion} from "../src/assistant/history-followup.js";
import {RecommendationReference} from "../src/assistant/recommendation-reference.js";
import {FirestoreHalalVerificationRepository} from "../src/recommendation/halal-verification-repository.js";
import {Firestore} from "firebase-admin/firestore";

const reference: RecommendationReference = {kind: "recommendation_reference", version: 1,
  generationId: "generation-1", messageId: "message-1", mainPlaceIds: ["place-one", "place-two"], alternativePlaceIds: []};
const now = new Date("2026-11-20T00:00:00Z");

test("only explicit historical questions are routed to bounded lookup", () => {
  assert.deepEqual(parseHistoryQuestion("Why did you recommend the first restaurant?"), {ordinal: 1});
  assert.deepEqual(parseHistoryQuestion("Tell me about the second one"), {ordinal: 2});
  assert.deepEqual(parseHistoryQuestion("Is Sushi King halal?"), {name: "Sushi King"});
  for (const text of ["Find cheaper Japanese restaurants", "How about Korean instead?", "Recommend something else", "Is there Japanese food nearby?"]) {
    assert.equal(parseHistoryQuestion(text), null);
  }
});

test("recognizes conversational follow-ups without intercepting new searches", () => {
  assert.deepEqual(parseHistoryQuestion("Tell me more about the second one."), {ordinal: 2});
  assert.deepEqual(parseHistoryQuestion("What about Sushi King?"), {name: "Sushi King", intentAmbiguous: true});
  assert.deepEqual(parseHistoryQuestion("Is the first restaurant still officially Halal verified?"), {ordinal: 1});
  for (const text of ["Find more Korean restaurants.", "Can you recommend something cheaper?",
    "Other than these, what else can you recommend?"]) {
    assert.equal(parseHistoryQuestion(text), null);
  }
});

test("ordinal lookup uses one exact ID and reports unavailable registry", async () => {
  const calls: string[] = [];
  const result = await answerHistoryQuestion(reference, {ordinal: 2}, {details: async (id) => {
    calls.push(id); return {id, name: "Second Place", types: []};
  }}, now);
  assert.deepEqual(calls, ["place-two"]);
  assert.equal(result.place?.name, "Second Place");
  assert.equal(result.registryUnavailable, true);
  assert.equal(result.official, false);
});

test("names require unique matching and failed evidence never becomes official", async () => {
  let calls = 0;
  const result = await answerHistoryQuestion(reference, {name: "sushi"}, {details: async (id) => {
    calls++; return {id, name: "Sushi King", types: ["halal_restaurant"]};
  }}, now);
  assert.equal(calls, 2);
  assert.match(result.problem ?? "", /which restaurant you mean/);
  const single = await answerHistoryQuestion(reference, {ordinal: 1}, {details: async (id) => ({id, name: "Sushi", types: ["halal_restaurant"]}),
    registry: {loadByPlaceIds: async () => {
      throw new Error("unavailable");
    }}}, now);
  assert.equal(single.official, false);
  assert.equal(single.google, true);
  assert.equal(single.registryUnavailable, true);
});

test("mismatched Places ID and failed details are not accepted", async () => {
  const result = await answerHistoryQuestion(reference, {ordinal: 1}, {details: async () => ({id: "wrong-id", name: "Other", types: []})}, now);
  assert.equal(result.place, undefined);
  assert.equal(result.official, false);
});

test("concurrent history checks fail closed while the registry read is in flight", async () => {
  let release: (value: never[]) => void = () => undefined;
  const pending = new Promise<never[]>((resolve) => {
    release = resolve;
  });
  const firestore = {collection: () => ({doc: (id: string) => ({id})}), getAll: () => pending} as unknown as Firestore;
  const registry = new FirestoreHalalVerificationRepository(firestore);
  const details = async (id: string) => ({id, name: "Place", types: []});
  const first = answerHistoryQuestion(reference, {ordinal: 1}, {details, registry}, now);
  await new Promise((resolve) => setImmediate(resolve));
  const second = await answerHistoryQuestion(reference, {ordinal: 1}, {details, registry}, now);
  assert.equal(second.registryUnavailable, true);
  assert.equal(second.official, false);
  release([]);
  assert.equal((await first).official, false);
});

test("registry timeout cannot grant official evidence", async () => {
  const result = await answerHistoryQuestion(reference, {ordinal: 1}, {
    details: async (id) => ({id, name: "Place", types: []}),
    registry: {loadByPlaceIds: async () => new Promise<Map<string, unknown>>(() => undefined)},
  }, now);
  assert.equal(result.registryUnavailable, true);
  assert.equal(result.official, false);
});

test("name lookup is bounded and never guesses beyond the checked candidates", async () => {
  let calls = 0;
  const details = async (id: string) => {
    calls++;
    return {id, name: id === "place-one" ? "Sushi King" : "Other Place", types: []};
  };
  const match = await answerHistoryQuestion(reference, {name: "Sushi King"}, {details}, now);
  assert.equal(match.place?.id, "place-one");
  assert.equal(calls, 2);
  calls = 0;
  const many = {...reference, mainPlaceIds: ["place-one", "place-two", "place-three", "place-four", "place-five", "place-six"]};
  const ambiguous = await answerHistoryQuestion(many, {name: "Sushi King"}, {details}, now);
  assert.equal(ambiguous.place, undefined);
  assert.match(ambiguous.problem ?? "", /position/);
  assert.equal(calls, 0);
});

test("only current exact official registry records grant official evidence", async () => {
  const record = {schemaVersion: 1, googlePlaceId: "place-one", status: "active", matchStatus: "confirmed",
    officialHolderName: "Test Holder", officialPremiseName: "Test Premise", officialPremiseAddress: "Test Address",
    branchDescriptor: "Test Branch", sourceUrl: "https://www.halal.gov.my/", evidenceReference: "test-evidence",
    reviewerId: "test-reviewer", sourceCheckedAt: "2026-11-19T00:00:00.000Z", certificationStatusCheck: "not_explicitly_shown",
    reviewerAttestation: {noKnownConflictingOfficialEvidence: true, reviewerId: "test-reviewer",
      sourceCheckedAt: "2026-11-19T00:00:00.000Z", attestedAt: "2026-11-19T01:00:00.000Z"},
    certificateValidThrough: "2028-04-30", nextReviewAt: "2027-02-17T00:00:00.000Z",
    placeIdLastConfirmedAt: "2026-11-19T00:00:00.000Z", verificationMethod: "manual_official_directory"};
  for (const [value, expected] of [[record, true], [{...record, status: "revoked"}, false],
    [{...record, certificateValidThrough: "2026-11-19"}, false], [{...record, googlePlaceId: "other"}, false], [null, false]] as const) {
    const result = await answerHistoryQuestion(reference, {ordinal: 1}, {
      details: async (id) => ({id, name: "Place", types: []}),
      registry: {loadByPlaceIds: async () => new Map([["place-one", value]])},
    }, now);
    assert.equal(result.official, expected);
  }
});

test("Place Details uses a narrow mask and rejects a different returned ID", async () => {
  let fieldMask = "";
  const fetcher = (async (_url: unknown, options?: RequestInit) => {
    fieldMask = (options?.headers as Record<string, string>)["X-Goog-FieldMask"];
    return {ok: true, json: async () => ({id: "different-id", displayName: {text: "Place"}})} as Response;
  }) as typeof fetch;
  const result = await googleHistoryDetails("test-key", fetcher)("place-one", new AbortController().signal);
  assert.equal(result, null);
  assert.equal(fieldMask, "id,displayName,types,primaryType,rating,priceLevel,userRatingCount,priceRange,location");
});

test("fresh facts use only valid exact-ID details and omit missing or invalid fields", async () => {
  const fetcher = (async () => ({ok: true, json: async () => ({id: "place-two", displayName: {text: "Second Place"},
    types: ["restaurant", "korean_restaurant"], rating: 4.3, priceLevel: "PRICE_LEVEL_MODERATE"})}) as Response) as typeof fetch;
  const place = await googleHistoryDetails("test-key", fetcher)("place-two", new AbortController().signal);
  assert.ok(place);
  const facts = currentPlaceFacts(place);
  assert.match(facts.join(" "), /Korean.*4\.3.*moderate/);
  assert.deepEqual(currentPlaceFacts({id: "place-one", name: "Place", types: [], rating: NaN, priceLevel: "unknown"}), []);
  assert.deepEqual(currentPlaceFacts({id: "place-one", name: "Place", types: ["toString"], rating: 7}), []);
});
