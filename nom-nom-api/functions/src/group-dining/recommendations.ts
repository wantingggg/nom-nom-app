/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {randomUUID} from "node:crypto";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {orchestrateRecommendation, RecommendationOrchestratorDependencies} from "../standard-recommendation/orchestrator.js";
import {toPublicRecommendationResponse} from "../standard-recommendation/public-response.js";
import {readMatchingSnapshot} from "./matching-snapshot.js";
import {CurrentGroupPlace} from "./current-places.js";

export async function generateGroupRecommendations(
  db: Firestore, groupId: string, uid: string,
  dependencies: Omit<RecommendationOrchestratorDependencies, "loadProfile">,
) {
  const snapshot = await readMatchingSnapshot(db, groupId, uid);
  const ref = db.collection("groups").doc(groupId);
  const resultRef = ref.collection("recommendations").doc("current");
  const token = randomUUID();
  await db.runTransaction(async (tx) => {
    const [group, previous] = await tx.getAll(ref, resultRef);
    const data = group.data();
    if (data?.status !== "open" || data.hostUid !== uid || data.version !== snapshot.version || data.allReady !== true) {
      throw new HttpsError("aborted", "Group changed. Please try again.");
    }
    const lease = previous.data();
    if (lease?.state === "generating" && lease.expiresAt instanceof Timestamp && lease.expiresAt.toMillis() > Date.now()) {
      throw new HttpsError("resource-exhausted", "Group matching is already in progress.");
    }
    tx.set(resultRef, {state: "generating", token, groupVersion: snapshot.version,
      expiresAt: Timestamp.fromMillis(Date.now() + 60000)});
  });
  try {
    const prefs = snapshot.preferences;
    const internal = await orchestrateRecommendation(uid, {
      mode: "ai", origin: {source: "selected_area", ...prefs.sharedLocation},
      chatbot: {soft: {cuisineIds: prefs.cuisineIds, budgetMyr: prefs.budgetMedianMyr,
        preferredDistanceKm: prefs.preferredDistanceMedianKm}, hard: {halalRequired: prefs.halalRequired}},
    }, {...dependencies, loadProfile: async () => ({exists: false, data: null})});
    const response = toPublicRecommendationResponse(internal);
    await db.runTransaction(async (tx) => {
      const [group, result] = await tx.getAll(ref, resultRef);
      const current = group.data();
      if (current?.status !== "open" || current.hostUid !== uid || current.version !== snapshot.version ||
          current.allReady !== true || result.data()?.token !== token) {
        throw new HttpsError("aborted", "Group changed. Please try again.");
      }
      tx.set(resultRef, {state: "ready", generationId: token, groupVersion: snapshot.version, status: response.status,
        mainPlaceIds: response.mainResults.map((item) => item.restaurant.placeId),
        alternativePlaceIds: response.alternatives.map((item) => item.restaurant.placeId),
        createdAt: Timestamp.now()});
    });
    return {...response, generationId: token, groupVersion: snapshot.version};
  } catch (error) {
    await db.runTransaction(async (tx) => {
      const current = await tx.get(resultRef);
      if (current.data()?.token === token) tx.delete(resultRef);
    });
    throw error;
  }
}

export async function readGroupRecommendationReferences(db: Firestore, groupId: string, uid: string) {
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId)) throw new HttpsError("invalid-argument", "Invalid group.");
  const ref = db.collection("groups").doc(groupId);
  return db.runTransaction(async (tx) => {
    const [group, member, result] = await tx.getAll(ref, ref.collection("members").doc(uid), ref.collection("recommendations").doc("current"));
    const current = group.data();
    if (current?.status !== "open" || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    const data = result.data();
    if (data?.state !== "ready" || data.groupVersion !== current.version || current.allReady !== true) {
      throw new HttpsError("failed-precondition", "Group recommendations are unavailable or out of date.");
    }
    return {status: data.status, generationId: data.generationId, groupVersion: data.groupVersion,
      mainPlaceIds: data.mainPlaceIds, alternativePlaceIds: data.alternativePlaceIds};
  });
}

export async function readGroupRecommendationStatus(db: Firestore, groupId: string, uid: string) {
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId)) throw new HttpsError("invalid-argument", "Invalid group.");
  const ref = db.collection("groups").doc(groupId);
  return db.runTransaction(async (tx) => {
    const [group, member, result] = await tx.getAll(ref, ref.collection("members").doc(uid), ref.collection("recommendations").doc("current"));
    const current = group.data();
    if (current?.status !== "open" || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    const data = result.data();
    if (!data) return {state: "idle"};
    if (data.groupVersion !== current.version || current.allReady !== true) return {state: "stale"};
    if (data.state === "generating") {
      return {state: data.expiresAt instanceof Timestamp && data.expiresAt.toMillis() > Date.now() ? "generating" : "idle"};
    }
    return {state: data.state === "ready" ? "ready" : "idle"};
  });
}

export async function readGroupRecommendationCards(
  db: Firestore, groupId: string, uid: string,
  details: (id: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
) {
  const snapshot = await readGroupRecommendationReferences(db, groupId, uid);
  const ids = [...snapshot.mainPlaceIds, ...snapshot.alternativePlaceIds];
  if (typeof snapshot.generationId !== "string" || ids.length > 60 ||
      ids.some((id) => typeof id !== "string" || !/^[A-Za-z0-9_-]{5,300}$/.test(id))) {
    throw new HttpsError("failed-precondition", "Group recommendations are unavailable.");
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  try {
    const cards: {placeId: string; details: CurrentGroupPlace | null; detailsStatus: "current" | "unavailable"; matchPercent: null; historicalRank: null; historicalExplanation: null}[] = [];
    for (let i = 0; i < ids.length; i += 5) {
      const batch = await Promise.all(ids.slice(i, i + 5).map(async (id) => {
        try {
          const place = await details(id, controller.signal);
          const safe = place?.placeId === id ? place : null;
          return {placeId: id, details: safe, detailsStatus: safe ? "current" as const : "unavailable" as const,
            matchPercent: null, historicalRank: null, historicalExplanation: null};
        } catch (_) {
          return {placeId: id, details: null, detailsStatus: "unavailable" as const,
            matchPercent: null, historicalRank: null, historicalExplanation: null};
        }
      }));
      cards.push(...batch);
    }
    const latest = await readGroupRecommendationReferences(db, groupId, uid);
    if (latest.generationId !== snapshot.generationId || latest.groupVersion !== snapshot.groupVersion) {
      throw new HttpsError("aborted", "Group recommendations changed. Please try again.");
    }
    return {state: "ready", status: snapshot.status, generationId: snapshot.generationId,
      groupVersion: snapshot.groupVersion, detailsSource: "current_google_places",
      historicalRankingAvailable: false, mainResults: cards.slice(0, snapshot.mainPlaceIds.length),
      alternatives: cards.slice(snapshot.mainPlaceIds.length)};
  } finally {
    clearTimeout(timer);
  }
}
