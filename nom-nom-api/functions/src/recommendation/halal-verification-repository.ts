/* eslint-disable require-jsdoc, valid-jsdoc */
import {Firestore} from "firebase-admin/firestore";
import {HalalVerificationRepository} from "./halal-verification.js";

const collectionName = "halalOutletVerifications";
// Three existing Places calls return at most 20 candidates each.
const maximumCandidateIds = 60;

function validDocumentId(value: string): boolean {
  return value.length > 0 && value !== "." && value !== ".." &&
    !value.includes("/") && !value.includes("\0") &&
    Buffer.byteLength(value, "utf8") <= 1500;
}

/** Reads only exact candidate document IDs, without querying or writing. */
export class FirestoreHalalVerificationRepository implements
  HalalVerificationRepository {
  private inFlight = false;

  constructor(private readonly firestore: Firestore) {}

  async loadByPlaceIds(placeIds: string[]): Promise<Map<string, unknown>> {
    const unique = [...new Set(placeIds)];
    if (unique.length > maximumCandidateIds) {
      throw new Error("Too many verification candidates.");
    }
    const valid = unique.filter(validDocumentId);
    if (valid.length === 0) return new Map();
    if (this.inFlight) {
      throw new Error("Verification lookup already in flight.");
    }
    const refs = valid.map((id) =>
      this.firestore.collection(collectionName).doc(id));
    this.inFlight = true;
    try {
      const snapshots = await this.firestore.getAll(...refs);
      const records = new Map<string, unknown>();
      for (const snapshot of snapshots) {
        if (snapshot.exists && valid.includes(snapshot.id)) {
          records.set(snapshot.id, snapshot.data());
        }
      }
      return records;
    } finally {
      this.inFlight = false;
    }
  }
}
