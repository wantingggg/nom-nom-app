/* eslint-disable require-jsdoc, valid-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {Firestore} from "firebase-admin/firestore";
import {FirestoreHalalVerificationRepository}
  from "../src/recommendation/halal-verification-repository.js";
import {orchestrateRecommendation}
  from "../src/recommendation/orchestrator.js";
import {toPublicRecommendationResponse}
  from "../src/recommendation/public-response.js";
import {PlacesTransport}
  from "../src/recommendation/retrieval/contracts.js";

const now = new Date("2026-11-20T00:00:00.000Z");
const origin = {source: "gps" as const, latitude: 3, longitude: 101};

function official(placeId: string, extra: Record<string, unknown> = {}) {
  return {
    schemaVersion: 1,
    status: "active",
    googlePlaceId: placeId,
    matchStatus: "confirmed",
    officialHolderName: "Test Holder",
    officialPremiseName: "Test Outlet",
    officialPremiseAddress: "Test address",
    branchDescriptor: "Test unit",
    sourceUrl: "https://www.halal.gov.my/",
    evidenceReference: "private-test-reference",
    reviewerId: "private-test-reviewer",
    sourceCheckedAt: "2026-11-19T00:00:00.000Z",
    certificateValidThrough: "2028-04-30",
    nextReviewAt: "2027-02-17T00:00:00.000Z",
    placeIdLastConfirmedAt: "2026-11-19T00:00:00.000Z",
    certificationStatusCheck: "not_explicitly_shown",
    reviewerAttestation: {
      noKnownConflictingOfficialEvidence: true,
      reviewerId: "private-test-reviewer",
      sourceCheckedAt: "2026-11-19T00:00:00.000Z",
      attestedAt: "2026-11-19T01:00:00.000Z",
    },
    verificationMethod: "manual_official_directory",
    ...extra,
  };
}

function mockFirestore(values: Map<string, unknown>, fail = false) {
  const requested: string[] = [];
  const firestore = {
    collection: (name: string) => {
      assert.equal(name, "halalOutletVerifications");
      return {doc: (id: string) => ({id})};
    },
    getAll: async (...refs: Array<{id: string}>) => {
      if (fail) throw new Error("private upstream details");
      return refs.map(({id}) => {
        requested.push(id);
        return {id, exists: values.has(id), data: () => values.get(id)};
      });
    },
  } as unknown as Firestore;
  return {repository: new FirestoreHalalVerificationRepository(firestore),
    requested};
}

function place(id: string, googleHalal = false) {
  return {
    id,
    displayName: {text: id},
    location: {latitude: 3, longitude: 101},
    primaryType: "restaurant",
    types: googleHalal ? ["restaurant", "halal_restaurant"] : ["restaurant"],
    businessStatus: "OPERATIONAL",
  };
}

function places(values: unknown[]): PlacesTransport {
  return {
    searchNearby: async () => ({places: values}),
    searchText: async () => ({places: values}),
  };
}

test("Firestore reads only distinct exact candidate IDs", async () => {
  const store = mockFirestore(new Map([["valid", official("valid")]]));
  const result = await store.repository.loadByPlaceIds([
    "valid", "missing", "valid", "bad/id",
  ]);
  assert.deepEqual(store.requested, ["valid", "missing"]);
  assert.deepEqual([...result.keys()], ["valid"]);
});

test("an unfinished Firestore batch prevents extra reads", async () => {
  let reads = 0;
  let finish: (() => void) | undefined;
  const firestore = {
    collection: () => ({doc: (id: string) => ({id})}),
    getAll: async () => {
      reads++;
      await new Promise<void>((resolve) => {
        finish = resolve;
      });
      return [];
    },
  } as unknown as Firestore;
  const repository = new FirestoreHalalVerificationRepository(firestore);
  const first = repository.loadByPlaceIds(["first"]);
  await assert.rejects(repository.loadByPlaceIds(["second"]), /in flight/);
  assert.equal(reads, 1);
  assert.ok(finish);
  finish();
  await first;
});

test("verified and invalid branches preserve CBF policy", async () => {
  const store = mockFirestore(new Map<string, unknown>([
    ["valid", official("valid")],
    ["expired", official("expired", {
      certificateValidThrough: "2026-11-19",
    })],
    ["revoked", official("revoked", {status: "revoked"})],
    ["mismatch", official("another-branch")],
    ["malformed", {status: "active"}],
    ["google", official("google", {status: "revoked"})],
  ]));
  const ids = ["valid", "missing", "expired", "revoked", "mismatch",
    "malformed", "google"];
  const response = await orchestrateRecommendation("test-user", {
    mode: "directory", origin,
  }, {
    loadProfile: async () => ({exists: true, data: {halalRequired: true}}),
    placesTransport: places(ids.map((id) =>
      place(id, id === "google" || id === "valid"))),
    halalVerificationRepository: store.repository,
    now: () => now,
  });
  assert.ok("mainResults" in response);
  if (!("mainResults" in response)) return;
  const byId = new Map(response.mainResults.map((item) =>
    [item.evaluation.candidate.placeId, item]));
  assert.deepEqual([...byId.keys()].sort(), ["google", "valid"]);
  assert.equal(byId.get("valid")?.evaluation.evidence.halalStatus,
    "officially_verified");
  assert.equal(byId.get("google")?.evaluation.evidence.halalStatus,
    "google_listed_halal");
  assert.deepEqual(response.excluded.map((item) => item.candidate.placeId)
    .sort(), ["expired", "malformed", "mismatch", "missing", "revoked"]);
  const publicResponse = toPublicRecommendationResponse(response);
  const publicItem = publicResponse.mainResults.find((item) =>
    item.restaurant.placeId === "valid");
  assert.equal(publicItem?.halalStatus, "officially_verified");
  for (const privateValue of [
    "officialHalalCheckedAt", "2026-11-19T00:00:00.000Z",
    "evidenceReference", "reviewerId", "certificateValidThrough",
    "nextReviewAt",
  ]) {
    assert.equal(JSON.stringify(publicResponse).includes(privateValue), false);
  }
  assert.equal(JSON.stringify(publicResponse).includes("private-test-"), false);
  assert.deepEqual(store.requested.sort(), [...ids].sort());
});

test("unavailable registry preserves independent Google evidence", async () => {
  const store = mockFirestore(new Map(), true);
  const response = await orchestrateRecommendation("test-user", {
    mode: "directory", origin,
  }, {
    loadProfile: async () => ({exists: true, data: {halalRequired: true}}),
    placesTransport: places([place("google", true), place("unknown")]),
    halalVerificationRepository: store.repository,
    now: () => now,
  });
  assert.ok("mainResults" in response);
  if (!("mainResults" in response)) return;
  assert.deepEqual(response.mainResults.map((item) =>
    item.evaluation.candidate.placeId), ["google"]);
  assert.equal(response.mainResults[0].evaluation.evidence.halalStatus,
    "google_listed_halal");
  assert.deepEqual(response.excluded.map((item) => item.candidate.placeId),
    ["unknown"]);
  assert.ok(response.diagnostics.retrieval.limitations.includes(
    "halal_verification_unavailable",
  ));
});

test("registry timeout returns a bounded fail-closed result", async () => {
  const response = await orchestrateRecommendation("test-user", {
    mode: "directory", origin,
  }, {
    loadProfile: async () => ({exists: true, data: {halalRequired: true}}),
    placesTransport: places([place("unknown")]),
    halalVerificationRepository: {loadByPlaceIds: () =>
      new Promise(() => undefined)},
    halalVerificationTimeoutMs: 10,
  });
  assert.equal(response.status, "no_eligible_candidates");
  assert.ok("diagnostics" in response &&
    response.diagnostics.retrieval.limitations.includes(
      "halal_verification_unavailable",
    ));
});
