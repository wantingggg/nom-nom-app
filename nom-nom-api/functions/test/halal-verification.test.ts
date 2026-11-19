/* eslint-disable require-jsdoc */
import assert from "node:assert/strict";
import test from "node:test";
import {
  HalalVerificationRecord,
  HalalVerificationRepository,
  attachOfficialHalalVerifications,
  validateOfficialHalalVerification,
} from "../src/recommendation/halal-verification.js";
import {RestaurantCandidate} from "../src/recommendation/contracts.js";
import {evaluateCandidate} from "../src/recommendation/eligibility.js";
import {interpretPreferences} from "../src/recommendation/preferences.js";

const now = new Date("2026-11-20T00:00:00.000Z");

function record(
  overrides: Partial<HalalVerificationRecord> = {},
): HalalVerificationRecord {
  return {
    schemaVersion: 1,
    googlePlaceId: "place-sushi-king-sunway",
    status: "active",
    matchStatus: "confirmed",
    authority: "JAKIM",
    certificateReference: "TEST-CERTIFICATE-REFERENCE",
    officialHolderName: "Test Restaurant Sdn Bhd",
    officialPremiseName: "Test Restaurant Sunway Pyramid",
    officialPremiseAddress: "Unit TEST, Sunway Pyramid, Selangor",
    branchDescriptor: "Unit TEST, Sunway Pyramid",
    sourceUrl: "https://www.halal.gov.my/",
    sourceCheckedAt: "2026-11-19T00:00:00.000Z",
    certificateValidThrough: "2028-04-30",
    nextReviewAt: "2027-02-17T00:00:00.000Z",
    placeIdLastConfirmedAt: "2026-11-19T00:00:00.000Z",
    verificationMethod: "manual_official_directory",
    ...overrides,
  };
}

function candidate(
  placeId = "place-sushi-king-sunway",
  overrides: Partial<RestaurantCandidate> = {},
): RestaurantCandidate {
  return {
    placeId,
    name: "Test Restaurant Sunway Pyramid",
    latitude: 3.073,
    longitude: 101.607,
    primaryType: "restaurant",
    types: ["restaurant"],
    businessStatus: "OPERATIONAL",
    ...overrides,
  };
}

function mandatoryHalalPreferences() {
  return interpretPreferences({
    origin: {
      source: "selected_area",
      latitude: 3.073,
      longitude: 101.607,
    },
    profile: {halalRequired: true},
    candidates: [],
  });
}

test("valid exact-outlet record becomes officially verified", () => {
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record(),
    now,
  );

  assert.equal(result?.googlePlaceId, "place-sushi-king-sunway");
  assert.equal(result?.authority, "JAKIM");
  assert.equal(result?.certificateValidThrough, "2028-04-30");
});

test("expired certificate is rejected", () => {
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({certificateValidThrough: "2026-11-19"}),
    now,
  );

  assert.equal(result, null);
});

test("review date cannot extend beyond the 90-day interval", () => {
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({nextReviewAt: "2027-03-01T00:00:00.000Z"}),
    now,
  );

  assert.equal(result, null);
});

test("overdue review is rejected despite valid certificate", () => {
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({nextReviewAt: "2026-11-19T12:00:00.000Z"}),
    now,
  );

  assert.equal(result, null);
});

test("pending, incomplete, and wrong-branch records are rejected", () => {
  assert.equal(validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({status: "pending"}),
    now,
  ), null);
  assert.equal(validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({certificateReference: null}),
    now,
  ), null);
  assert.equal(validateOfficialHalalVerification(
    "place-other-branch",
    record(),
    now,
  ), null);
});

test("repository enrichment attaches only an exact valid record", async () => {
  const repository: HalalVerificationRepository = {
    loadByPlaceIds: async () => new Map([
      ["place-sushi-king-sunway", record()],
      ["place-other-branch", record()],
    ]),
  };
  const values = await attachOfficialHalalVerifications([
    candidate(),
    candidate("place-other-branch"),
  ], repository, now);

  assert.equal(
    values[0].officialHalalVerification?.googlePlaceId,
    "place-sushi-king-sunway",
  );
  assert.equal(values[1].officialHalalVerification, undefined);
});

test("CBF accepts supported evidence and rejects unknown status", () => {
  const preferences = mandatoryHalalPreferences();
  const officialEvidence = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record(),
    now,
  );
  assert.notEqual(officialEvidence, null);

  const official = evaluateCandidate(candidate(
    "place-sushi-king-sunway",
    {officialHalalVerification: officialEvidence},
  ), preferences);
  const google = evaluateCandidate(candidate(
    "place-google-halal",
    {types: ["restaurant", "halal_restaurant"]},
  ), preferences);
  const unknown = evaluateCandidate(candidate("place-unknown"), preferences);

  assert.equal(official.eligible, true);
  assert.equal(official.evidence.halalStatus, "officially_verified");
  assert.equal(official.evidence.halalEvidenceSource,
    "manual_official_directory");
  assert.equal(google.eligible, true);
  assert.equal(google.evidence.halalStatus, "google_listed_halal");
  assert.equal(unknown.eligible, false);
  assert.equal(unknown.evidence.halalStatus, "halal_unknown");
  assert.deepEqual(unknown.exclusionCodes, ["halal_evidence_missing"]);
});
