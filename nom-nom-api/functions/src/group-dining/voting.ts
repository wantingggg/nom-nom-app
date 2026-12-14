/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {randomUUID} from "node:crypto";
import {DocumentReference, FieldValue, Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {assistantFeatureEpoch} from "./assistant-feature.js";
import {commitGroupNotifications, noNotifications, prepareGroupNotifications} from "../notifications/events.js";

/** Reads every member's ID; call before the transaction's first write. */
async function selectedNotice(db: Firestore, tx: Transaction, group: DocumentReference, uid: string, selectionId: string, replaced: boolean) {
  const members = await tx.get(group.collection("members"));
  return prepareGroupNotifications(db, tx, members.docs.map((doc) => doc.id), uid,
    {type: "restaurant_selected", groupId: group.id, key: selectionId, source: "group_recommendation", replaced}, Date.now());
}

/** Select an entry from the current committed recommendation generation. */
export async function selectGroupRestaurant(db: Firestore, uid: string | null, input: unknown) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid selection.");
  const data = input as Record<string, unknown>;
  if (data.action !== "select" || typeof data.groupId !== "string" || !/^[A-Za-z0-9_-]{20}$/.test(data.groupId) ||
      typeof data.placeId !== "string" || !/^[A-Za-z0-9_-]{5,300}$/.test(data.placeId) ||
      typeof data.generationId !== "string" || !/^[A-Za-z0-9_-]{1,100}$/.test(data.generationId) ||
      !Number.isSafeInteger(data.groupVersion) || typeof data.requestId !== "string" ||
      !/^[A-Za-z0-9_-]{16,100}$/.test(data.requestId) ||
      !(data.expectedSelectionId === null || (typeof data.expectedSelectionId === "string" && /^[A-Za-z0-9_-]{1,100}$/.test(data.expectedSelectionId)))) {
    throw new HttpsError("invalid-argument", "Invalid selection.");
  }
  const group = db.collection("groups").doc(data.groupId);
  const result = group.collection("recommendations").doc("current");
  const selection = group.collection("voting").doc("current");
  const selectionId = randomUUID();
  return db.runTransaction(async (tx) => {
    const [groupSnap, member, resultSnap, currentSnap] = await tx.getAll(group, group.collection("members").doc(uid), result, selection);
    const g = groupSnap.data();
    if (g?.status !== "open" || !member.exists || g.hostUid !== uid) throw new HttpsError("permission-denied", "Group is unavailable.");
    const rec = resultSnap.data();
    if (!Number.isSafeInteger(g.memberCount) || g.memberCount < 2 || g.readyCount !== g.memberCount || g.allReady !== true || g.version !== data.groupVersion || rec?.state !== "ready" ||
        rec.groupVersion !== g.version || rec.generationId !== data.generationId) {
      throw new HttpsError("failed-precondition", "Recommendations are unavailable or out of date.");
    }
    if (!Array.isArray(rec.mainPlaceIds) || !Array.isArray(rec.alternativePlaceIds) ||
        ![...rec.mainPlaceIds, ...rec.alternativePlaceIds].includes(data.placeId)) {
      throw new HttpsError("invalid-argument", "Restaurant is not in the current recommendations.");
    }
    const current = currentSnap.data();
    if (current?.source === "assistant") {
      const config = (await tx.get(db.collection("systemConfig").doc("groupAssistantSelection"))).data();
      const activationId = config?.activationId;
      const activeAssistant = config?.schemaVersion === 1 && config.enabled === true &&
        typeof activationId === "string" && /^[A-Za-z0-9_-]{16,100}$/.test(activationId) &&
        current.activationId === activationId && current.validationState === "valid" &&
        current.membershipRevision === (g.membershipRevision ?? 0) && ["voting", "confirmed"].includes(current.state);
      if (activeAssistant) {
        if (data.expectedSelectionId !== current.selectionId) throw new HttpsError("aborted", "Selection changed. Please refresh.");
        if (current.placeId === data.placeId) return {selectionId: current.selectionId, generationId: rec.generationId, groupVersion: g.version};
        if (current.state === "confirmed") throw new HttpsError("failed-precondition", "Reopen voting before changing the confirmed restaurant.");
      } else if (data.expectedSelectionId !== null) {
        throw new HttpsError("aborted", "Selection changed. Please refresh.");
      }
      if (activeAssistant) {
        const notice = await selectedNotice(db, tx, group, uid, selectionId, true);
        tx.set(selection, {selectionId, placeId: data.placeId, generationId: rec.generationId,
          groupVersion: g.version, state: "voting", votes: {}, selectedAt: FieldValue.serverTimestamp(),
          confirmedAt: null, votingRound: 0, requestId: data.requestId, expectedSelectionId: data.expectedSelectionId});
        commitGroupNotifications(tx, notice);
        return {selectionId, generationId: rec.generationId, groupVersion: g.version};
      }
    }
    const sameContext = current?.groupVersion === g.version && current?.generationId === rec.generationId;
    if (sameContext && current && current.requestId === data.requestId) {
      if (current.placeId !== data.placeId || current.expectedSelectionId !== data.expectedSelectionId) throw new HttpsError("already-exists", "Request ID was already used.");
      return {selectionId: current.selectionId, generationId: rec.generationId, groupVersion: g.version};
    }
    const expected = sameContext ? current?.selectionId ?? null : null;
    if (data.expectedSelectionId !== expected) throw new HttpsError("aborted", "Selection changed. Please refresh.");
    const notice = await selectedNotice(db, tx, group, uid, selectionId, expected !== null);
    tx.set(selection, {selectionId, placeId: data.placeId, generationId: rec.generationId,
      groupVersion: g.version, state: "voting", votes: {}, selectedAt: FieldValue.serverTimestamp(),
      confirmedAt: null, votingRound: 0, requestId: data.requestId, expectedSelectionId: data.expectedSelectionId});
    commitGroupNotifications(tx, notice);
    return {selectionId, generationId: rec.generationId, groupVersion: g.version};
  });
}

/** Apply an authenticated vote or confirm the current selection. */
export async function groupVoteOperation(db: Firestore, uid: string | null, input: unknown, assistantEnabled = false) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid voting request.");
  const data = input as Record<string, unknown>;
  if ((data.action !== "vote" && data.action !== "confirm" && data.action !== "reopen") || typeof data.groupId !== "string" ||
      !/^[A-Za-z0-9_-]{20}$/.test(data.groupId) || typeof data.selectionId !== "string" ||
      !/^[A-Za-z0-9_-]{1,100}$/.test(data.selectionId)) throw new HttpsError("invalid-argument", "Invalid voting request.");
  if (data.action === "vote" && ((data.vote !== "yes" && data.vote !== "no") ||
      !Number.isSafeInteger(data.expectedVoteRevision) || (data.expectedVoteRevision as number) < 0 ||
      typeof data.requestId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(data.requestId))) {
    throw new HttpsError("invalid-argument", "Invalid vote.");
  }
  const expectedRound = data.expectedVotingRound ?? 0;
  if (!Number.isSafeInteger(expectedRound) || (expectedRound as number) < 0 ||
      (data.action === "reopen" && (data.expectedVotingRound === undefined || typeof data.requestId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(data.requestId)))) {
    throw new HttpsError("invalid-argument", "Invalid voting round.");
  }
  const group = db.collection("groups").doc(data.groupId);
  const selection = group.collection("voting").doc("current");
  return db.runTransaction(async (tx) => {
    const [gSnap, memberSnap, recSnap, selectionSnap] = await tx.getAll(group, group.collection("members").doc(uid), group.collection("recommendations").doc("current"), selection);
    const g = gSnap.data();
    if (g?.status !== "open" || !memberSnap.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    const rec = recSnap.data();
    const current = selectionSnap.data();
    const activationId = current?.source === "assistant" && assistantEnabled ? await assistantFeatureEpoch(db, tx) : null;
    const assistantValid = assistantEnabled && current?.source === "assistant" && current.validationState === "valid" &&
      current.activationId === activationId && activationId !== null &&
      Number.isSafeInteger(g.membershipRevision ?? 0) && (g.membershipRevision ?? 0) >= 0 &&
      current.membershipRevision === (g.membershipRevision ?? 0) &&
      typeof current.placeId === "string" && /^[A-Za-z0-9_-]{5,300}$/.test(current.placeId);
    const groupValid = current && (current.source === undefined || current.source === "group_recommendation") && g.readyCount === g.memberCount && g.allReady === true &&
      rec?.state === "ready" && rec.groupVersion === g.version && current.groupVersion === g.version &&
      current.generationId === rec.generationId && Array.isArray(rec.mainPlaceIds) && Array.isArray(rec.alternativePlaceIds) &&
      [...rec.mainPlaceIds, ...rec.alternativePlaceIds].includes(current.placeId);
    if (!current || !Number.isSafeInteger(g.memberCount) || g.memberCount < 2 ||
        current.selectionId !== data.selectionId || (!assistantValid && !groupValid)) {
      throw new HttpsError("failed-precondition", "Selection is unavailable or out of date.");
    }
    const round = current.votingRound ?? 0;
    if (!Number.isSafeInteger(round) || round < 0) throw new HttpsError("failed-precondition", "Invalid voting round.");
    if (data.action === "reopen") {
      if (g.hostUid !== uid) throw new HttpsError("permission-denied", "Only the host can reopen voting.");
      if (current.state === "voting" && current.reopenRequestId === data.requestId && current.reopenFromRound === expectedRound && round === (expectedRound as number) + 1) {
        return {selectionId: current.selectionId, state: "voting", votingRound: round};
      }
      if (current.state !== "confirmed" || round !== expectedRound) throw new HttpsError("failed-precondition", "Voting round changed.");
      tx.update(selection, {state: "voting", confirmedAt: null, votingRound: round + 1, reopenRequestId: data.requestId, reopenFromRound: round});
      return {selectionId: current.selectionId, state: "voting", votingRound: round + 1};
    }
    if (round !== expectedRound) throw new HttpsError("aborted", "Voting round changed. Please refresh.");
    if (data.action === "vote") {
      if (current.state !== "voting") throw new HttpsError("failed-precondition", "Voting is closed.");
      const votes = {...(current.votes ?? {})};
      const revisions = {...(current.voteRevisions ?? {})};
      const requests = {...(current.voteRequests ?? {})};
      const revision = revisions[uid] ?? 0;
      if (requests[uid]?.id === data.requestId) {
        if (requests[uid].vote !== data.vote || requests[uid].expectedRevision !== data.expectedVoteRevision) throw new HttpsError("already-exists", "Request ID was already used.");
        return {selectionId: current.selectionId, voteRevision: revision};
      }
      if (data.expectedVoteRevision !== revision) throw new HttpsError("aborted", "Your vote changed. Please refresh.");
      const members = await tx.get(group.collection("members"));
      const everyoneVoted = (ballots: Record<string, unknown>) => members.docs.every((member) => ballots[member.id] === "yes" || ballots[member.id] === "no");
      const before = everyoneVoted(votes);
      votes[uid] = data.vote;
      // Only the vote that completes the round, never later vote changes.
      const allVoted = !before && members.size >= 2 && everyoneVoted(votes) ?
        await prepareGroupNotifications(db, tx, [g.hostUid], uid,
          {type: "all_voted", groupId: group.id, key: `${current.selectionId}_${round}`}, Date.now()) : noNotifications;
      revisions[uid] = revision + 1;
      requests[uid] = {id: data.requestId, vote: data.vote, expectedRevision: revision};
      tx.update(selection, {votes, voteRevisions: revisions, voteRequests: requests});
      commitGroupNotifications(tx, allVoted);
      return {selectionId: current.selectionId, voteRevision: revision + 1};
    }
    if (g.hostUid !== uid) throw new HttpsError("permission-denied", "Only the host can confirm.");
    if (current.state === "confirmed") return {selectionId: current.selectionId, state: "confirmed"};
    if (current.state !== "voting") throw new HttpsError("failed-precondition", "Voting is closed.");
    const members = await tx.get(group.collection("members"));
    if (members.size !== g.memberCount || (!assistantValid && members.docs.some((member) => member.data().ready !== true))) throw new HttpsError("failed-precondition", "Group membership or readiness changed.");
    const votes = current.votes ?? {};
    const values = members.docs.map((member) => votes[member.id]);
    if (values.some((value) => value !== "yes" && value !== "no") || values.filter((value) => value === "yes").length <= members.size / 2) {
      throw new HttpsError("failed-precondition", "All members must vote and a majority must approve.");
    }
    const confirmed = await prepareGroupNotifications(db, tx, members.docs.map((member) => member.id), uid,
      {type: "restaurant_confirmed", groupId: group.id, key: `${current.selectionId}_${round}`}, Date.now());
    tx.update(selection, {state: "confirmed", confirmedAt: FieldValue.serverTimestamp()});
    commitGroupNotifications(tx, confirmed);
    return {selectionId: current.selectionId, state: "confirmed"};
  });
}

/** Return only authorized current-selection status; stale contents remain private. */
export async function readGroupSelectionStatus(db: Firestore, uid: string | null, input: unknown, assistantEnabled = false) {
  if (!uid) throw new HttpsError("unauthenticated", "Please sign in.");
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new HttpsError("invalid-argument", "Invalid request.");
  const data = input as Record<string, unknown>;
  if (data.action !== "status" || typeof data.groupId !== "string" || !/^[A-Za-z0-9_-]{20}$/.test(data.groupId)) throw new HttpsError("invalid-argument", "Invalid request.");
  const group = db.collection("groups").doc(data.groupId);
  return db.runTransaction(async (tx) => {
    const [gSnap, member, recSnap, selectedSnap] = await tx.getAll(group, group.collection("members").doc(uid), group.collection("recommendations").doc("current"), group.collection("voting").doc("current"));
    const g = gSnap.data();
    if (g?.status !== "open" || !member.exists) throw new HttpsError("permission-denied", "Group is unavailable.");
    const rec = recSnap.data();
    const selected = selectedSnap.data();
    if (!selected) return {state: "none"};
    if (selected.source === "assistant") {
      if (!assistantEnabled) throw new HttpsError("unavailable", "Assistant group selection is unavailable.");
      const activationId = await assistantFeatureEpoch(db, tx);
      if (selected.activationId !== activationId) return {state: "stale"};
      const membershipValid = Number.isSafeInteger(g.memberCount) && g.memberCount >= 2 &&
        Number.isSafeInteger(g.membershipRevision ?? 0) && (g.membershipRevision ?? 0) >= 0 &&
        selected.membershipRevision === (g.membershipRevision ?? 0);
      if (membershipValid && selected.validationState === "pending" && typeof selected.selectionId === "string" && /^[A-Za-z0-9_-]{1,100}$/.test(selected.selectionId)) return {state: "pending", selectionId: selected.selectionId};
      if (!membershipValid || selected.validationState !== "valid" ||
          typeof selected.selectionId !== "string" || typeof selected.placeId !== "string" ||
          !/^[A-Za-z0-9_-]{5,300}$/.test(selected.placeId) || !["voting", "confirmed"].includes(selected.state)) return {state: "stale"};
      return {state: "valid", selection: {source: "assistant", selectionId: selected.selectionId, placeId: selected.placeId,
        state: selected.state, hasUnknownDietaryRequirements: selected.hasUnknownDietaryRequirements === true}};
    }
    if (g.allReady !== true || !Number.isSafeInteger(g.memberCount) || g.memberCount < 2 || g.readyCount !== g.memberCount ||
        rec?.state !== "ready" || rec.groupVersion !== g.version || selected.groupVersion !== g.version || selected.generationId !== rec.generationId ||
        !Array.isArray(rec.mainPlaceIds) || !Array.isArray(rec.alternativePlaceIds) ||
        ![...rec.mainPlaceIds, ...rec.alternativePlaceIds].includes(selected.placeId) ||
        typeof selected.selectionId !== "string" || (selected.state !== "voting" && selected.state !== "confirmed")) return {state: "stale"};
    return {state: "valid", selection: {selectionId: selected.selectionId, placeId: selected.placeId, generationId: selected.generationId, groupVersion: selected.groupVersion, state: selected.state}};
  });
}
