/* eslint-disable valid-jsdoc, require-jsdoc */
import {
  ActiveOfficialHalalVerification,
  RestaurantCandidate,
} from "./contracts.js";

export const halalVerificationRecheckDays = 90;

export type HalalVerificationRecordStatus =
  | "pending"
  | "active"
  | "expired"
  | "revoked"
  | "suspended"
  | "rejected";

export interface HalalVerificationRecord {
  schemaVersion: 1;
  googlePlaceId: string | null;
  status: HalalVerificationRecordStatus;
  matchStatus: "unmatched" | "confirmed" | "rejected";
  authority: string | null;
  certificateReference: string | null;
  officialHolderName: string;
  officialPremiseName: string;
  officialPremiseAddress: string;
  branchDescriptor: string;
  sourceUrl: string;
  sourceCheckedAt: string | null;
  certificateValidThrough: string;
  nextReviewAt: string | null;
  placeIdLastConfirmedAt: string | null;
  verificationMethod: "manual_official_directory";
}

/** Storage boundary used only when the Firestore registry is enabled. */
export interface HalalVerificationRepository {
  loadByPlaceIds(placeIds: string[]): Promise<Map<string, unknown>>;
}

function nonEmpty(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0;
}

function instant(value: string | null): Date | null {
  if (value === null) return null;
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function validDateOnly(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00.000Z`);
  return !Number.isNaN(parsed.getTime()) &&
    parsed.toISOString().slice(0, 10) === value;
}

/** Treats a Malaysian certificate date as valid through its local day. */
function certificateExpiry(value: string): Date | null {
  if (!validDateOnly(value)) return null;
  return new Date(`${value}T15:59:59.999Z`);
}

function isRecord(value: unknown): value is HalalVerificationRecord {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const record = value as Partial<HalalVerificationRecord>;
  return record.schemaVersion === 1 &&
    record.status === "active" &&
    record.matchStatus === "confirmed" &&
    record.verificationMethod === "manual_official_directory" &&
    nonEmpty(record.googlePlaceId) &&
    nonEmpty(record.authority) &&
    nonEmpty(record.certificateReference) &&
    nonEmpty(record.officialHolderName) &&
    nonEmpty(record.officialPremiseName) &&
    nonEmpty(record.officialPremiseAddress) &&
    nonEmpty(record.branchDescriptor) &&
    nonEmpty(record.sourceUrl) &&
    nonEmpty(record.certificateValidThrough) &&
    (record.sourceCheckedAt === null || nonEmpty(record.sourceCheckedAt)) &&
    (record.nextReviewAt === null || nonEmpty(record.nextReviewAt)) &&
    (record.placeIdLastConfirmedAt === null ||
      nonEmpty(record.placeIdLastConfirmedAt));
}

/** Validates one exact-outlet official record without repairing bad data. */
export function validateOfficialHalalVerification(
  candidatePlaceId: string,
  value: unknown,
  now = new Date(),
): ActiveOfficialHalalVerification | null {
  if (!isRecord(value) || value.googlePlaceId !== candidatePlaceId) return null;
  const checked = instant(value.sourceCheckedAt);
  const review = instant(value.nextReviewAt);
  const placeConfirmed = instant(value.placeIdLastConfirmedAt);
  const expiry = certificateExpiry(value.certificateValidThrough);
  if (checked === null || review === null || placeConfirmed === null ||
    expiry === null) return null;

  const maximumReview = new Date(
    checked.getTime() + halalVerificationRecheckDays * 24 * 60 * 60 * 1000,
  );
  if (checked > now || placeConfirmed > now || review > maximumReview ||
    now > review || now > expiry) return null;

  return {
    googlePlaceId: candidatePlaceId,
    authority: value.authority as string,
    certificateReference: value.certificateReference as string,
    officialPremiseName: value.officialPremiseName,
    officialPremiseAddress: value.officialPremiseAddress,
    branchDescriptor: value.branchDescriptor,
    sourceUrl: value.sourceUrl,
    sourceCheckedAt: checked.toISOString(),
    certificateValidThrough: value.certificateValidThrough,
    nextReviewAt: review.toISOString(),
  };
}

/** Enriches only candidates with an exact, currently valid Place-ID record. */
export async function attachOfficialHalalVerifications(
  candidates: RestaurantCandidate[],
  repository: HalalVerificationRepository,
  now = new Date(),
): Promise<RestaurantCandidate[]> {
  const placeIds = [...new Set(candidates.flatMap((candidate) => {
    const placeId = candidate.placeId?.trim();
    return placeId ? [placeId] : [];
  }))];
  if (placeIds.length === 0) return candidates.map((value) => ({...value}));
  const records = await repository.loadByPlaceIds(placeIds);
  return candidates.map((candidate) => {
    const placeId = candidate.placeId?.trim();
    if (!placeId) return {...candidate};
    const verified = validateOfficialHalalVerification(
      placeId,
      records.get(placeId),
      now,
    );
    return {
      ...candidate,
      ...(verified === null ? {} : {officialHalalVerification: verified}),
    };
  });
}
