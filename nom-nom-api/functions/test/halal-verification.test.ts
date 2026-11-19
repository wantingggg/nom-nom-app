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
    evidenceReference: "test-evidence",
    reviewerId: "test-reviewer",
    sourceCheckedAt: "2026-11-19T00:00:00.000Z",
    certificationStatusCheck: "not_explicitly_shown",
    reviewerAttestation: {
      noKnownConflictingOfficialEvidence: true,
      reviewerId: "test-reviewer",
      sourceCheckedAt: "2026-11-19T00:00:00.000Z",
      attestedAt: "2026-11-19T01:00:00.000Z",
    },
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

test("optional issuer and certificate reference may be absent", () => {
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({authority: null, certificateReference: null}),
    now,
  );
  assert.equal(result?.authority, null);
  assert.equal(result?.certificateReference, null);
});

test("explicit confirmation needs supporting status evidence", () => {
  assert.equal(validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({certificationStatusCheck: "explicitly_confirmed"}), now,
  ), null);
  const result = validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({
      certificationStatusCheck: "explicitly_confirmed",
      certificationStatusEvidenceReference: "official-status-evidence",
    }), now,
  );
  assert.notEqual(result, null);
});

test("missing, conflicting and unsupported status evidence is rejected", () => {
  const badRecords: unknown[] = [
    {...record(), certificationStatusCheck: undefined},
    {...record(), certificationStatusCheck: "unknown"},
    {...record(), certificationStatusCheck: "not_current"},
    {...record(), reviewerAttestation: undefined},
    {...record(), reviewerAttestation: {
      ...record().reviewerAttestation,
      noKnownConflictingOfficialEvidence: false,
    }},
    {...record(), reviewerAttestation: {
      ...record().reviewerAttestation, reviewerId: "another-reviewer",
    }},
    {...record(), reviewerAttestation: {
      ...record().reviewerAttestation,
      sourceCheckedAt: "2026-11-18T00:00:00.000Z",
    }},
    {...record(), reviewerAttestation: {
      ...record().reviewerAttestation,
      attestedAt: "2026-11-18T00:00:00.000Z",
    }},
    {...record(), reviewerAttestation: {
      ...record().reviewerAttestation,
      attestedAt: "2026-11-21T00:00:00.000Z",
    }},
  ];
  for (const value of badRecords) {
    assert.equal(validateOfficialHalalVerification(
      "place-sushi-king-sunway", value, now,
    ), null);
  }
});

test("pending, incomplete, and wrong-branch records are rejected", () => {
  assert.equal(validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({status: "pending"}),
    now,
  ), null);
  assert.equal(validateOfficialHalalVerification(
    "place-sushi-king-sunway",
    record({evidenceReference: ""}),
    now,
  ), null);
  assert.equal(validateOfficialHalalVerification(
    "place-other-branch",
    record(),
    now,
  ), null);
});

test("mandatory fields, official source and timestamps are enforced", () => {
  const invalid: Array<Partial<HalalVerificationRecord>> = [
    {reviewerId: ""},
    {evidenceReference: ""},
    {officialPremiseName: ""},
    {officialPremiseAddress: ""},
    {branchDescriptor: ""},
    {sourceUrl: "https://halal.gov.my.example.com/"},
    {sourceUrl: "http://www.halal.gov.my/"},
    {sourceCheckedAt: "2026-11-19"},
    {sourceCheckedAt: "2026-02-30T00:00:00.000Z"},
    {placeIdLastConfirmedAt: null},
    {nextReviewAt: null},
    {matchStatus: "unmatched"},
    {certificateValidThrough: "2028-02-30"},
  ];
  for (const override of invalid) {
    assert.equal(validateOfficialHalalVerification(
      "place-sushi-king-sunway", record(override), now,
    ), null);
  }
});

test("suspended and revoked records are never accepted", () => {
  for (const status of ["suspended", "revoked"] as const) {
    assert.equal(validateOfficialHalalVerification(
      "place-sushi-king-sunway", record({status}), now,
    ), null);
  }
});

test("review deadline cannot precede the check or exceed expiry", () => {
  for (const override of [
    {nextReviewAt: "2026-11-19T00:00:00.000Z"},
    {certificateValidThrough: "2026-12-01"},
  ]) {
    assert.equal(validateOfficialHalalVerification(
      "place-sushi-king-sunway", record(override), now,
    ), null);
  }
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
