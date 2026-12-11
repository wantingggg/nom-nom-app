/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {PublicRecommendationResponse} from "../src/recommendation/index.js";
import {createRecommendationReference, isRecommendationReference} from "../src/assistant/recommendation-reference.js";
import {safeStoredRecommendation} from "../src/assistant/stored-safety.js";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {FirestoreAssistantSessionRepository} from "../src/assistant/session-repository.js";

test("reference keeps only ordered place IDs and generated identifiers", () => {
  const response = {
    mainResults: [{restaurant: {placeId: "place-one", name: "private name", photoName: "places/secret/photos/secret"},
      halalStatus: "officially_verified", explanations: [{text: "private explanation"}], relativeCloseness: 0.9}],
    alternatives: [{restaurant: {placeId: "place-two", formattedAddress: "private address"}}],
  } as unknown as PublicRecommendationResponse;
  const reference = createRecommendationReference(response);
  assert.ok(reference);
  assert.deepEqual(reference.mainPlaceIds, ["place-one"]);
  assert.deepEqual(reference.alternativePlaceIds, ["place-two"]);
  assert.deepEqual(Object.keys(reference).sort(), ["alternativePlaceIds", "generationId", "kind", "mainPlaceIds", "messageId", "version"].sort());
  assert.doesNotMatch(JSON.stringify(reference), /private|photos|officially_verified|0\.9/);
  assert.deepEqual(safeStoredRecommendation(reference), {recommendation: null, refreshRequired: true});
});

test("Firestore writer associates a new reference once and preserves it across turns", async () => {
  const now = new Date("2026-11-20T00:00:00Z");
  let stored: Record<string, unknown> = {revision: 0, state: {}, lastRecommendation: null,
    createdAt: now, updatedAt: now, expiresAt: new Date(now.getTime() + 86_400_000)};
  let counter = 0;
  const writes: Array<{id: string; value: Record<string, unknown>}> = [];
  const messages = {doc: (id?: string) => ({id: id ?? `generated-${++counter}`})};
  const session = {collection: () => messages};
  const firestore = {
    collection: () => ({doc: () => ({collection: () => ({doc: () => session})})}),
    runTransaction: async (run: (transaction: unknown) => Promise<unknown>) => run({
      get: async () => ({exists: true, data: () => stored, readTime: Timestamp.fromDate(now)}),
      update: (_ref: unknown, value: Record<string, unknown>) => {
        stored = {...stored, ...value};
      },
      create: (ref: {id: string}, value: Record<string, unknown>) => {
        writes.push({id: ref.id, value});
      },
    }),
  } as unknown as Firestore;
  const repository = new FirestoreAssistantSessionRepository(firestore);
  const reference = {kind: "recommendation_reference" as const, version: 1 as const,
    generationId: "generation-1", messageId: "message-1", mainPlaceIds: ["place-one"], alternativePlaceIds: []};
  const commit = {expectedRevision: 0, state: {schemaVersion: 1 as const, revision: 0,
    soft: {}, hard: {}, ahpPriorities: []}, lastRecommendation: reference,
  userMessage: "hello", assistantMessage: "ready", responseKind: "recommendation", now};
  await repository.commit("user", "session", commit);
  assert.equal(writes[1].id, "message-1");
  assert.equal(stored.messageSequenceStartRevision, 1);
  assert.deepEqual([writes[0].value.turnRevision, writes[0].value.turnPart], [1, 0]);
  assert.deepEqual([writes[1].value.turnRevision, writes[1].value.turnPart], [1, 1]);
  assert.deepEqual(stored.lastRecommendation, reference);
  await repository.commit("user", "session", {...commit, expectedRevision: 1});
  assert.notEqual(writes[3].id, "message-1");
  assert.equal(stored.messageSequenceStartRevision, 1);
  assert.deepEqual([writes[2].value.turnRevision, writes[2].value.turnPart], [2, 0]);
  assert.deepEqual([writes[3].value.turnRevision, writes[3].value.turnPart], [2, 1]);
  assert.deepEqual(stored.lastRecommendation, reference);
  assert.equal(writes[1].value.recommendationGenerationId, "generation-1");
  const followupReference = {placeId: "place-one", generationId: "generation-1", recommendationMessageId: "message-1"};
  await repository.commit("user", "session", {...commit, expectedRevision: 2,
    responseKind: "explanation", assistantMessage: "An explanation was provided.", followupReference});
  assert.deepEqual(writes[5].value.followupReference, followupReference);
  await assert.rejects(repository.commit("user", "session", {...commit, expectedRevision: 3,
    responseKind: "explanation", followupReference: {...followupReference, placeId: "other-place"}}));
  stored.messageSequenceStartRevision = 99;
  const writesBeforeInvalidBoundary = writes.length;
  await assert.rejects(repository.commit("user", "session", {...commit, expectedRevision: 3}));
  assert.equal(writes.length, writesBeforeInvalidBoundary);
});

test("malformed or contaminated references are never accepted", () => {
  const reference = {
    kind: "recommendation_reference", version: 1, generationId: "generation-1", messageId: "message-1",
    mainPlaceIds: ["place-one"], alternativePlaceIds: ["place-two"],
  };
  assert.equal(isRecommendationReference(reference), true);
  for (const bad of [
    {...reference, mainPlaceIds: "place-one"},
    {...reference, version: 2},
    {...reference, alternativePlaceIds: ["place-one"]},
    {...reference, photoName: "places/secret/photos/secret"},
    {...reference, messageId: "../other"},
  ]) {
    assert.equal(isRecommendationReference(bad), false);
    assert.deepEqual(safeStoredRecommendation(bad), {recommendation: null, refreshRequired: true});
  }
});
