/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {randomUUID} from "node:crypto";
import {DocumentData, DocumentReference, FieldValue, Firestore, Timestamp, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {orchestrateRecommendation, RecommendationOrchestratorDependencies} from "../standard-recommendation/orchestrator.js";
import {toPublicRecommendationResponse} from "../standard-recommendation/public-response.js";
import {readMatchingSnapshot} from "./matching-snapshot.js";
import {CurrentGroupPlace} from "./current-places.js";
import {aggregateGroupPreferences} from "./aggregation.js";
import {GroupAggregationContract} from "./contract.js";
import {commitGroupNotifications, prepareGroupNotifications} from "../notifications/events.js";
import {balancedGroupTransport} from "./balanced-retrieval.js";
import {assessCurrentGroupFit, GroupMatchCurrentFit} from "./current-fit.js";

export async function generateGroupRecommendations(
  db: Firestore, groupId: string, uid: string,
  dependencies: Omit<RecommendationOrchestratorDependencies, "loadProfile">,
  scoreSnapshotsEnabled = false,
) {
  const snapshot = await readMatchingSnapshot(db, groupId, uid);
  const ref = db.collection("groups").doc(groupId);
  const resultRef = ref.collection("recommendations").doc("current");
  const token = randomUUID();
  await db.runTransaction(async (tx) => {
    const [group, previous] = await tx.getAll(ref, resultRef);
    const data = group.data();
    if (data?.status !== "open" || data.hostUid !== uid || data.version !== snapshot.version || data.allReady !== true || data.memberCount < 2) {
      throw new HttpsError("aborted", "Group changed. Please try again.");
    }
    const lease = previous.data();
    if (lease?.state === "generating" && lease.expiresAt instanceof Timestamp && lease.expiresAt.toMillis() > Date.now()) {
      throw new HttpsError("resource-exhausted", "Group matching is already in progress.");
    }
    const prior = lease?.state === "ready" ? lease : lease?.prior;
    tx.set(resultRef, {state: "generating", token, groupVersion: snapshot.version, membershipRevision: snapshot.membershipRevision,
      expiresAt: Timestamp.fromMillis(Date.now() + 60000),
      ...(prior?.state === "ready" ? {prior} : {})});
  });
  try {
    const prefs = snapshot.preferences;
    const internal = await orchestrateRecommendation(uid, {
      mode: "ai", origin: {source: "selected_area", ...prefs.sharedLocation},
      chatbot: {soft: {cuisineIds: prefs.cuisineIds, budgetMyr: prefs.budgetMedianMyr,
        preferredDistanceKm: prefs.preferredDistanceMedianKm}, hard: {halalRequired: prefs.halalRequired}},
    }, {...dependencies, placesTransport: balancedGroupTransport(dependencies.placesTransport, prefs.cuisineIds, prefs.halalRequired),
      groupCuisineDiscovery: true, loadProfile: async () => ({exists: false, data: null})});
    const response = toPublicRecommendationResponse(internal);
    await db.runTransaction(async (tx) => {
      const votingRef = ref.collection("voting").doc("current");
      const [group, result, voting] = await tx.getAll(ref, resultRef, votingRef);
      const current = group.data();
      if (current?.status !== "open" || current.hostUid !== uid || current.version !== snapshot.version ||
          current.allReady !== true || current.memberCount < 2 || result.data()?.token !== token) {
        throw new HttpsError("aborted", "Group changed. Please try again.");
      }
      // The version check above means these are the members it was generated for.
      const members = await tx.get(ref.collection("members"));
      const ready = await prepareGroupNotifications(db, tx, members.docs.map((doc) => doc.id), uid,
        {type: "recommendations_ready", groupId, key: token}, Date.now());
      // A successful new group generation supersedes an AI decision atomically.
      // Do not remove it when generation merely starts or fails.
      if (voting.data()?.source === "assistant") tx.delete(votingRef);
      tx.set(ref.collection("internal").doc("assistantValidity"), {generationRevision: FieldValue.increment(1)}, {merge: true});
      tx.set(resultRef, {state: "ready", generationId: token, groupVersion: snapshot.version, membershipRevision: snapshot.membershipRevision, status: response.status,
        mainPlaceIds: response.mainResults.map((item) => item.restaurant.placeId),
        alternativePlaceIds: response.alternatives.map((item) => item.restaurant.placeId),
        ...(scoreSnapshotsEnabled ? {scores: [...response.mainResults, ...response.alternatives].map((item, index) => ({
          placeId: item.restaurant.placeId, rank: index + 1,
          score: typeof item.relativeCloseness === "number" && Number.isFinite(item.relativeCloseness) &&
            item.relativeCloseness >= 0 && item.relativeCloseness <= 1 ? item.relativeCloseness : null,
        }))} : {}),
        createdAt: FieldValue.serverTimestamp()});
      commitGroupNotifications(tx, ready);
    });
    return {...response, generationId: token, groupVersion: snapshot.version};
  } catch (error) {
    await db.runTransaction(async (tx) => {
      const current = await tx.get(resultRef);
      const pending = current.data();
      if (pending?.token === token) {
        if (pending.prior?.state === "ready") tx.set(resultRef, pending.prior);
        else tx.delete(resultRef);
      }
    });
    throw error;
  }
}

/**
 * The group's combined preferences, read in the same transaction that
 * confirmed the result's groupVersion equals the group's current version.
 * Every preference write, readiness change or membership change bumps that
 * version transactionally, so these are the preferences the generation used.
 * Null when they cannot be read consistently; callers then omit the tooltip.
 * Server-side only: never returned to clients.
 */
async function combinedPreferencesInTransaction(
  tx: Transaction, ref: DocumentReference,
  group: DocumentData,
): Promise<GroupAggregationContract | null> {
  try {
    const members = await tx.get(ref.collection("members"));
    if (members.size < 2 || members.size > 20 || members.size !== group.memberCount) return null;
    const preferences = await tx.getAll(...members.docs.map((member) => ref.collection("privatePreferences").doc(member.id)));
    if (preferences.some((snapshot) => !snapshot.exists)) return null;
    return aggregateGroupPreferences(group.location, preferences.map((snapshot) => snapshot.data()));
  } catch (_) {
    return null;
  }
}

export async function readGroupRecommendationReferences(db: Firestore, groupId: string, uid: string, withPreferences = false) {
  if (!/^[A-Za-z0-9_-]{20}$/.test(groupId)) throw new HttpsError("invalid-argument", "Invalid group.");
  const ref = db.collection("groups").doc(groupId);
  return db.runTransaction(async (tx) => {
    const [group, member, result] = await tx.getAll(ref, ref.collection("members").doc(uid), ref.collection("recommendations").doc("current"));
    const current = group.data();
    if (current?.status !== "open" || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    const data = result.data();
    if (data?.state !== "ready" || data.groupVersion !== current.version || current.allReady !== true || current.memberCount < 2) {
      throw new HttpsError("failed-precondition", "Group recommendations are unavailable or out of date.");
    }
    const preferences = withPreferences ? await combinedPreferencesInTransaction(tx, ref, current) : null;
    return {status: data.status, generationId: data.generationId, groupVersion: data.groupVersion,
      mainPlaceIds: data.mainPlaceIds, alternativePlaceIds: data.alternativePlaceIds,
      scores: data.scores, createdAt: data.createdAt, preferences};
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
    if (data.groupVersion !== current.version || current.allReady !== true || current.memberCount < 2) {
      if (data.state === "generating" && data.prior?.state !== "ready") return {state: "idle"};
      const previous = data.state === "generating" ? data.prior : data;
      const reason = typeof previous.membershipRevision !== "number" ? "unknown" :
        (current.membershipRevision ?? 0) !== previous.membershipRevision ? "membership" : "preferences";
      return {state: "stale", reason};
    }
    if (data.state === "generating") {
      return {state: data.expiresAt instanceof Timestamp && data.expiresAt.toMillis() > Date.now() ? "generating" : "idle"};
    }
    return {state: data.state === "ready" ? "ready" : "idle"};
  });
}

export async function readGroupRecommendationCards(
  db: Firestore, groupId: string, uid: string,
  details: (id: string, signal: AbortSignal) => Promise<CurrentGroupPlace | null>,
  scoreSnapshotsEnabled = false,
) {
  const snapshot = await readGroupRecommendationReferences(db, groupId, uid, true);
  const ids = [...snapshot.mainPlaceIds, ...snapshot.alternativePlaceIds];
  if (typeof snapshot.generationId !== "string" || ids.length > 60 ||
      ids.some((id) => typeof id !== "string" || !/^[A-Za-z0-9_-]{5,300}$/.test(id))) {
    throw new HttpsError("failed-precondition", "Group recommendations are unavailable.");
  }
  const scores = new Map<string, {score: number | null; rank: number}>();
  if (scoreSnapshotsEnabled && Array.isArray(snapshot.scores) && snapshot.scores.length === ids.length) {
    const valid = snapshot.scores.every((entry: unknown, index: number) => {
      if (!entry || typeof entry !== "object" || Array.isArray(entry)) return false;
      const value = entry as {placeId?: unknown; rank?: unknown; score?: unknown};
      return value.placeId === ids[index] && value.rank === index + 1 &&
        (value.score === null || (typeof value.score === "number" && Number.isFinite(value.score) && value.score >= 0 && value.score <= 1));
    }) && new Set(ids).size === ids.length;
    if (valid) for (const entry of snapshot.scores) scores.set(entry.placeId, {score: entry.score, rank: entry.rank});
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  try {
    const cards: {placeId: string; details: CurrentGroupPlace | null; detailsStatus: "current" | "unavailable"; matchPercent: number | null; historicalRank: number | null; historicalExplanation: null; currentFit?: GroupMatchCurrentFit | null}[] = [];
    for (let i = 0; i < ids.length; i += 5) {
      const batch = await Promise.all(ids.slice(i, i + 5).map(async (id) => {
        try {
          const place = await details(id, controller.signal);
          const safe = place?.placeId === id ? place : null;
          const historical = scores.get(id);
          return {placeId: id, details: safe, detailsStatus: safe ? "current" as const : "unavailable" as const,
            matchPercent: historical?.score == null ? null : Math.round(historical.score * 100), historicalRank: historical?.rank ?? null, historicalExplanation: null};
        } catch (_) {
          const historical = scores.get(id);
          return {placeId: id, details: null, detailsStatus: "unavailable" as const,
            matchPercent: historical?.score == null ? null : Math.round(historical.score * 100), historicalRank: historical?.rank ?? null, historicalExplanation: null};
        }
      }));
      cards.push(...batch);
    }
    const latest = await readGroupRecommendationReferences(db, groupId, uid);
    if (latest.generationId !== snapshot.generationId || latest.groupVersion !== snapshot.groupVersion) {
      throw new HttpsError("aborted", "Group recommendations changed. Please try again.");
    }
    // Only after the version is confirmed unchanged for the whole read.
    const preferences = snapshot.preferences;
    for (const card of cards) {
      let fit: GroupMatchCurrentFit | null = null;
      if (preferences && card.details) {
        try {
          fit = assessCurrentGroupFit(card.details, preferences);
        } catch (_) {
          fit = null;
        }
      }
      card.currentFit = fit;
    }
    return {state: "ready", status: snapshot.status, generationId: snapshot.generationId,
      groupVersion: snapshot.groupVersion, detailsSource: "current_google_places",
      generatedAt: snapshot.createdAt instanceof Timestamp ? snapshot.createdAt.toDate().toISOString() : null,
      historicalRankingAvailable: scores.size > 0, mainResults: cards.slice(0, snapshot.mainPlaceIds.length),
      alternatives: cards.slice(snapshot.mainPlaceIds.length)};
  } finally {
    clearTimeout(timer);
  }
}
