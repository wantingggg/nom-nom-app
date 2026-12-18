/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";
import {groupVoteOperation, selectGroupRestaurant} from "../src/group-dining/voting.js";
import {selectAssistantRestaurant} from "../src/group-dining/assistant-selection.js";
import {generateGroupRecommendations} from "../src/group-dining/recommendations.js";
import {commitGroupNotifications, inAppNotificationsEnabled, notificationId, notificationRetentionMs, prepareGroupNotifications} from "../src/notifications/events.js";
import {notificationOperation} from "../src/notifications/operations.js";

const projectId = "demo-nomnom-group-phase1";
const emulator = "127.0.0.1:18285";
const emulatorEnabled = process.env.FIRESTORE_EMULATOR_HOST !== undefined;
if (emulatorEnabled && (process.env.FIRESTORE_EMULATOR_HOST !== emulator || process.env.GCLOUD_PROJECT !== projectId)) {
  throw new Error("This test requires the isolated group emulator.");
}
const skip = !emulatorEnabled;
const db = new Firestore({projectId});
const now = Date.now();
const prefs = {cuisineIds: ["japanese"], budgetPerPerson: 40, preferredDistanceKm: 5, halalRequired: false};
process.env.IN_APP_NOTIFICATIONS_ENABLED = "true";

const inbox = (uid: string) => db.collection("users").doc(uid).collection("notifications");
async function notes(uid: string) {
  return (await inbox(uid).get()).docs.map((doc) => ({id: doc.id, ...doc.data()} as Record<string, unknown> & {id: string}));
}
const ofType = async (uid: string, type: string) => (await notes(uid)).filter((note) => note.type === type);

async function makeGroup(prefix: string, guests: string[]) {
  const hostUid = `${prefix}-host`;
  const created = await groupOperation(db, hostUid, "Host Person", {action: "create", name: "Secret Dinner", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  for (const guest of guests) await groupOperation(db, guest, "Guest Person", {action: "join", code}, now);
  return {id, ref, hostUid, code};
}
const ready = (uid: string, groupId: string) => groupOperation(db, uid, "Member", {action: "preferences", groupId, preferences: prefs}, now);
const place = (id: string) => ({id, displayName: {text: id}, location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types: ["restaurant"], businessStatus: "OPERATIONAL", rating: 4.5, userRatingCount: 100});
const placesTransport = {searchNearby: async () => ({places: [place("placeA"), place("placeB")]}), searchText: async () => ({places: []})};
let requestCounter = 0;
const requestId = () => `notify-request-${String(++requestCounter).padStart(6, "0")}`;

// ---- unit --------------------------------------------------------------------------

test("the flag is off unless exactly true", () => {
  assert.equal(inAppNotificationsEnabled({}), false);
  assert.equal(inAppNotificationsEnabled({IN_APP_NOTIFICATIONS_ENABLED: "TRUE"}), false);
  assert.equal(inAppNotificationsEnabled({IN_APP_NOTIFICATIONS_ENABLED: "1"}), false);
  assert.equal(inAppNotificationsEnabled({IN_APP_NOTIFICATIONS_ENABLED: "true"}), true);
});

test("notification IDs are deterministic per occurrence and validated", () => {
  const event = {type: "all_voted" as const, groupId: "abcdefghijklmnopqrst", key: "3f2a-uuid_0"};
  assert.equal(notificationId(event), "abcdefghijklmnopqrst_all_voted_3f2a-uuid_0");
  assert.equal(notificationId(event), notificationId({...event}));
  assert.notEqual(notificationId(event), notificationId({...event, key: "3f2a-uuid_1"}));
  assert.throws(() => notificationId({...event, key: "bad/key"}));
});

test("requests are validated before any read", async () => {
  await assert.rejects(notificationOperation(db, null, {action: "summary"}), {code: "unauthenticated"});
  for (const input of [null, [], "x", {action: "delete"}, {action: "list", filter: "read"}, {action: "list", filter: "all", cursor: "x"},
    {action: "markRead", ids: []}, {action: "markRead", ids: ["a/b"]}, {action: "markRead", ids: Array.from({length: 51}, (_, i) => `n${i}`)}]) {
    await assert.rejects(notificationOperation(db, "someone", input), {code: "invalid-argument"}, JSON.stringify(input));
  }
});

// ---- events ------------------------------------------------------------------------

test("member joined and left notify the host only, once, with application-owned fields only", {skip}, async () => {
  const group = await makeGroup("nt-join", ["nt-join-guest"]);
  await groupOperation(db, "nt-join-guest", "Guest Person", {action: "join", code: group.code}, now); // retry
  const joined = await ofType(group.hostUid, "member_joined");
  assert.equal(joined.length, 1);
  assert.deepEqual(await notes("nt-join-guest"), []);
  const note = joined[0];
  assert.deepEqual(Object.keys(note).sort(), ["createdAt", "expiresAt", "groupId", "id", "read", "readAt", "type"]);
  assert.equal(note.groupId, group.id);
  assert.equal(note.read, false);
  assert.equal((note.expiresAt as Timestamp).toMillis() - (note.createdAt as Timestamp).toMillis(), notificationRetentionMs);
  const stored = JSON.stringify(await notes(group.hostUid));
  for (const forbidden of ["Secret Dinner", "Guest Person", "nt-join-guest", "japanese", "place"]) assert.equal(stored.includes(forbidden), false, forbidden);
  await groupOperation(db, "nt-join-guest", "Guest", {action: "leave", groupId: group.id}, now);
  assert.equal((await ofType(group.hostUid, "member_left")).length, 1);
  assert.deepEqual(await notes("nt-join-guest"), []);
});

test("all ready notifies the host only on the transition, never the host's own final action", {skip}, async () => {
  const group = await makeGroup("nt-ready", ["nt-ready-guest"]);
  await ready(group.hostUid, group.id);
  assert.equal((await ofType(group.hostUid, "all_ready")).length, 0);
  await ready("nt-ready-guest", group.id);
  assert.equal((await ofType(group.hostUid, "all_ready")).length, 1);
  await ready("nt-ready-guest", group.id); // editing preferences while already ready
  assert.equal((await ofType(group.hostUid, "all_ready")).length, 1);
  await groupOperation(db, "nt-ready-guest", "Guest", {action: "unready", groupId: group.id}, now);
  await ready("nt-ready-guest", group.id); // a genuinely new transition
  assert.equal((await ofType(group.hostUid, "all_ready")).length, 2);
  assert.deepEqual(await notes("nt-ready-guest"), []);

  const hostLast = await makeGroup("nt-ready-last", ["nt-ready-last-guest"]);
  await ready("nt-ready-last-guest", hostLast.id);
  await ready(hostLast.hostUid, hostLast.id);
  assert.equal((await ofType(hostLast.hostUid, "all_ready")).length, 0);

  const leaving = await makeGroup("nt-ready-leave", ["nt-ready-leave-a", "nt-ready-leave-b"]);
  await ready(leaving.hostUid, leaving.id);
  await ready("nt-ready-leave-a", leaving.id);
  await groupOperation(db, "nt-ready-leave-b", "Guest", {action: "leave", groupId: leaving.id}, now);
  assert.equal((await ofType(leaving.hostUid, "member_left")).length, 1);
  assert.equal((await ofType(leaving.hostUid, "all_ready")).length, 1);
});

test("the host closing the group notifies every other member, not the host", {skip}, async () => {
  const group = await makeGroup("nt-close", ["nt-close-a", "nt-close-b"]);
  await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
  assert.equal((await ofType("nt-close-a", "group_closed")).length, 1);
  assert.equal((await ofType("nt-close-b", "group_closed")).length, 1);
  assert.equal((await ofType(group.hostUid, "group_closed")).length, 0);
});

test("recommendations, selection, all voted and confirmation reach the right members exactly once", {skip}, async () => {
  const group = await makeGroup("nt-flow", ["nt-flow-guest"]);
  await ready(group.hostUid, group.id);
  await ready("nt-flow-guest", group.id);
  const generated = await generateGroupRecommendations(db, group.id, group.hostUid, {placesTransport});
  assert.equal((await ofType("nt-flow-guest", "recommendations_ready")).length, 1);
  assert.equal((await ofType(group.hostUid, "recommendations_ready")).length, 0);

  const select = (placeId: string, expectedSelectionId: string | null, id = requestId()) => selectGroupRestaurant(db, group.hostUid,
    {action: "select", groupId: group.id, placeId, generationId: generated.generationId, groupVersion: generated.groupVersion, requestId: id, expectedSelectionId});
  const firstRequest = requestId();
  const first = await select("placeA", null, firstRequest);
  await select("placeA", null, firstRequest); // callable retry
  await assert.rejects(select("placeB", "wrong-selection"), {code: "aborted"}); // failed action
  let selected = await ofType("nt-flow-guest", "restaurant_selected");
  assert.equal(selected.length, 1);
  assert.equal(selected[0].replaced, false);
  assert.equal(selected[0].source, "group_recommendation");
  const second = await select("placeB", first.selectionId);
  selected = await ofType("nt-flow-guest", "restaurant_selected");
  assert.deepEqual(selected.map((note) => note.replaced).sort(), [false, true]);
  assert.equal((await ofType(group.hostUid, "restaurant_selected")).length, 0);

  const vote = (uid: string, value: "yes" | "no", expectedVoteRevision: number) => groupVoteOperation(db, uid,
    {action: "vote", groupId: group.id, selectionId: second.selectionId, vote: value, expectedVoteRevision, requestId: requestId()});
  await vote(group.hostUid, "yes", 0);
  assert.equal((await ofType(group.hostUid, "all_voted")).length, 0);
  await vote("nt-flow-guest", "no", 0);
  assert.equal((await ofType(group.hostUid, "all_voted")).length, 1);
  await vote("nt-flow-guest", "yes", 1); // a later change is not a new transition
  assert.equal((await ofType(group.hostUid, "all_voted")).length, 1);
  assert.equal((await ofType("nt-flow-guest", "all_voted")).length, 0);

  await groupVoteOperation(db, group.hostUid, {action: "confirm", groupId: group.id, selectionId: second.selectionId});
  await groupVoteOperation(db, group.hostUid, {action: "confirm", groupId: group.id, selectionId: second.selectionId}); // retry
  assert.equal((await ofType("nt-flow-guest", "restaurant_confirmed")).length, 1);
  assert.equal((await ofType(group.hostUid, "restaurant_confirmed")).length, 0);
  // Reopening keeps the votes, so a later vote change is not a new "all voted".
  await groupVoteOperation(db, group.hostUid, {action: "reopen", groupId: group.id, selectionId: second.selectionId, expectedVotingRound: 0, requestId: requestId()});
  await groupVoteOperation(db, "nt-flow-guest", {action: "vote", groupId: group.id, selectionId: second.selectionId, vote: "no", expectedVoteRevision: 2, expectedVotingRound: 1, requestId: requestId()});
  assert.equal((await ofType(group.hostUid, "all_voted")).length, 1);
  const stored = JSON.stringify(await notes("nt-flow-guest"));
  for (const forbidden of ["placeA", "placeB", "Secret Dinner", "matchPercent", "score", "\"yes\"", "\"no\""]) assert.equal(stored.includes(forbidden), false, forbidden);
});

test("the host casting the final vote is not notified", {skip}, async () => {
  const group = await makeGroup("nt-lastvote", ["nt-lastvote-guest"]);
  await ready(group.hostUid, group.id);
  await ready("nt-lastvote-guest", group.id);
  const generated = await generateGroupRecommendations(db, group.id, group.hostUid, {placesTransport});
  const chosen = await selectGroupRestaurant(db, group.hostUid, {action: "select", groupId: group.id, placeId: "placeA", generationId: generated.generationId, groupVersion: generated.groupVersion, requestId: requestId(), expectedSelectionId: null});
  for (const uid of ["nt-lastvote-guest", group.hostUid]) {
    await groupVoteOperation(db, uid, {action: "vote", groupId: group.id, selectionId: chosen.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: requestId()});
  }
  assert.equal((await ofType(group.hostUid, "all_voted")).length, 0);
});

test("an aborted generation writes no notification", {skip}, async () => {
  const group = await makeGroup("nt-abort", ["nt-abort-guest"]);
  await ready(group.hostUid, group.id);
  await ready("nt-abort-guest", group.id);
  const racing = {searchNearby: async () => {
    await groupOperation(db, "nt-abort-guest", "Guest", {action: "preferences", groupId: group.id, preferences: {...prefs, budgetPerPerson: 60}}, now);
    return {places: [place("placeA")]};
  }, searchText: async () => ({places: []})};
  await assert.rejects(generateGroupRecommendations(db, group.id, group.hostUid, {placesTransport: racing}), {code: "aborted"});
  assert.equal((await ofType("nt-abort-guest", "recommendations_ready")).length, 0);
});

test("an AI-suggested restaurant notifies members but not the host", {skip}, async () => {
  await db.collection("systemConfig").doc("groupAssistantSelection").set({schemaVersion: 1, enabled: true, activationId: "notify-activation-0001"});
  const group = db.collection("groups").doc();
  const uid = "nt-ai-host";
  await group.set({status: "open", hostUid: uid, version: 1, memberCount: 2, membershipRevision: 1, allReady: false});
  for (const member of [uid, "nt-ai-guest"]) await group.collection("members").doc(member).set({ready: false});
  await group.collection("privatePreferences").doc(uid).set(prefs);
  const ref = {kind: "recommendation_reference", version: 1, generationId: "generation-id", messageId: "message-id", mainPlaceIds: ["place-alpha"], alternativePlaceIds: []};
  await db.collection("users").doc(uid).collection("assistantSessions").doc("session-id").set({lastRecommendation: ref, expiresAt: Timestamp.fromMillis(Date.now() + 60000)});
  const input = {action: "selectAssistant", groupId: group.id, sessionId: "session-id", generationId: "generation-id", messageId: "message-id", placeId: "place-alpha", groupVersion: 1, expectedSelectionId: null, requestId: "nt-ai-request-000001"};
  const details = async (placeId: string) => ({placeId, name: "Cafe", address: null, latitude: 3, longitude: 101, types: [], rating: null, googleMapsUri: null, photos: [], halalStatus: "google_listed_halal" as const});
  await selectAssistantRestaurant(db, uid, input, details);
  await selectAssistantRestaurant(db, uid, input, details); // retry
  const selected = await ofType("nt-ai-guest", "restaurant_selected");
  assert.equal(selected.length, 1);
  assert.equal(selected[0].source, "assistant");
  assert.equal(selected[0].replaced, false);
  assert.deepEqual(await notes(uid), []);
});

test("with the flag off nothing is written", {skip}, async () => {
  process.env.IN_APP_NOTIFICATIONS_ENABLED = "false";
  try {
    const group = await makeGroup("nt-off", ["nt-off-guest"]);
    await ready(group.hostUid, group.id);
    await ready("nt-off-guest", group.id);
    assert.deepEqual(await notes(group.hostUid), []);
  } finally {
    process.env.IN_APP_NOTIFICATIONS_ENABLED = "true";
  }
});

test("a repeated event never duplicates or resets read status", {skip}, async () => {
  const event = {type: "member_joined" as const, groupId: "abcdefghijklmnopqrs1", key: "7"};
  const write = () => db.runTransaction(async (tx) => {
    const prepared = await prepareGroupNotifications(db, tx, ["nt-repeat"], "actor", event, Date.now(), true);
    commitGroupNotifications(tx, prepared);
    return prepared.writes.length;
  });
  assert.equal(await write(), 1);
  await notificationOperation(db, "nt-repeat", {action: "markRead", ids: [notificationId(event)]});
  assert.equal(await write(), 0);
  const stored = await notes("nt-repeat");
  assert.equal(stored.length, 1);
  assert.equal(stored[0].read, true);
});

// ---- notificationsV1 ---------------------------------------------------------------

async function seed(uid: string, count: number, from: number, groupId = "zzzzzzzzzzzzzzzzzzz1", read = false) {
  for (let start = 0; start < count; start += 400) {
    const batch = db.batch();
    for (let index = start; index < Math.min(count, start + 400); index++) {
      const createdAt = from - index * 1000;
      batch.set(inbox(uid).doc(`${groupId}_member_joined_${from}-${index}`), {type: "member_joined", groupId,
        createdAt: Timestamp.fromMillis(createdAt), expiresAt: Timestamp.fromMillis(createdAt + notificationRetentionMs), read, readAt: null});
    }
    await batch.commit();
  }
}

test("list, filters, pagination and unread count exclude expired and other users' notifications", {skip}, async () => {
  const uid = "nt-list";
  const call = (input: Record<string, unknown>) => notificationOperation(db, uid, input) as unknown as Promise<{items: Array<{id: string; createdAt: number; read: boolean}>; nextCursor: string | null}>;
  await seed(uid, 25, Date.now() - 1000);
  await seed(uid, 2, Date.now() - notificationRetentionMs - 60000); // expired, not yet removed by TTL
  await seed("nt-list-other", 3, Date.now());
  assert.deepEqual(await call({action: "summary"}), {unreadCount: 25});
  const first = await call({action: "list", filter: "all"});
  assert.equal(first.items.length, 20);
  assert.equal(typeof first.nextCursor, "string");
  const second = await call({action: "list", filter: "all", cursor: first.nextCursor});
  assert.equal(second.items.length, 5);
  assert.equal(second.nextCursor, null);
  const all = [...first.items, ...second.items];
  assert.equal(new Set(all.map((item) => item.id)).size, 25);
  assert.deepEqual(all.map((item) => item.createdAt), [...all.map((item) => item.createdAt)].sort((a, b) => b - a));
  assert.ok(all.every((item) => item.createdAt > Date.now() - notificationRetentionMs));

  assert.deepEqual(await call({action: "markRead", ids: all.slice(0, 3).map((item) => item.id)}), {updated: 3});
  assert.deepEqual(await call({action: "markRead", ids: all.slice(0, 3).map((item) => item.id)}), {updated: 0});
  const otherId = (await inbox("nt-list-other").limit(1).get()).docs[0].id;
  assert.deepEqual(await call({action: "markRead", ids: [otherId]}), {updated: 0});
  assert.equal((await inbox("nt-list-other").doc(otherId).get()).get("read"), false);
  assert.deepEqual(await call({action: "summary"}), {unreadCount: 22});
  const unread = await call({action: "list", filter: "unread"});
  const unread2 = await call({action: "list", filter: "unread", cursor: unread.nextCursor});
  assert.equal(unread.items.length + unread2.items.length, 22);
  assert.ok([...unread.items, ...unread2.items].every((item) => item.read === false));
});

test("mark all read works in bounded batches with continuation", {skip}, async () => {
  const uid = "nt-markall";
  await seed(uid, 520, Date.now() - 1000);
  await seed(uid, 1, Date.now() - notificationRetentionMs - 60000);
  const firstCall = await notificationOperation(db, uid, {action: "markAllRead"});
  assert.deepEqual(firstCall, {updated: 500, hasMore: true});
  assert.deepEqual(await notificationOperation(db, uid, {action: "markAllRead"}), {updated: 20, hasMore: false});
  assert.deepEqual(await notificationOperation(db, uid, {action: "summary"}), {unreadCount: 0});
});

test("group names and availability are shown only to current members", {skip}, async () => {
  const uid = "nt-names";
  // One active group per user: join the one that closes first, then the open one.
  const closing = await makeGroup("nt-names-closed", [uid]);
  await groupOperation(db, closing.hostUid, "Host", {action: "leave", groupId: closing.id}, now);
  const open = await makeGroup("nt-names-open", [uid]);
  const elsewhere = await makeGroup("nt-names-other", []);
  await inbox(uid).doc("manual-open").set({type: "all_ready", groupId: open.id, createdAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() + 1000000), read: false, readAt: null});
  await inbox(uid).doc("manual-other").set({type: "all_ready", groupId: elsewhere.id, createdAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() + 1000000), read: false, readAt: null});
  await inbox(uid).doc("manual-gone").set({type: "all_ready", groupId: "nonexistentgroup0001", createdAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() + 1000000), read: false, readAt: null});
  const items = ((await notificationOperation(db, uid, {action: "list", filter: "all"})) as unknown as {items: Array<Record<string, unknown>>}).items;
  const by = (groupId: string) => items.find((item) => item.groupId === groupId);
  assert.deepEqual([by(open.id)?.groupName, by(open.id)?.groupAvailable], ["Secret Dinner", true]);
  assert.deepEqual([by(closing.id)?.groupName, by(closing.id)?.groupAvailable], ["Secret Dinner", false]);
  assert.deepEqual([by(elsewhere.id)?.groupName, by(elsewhere.id)?.groupAvailable], [null, false]);
  assert.deepEqual([by("nonexistentgroup0001")?.groupName, by("nonexistentgroup0001")?.groupAvailable], [null, false]);
});

test("account deletion's recursive delete removes the user's notifications", {skip}, async () => {
  await seed("nt-delete", 3, Date.now());
  await db.collection("users").doc("nt-delete").set({displayName: "x"});
  await db.recursiveDelete(db.collection("users").doc("nt-delete"));
  assert.equal((await inbox("nt-delete").get()).size, 0);
});

// ---- rules -------------------------------------------------------------------------

function token(uid: string, project: string): string {
  const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  return `${encode({alg: "none", typ: "JWT"})}.${encode({iss: `https://securetoken.google.com/${project}`, aud: project, sub: uid, user_id: uid, iat: 1, exp: 4102444800, firebase: {sign_in_provider: "custom"}})}.`;
}

async function clientAccess(project: string, uid: string, id: string) {
  const base = `http://${emulator}/v1/projects/${project}/databases/(default)/documents`;
  const headers = {"Authorization": `Bearer ${token(uid, project)}`, "Content-Type": "application/json"};
  const body = JSON.stringify({fields: {read: {booleanValue: true}}});
  const path = `users/${uid}/notifications`;
  return {
    get: (await fetch(`${base}/${path}/${id}`, {headers})).status,
    list: (await fetch(`${base}/${path}`, {headers})).status,
    create: (await fetch(`${base}/${path}?documentId=client-made`, {method: "POST", headers, body})).status,
    update: (await fetch(`${base}/${path}/${id}?updateMask.fieldPaths=read`, {method: "PATCH", headers, body})).status,
    delete: (await fetch(`${base}/${path}/${id}`, {method: "DELETE", headers})).status,
    // Collection-group query across every user's notifications.
    collectionGroup: (await fetch(`${base}:runQuery`, {method: "POST", headers,
      body: JSON.stringify({structuredQuery: {from: [{collectionId: "notifications", allDescendants: true}]}})})).status,
  };
}

/** The banner listener's query, run as [uid] (or signed out) against [owner]'s notifications. */
async function ownQuery(owner: string, uid: string | null, limit: number | null) {
  const response = await fetch(`http://${emulator}/v1/projects/${projectId}/databases/(default)/documents/users/${owner}:runQuery`, {
    method: "POST",
    headers: {"Content-Type": "application/json", ...(uid === null ? {} : {Authorization: `Bearer ${token(uid, projectId)}`})},
    body: JSON.stringify({structuredQuery: {from: [{collectionId: "notifications"}],
      orderBy: [{field: {fieldPath: "createdAt"}, direction: "DESCENDING"}], ...(limit === null ? {} : {limit})}}),
  });
  const body = await response.json() as Array<{document?: {name: string}}>;
  return {status: response.status, names: response.ok ? body.flatMap((row) => row.document ? [row.document.name] : []) : []};
}

test("rules: a user can read only their own notifications, and write none", {skip}, async () => {
  await seed("nt-rules", 7, Date.now());
  await seed("nt-rules-other", 1, Date.now());
  const id = (await inbox("nt-rules").get()).docs[0].id;
  const before = (await inbox("nt-rules").get()).docs.map((doc) => doc.data());

  // Own: single documents and bounded queries. No unbounded list, write or collection group.
  assert.deepEqual(await clientAccess(projectId, "nt-rules", id),
    {get: 200, list: 403, create: 403, update: 403, delete: 403, collectionGroup: 403});
  const own = await ownQuery("nt-rules", "nt-rules", 5);
  assert.equal(own.status, 200);
  assert.equal(own.names.length, 5);
  assert.ok(own.names.every((name) => name.includes("/users/nt-rules/notifications/")));
  assert.equal((await ownQuery("nt-rules", "nt-rules", 20)).status, 200);
  assert.equal((await ownQuery("nt-rules", "nt-rules", 21)).status, 403);
  assert.equal((await ownQuery("nt-rules", "nt-rules", null)).status, 403);
  assert.equal((await ownQuery("nt-rules-empty", "nt-rules-empty", 5)).status, 200);

  // Another account, and no account: nothing at all.
  const url = `http://${emulator}/v1/projects/${projectId}/databases/(default)/documents/users/nt-rules/notifications`;
  const body = JSON.stringify({fields: {read: {booleanValue: true}}});
  for (const uid of ["nt-rules-other", null]) {
    const headers: Record<string, string> = {"Content-Type": "application/json", ...(uid === null ? {} : {Authorization: `Bearer ${token(uid, projectId)}`})};
    assert.equal((await ownQuery("nt-rules", uid, 5)).status, 403, `list as ${uid}`);
    assert.equal((await fetch(`${url}/${id}`, {headers})).status, 403, `get as ${uid}`);
    assert.equal((await fetch(`${url}?documentId=made`, {method: "POST", headers, body})).status, 403, `create as ${uid}`);
    assert.equal((await fetch(`${url}/${id}?updateMask.fieldPaths=read`, {method: "PATCH", headers, body})).status, 403, `update as ${uid}`);
    assert.equal((await fetch(`${url}/${id}`, {method: "DELETE", headers})).status, 403, `delete as ${uid}`);
  }
  assert.deepEqual((await inbox("nt-rules").get()).docs.map((doc) => doc.data()), before);
});

test("rules: the older local candidate still denies notifications", {skip}, async () => {
  const denied = {get: 403, list: 403, create: 403, update: 403, delete: 403, collectionGroup: 403};
  const candidateProject = "demo-nomnom-rules-notify";
  const content = readFileSync(join(process.cwd(), "..", "firestore.rules.candidate"), "utf8");
  const put = await fetch(`http://${emulator}/emulator/v1/projects/${candidateProject}:securityRules`, {method: "PUT",
    headers: {"Content-Type": "application/json"}, body: JSON.stringify({rules: {files: [{name: "firestore.rules", content}]}})});
  assert.equal(put.status, 200);
  const candidate = new Firestore({projectId: candidateProject});
  try {
    await candidate.doc("users/nt-rules/notifications/n1").set({type: "member_joined", read: false});
    assert.deepEqual(await clientAccess(candidateProject, "nt-rules", "n1"), denied, "firestore.rules.candidate");
  } finally {
    await candidate.recursiveDelete(candidate.collection("users"));
    await candidate.terminate();
  }
});
