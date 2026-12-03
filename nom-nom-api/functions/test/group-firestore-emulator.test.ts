/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";
import {groupVoteOperation, readGroupSelectionStatus, selectGroupRestaurant} from "../src/group-dining/voting.js";
import {cleanupClosedGroups} from "../src/group-dining/cleanup.js";
import {readMatchingSnapshot} from "../src/group-dining/matching-snapshot.js";
import {generateGroupRecommendations, readGroupRecommendationReferences, readGroupRecommendationCards, readGroupRecommendationStatus} from "../src/group-dining/recommendations.js";

const projectId = "demo-nomnom-group-phase1";
const host = "127.0.0.1:18285";
const emulatorEnabled = process.env.FIRESTORE_EMULATOR_HOST !== undefined;
if (emulatorEnabled && (process.env.FIRESTORE_EMULATOR_HOST !== host || process.env.GCLOUD_PROJECT !== projectId)) {
  throw new Error("This test requires the isolated group emulator.");
}
const db = new Firestore({projectId});
const now = Date.now();
const prefs = {cuisineIds: ["japanese"], budgetPerPerson: 40, preferredDistanceKm: 5, halalRequired: true};

test("selection enforces host, generation, idempotency and concurrent replacement", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "vhost", version: 7, allReady: true, memberCount: 2, readyCount: 2});
  await ref.collection("members").doc("vhost").set({ready: true});
  await ref.collection("members").doc("vguest").set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "generation1", groupVersion: 7, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const request = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "generation1", groupVersion: 7, expectedSelectionId: null, requestId: "request0000000001"};
  await assert.rejects(selectGroupRestaurant(db, null, request), (e: {code?: string}) => e.code === "unauthenticated");
  await assert.rejects(selectGroupRestaurant(db, "vguest", request), (e: {code?: string}) => e.code === "permission-denied");
  await assert.rejects(selectGroupRestaurant(db, "vhost", {...request, placeId: "other-place"}));
  await assert.rejects(selectGroupRestaurant(db, "vhost", {...request, generationId: "old"}));
  await assert.rejects(selectGroupRestaurant(db, "vhost", {...request, groupVersion: 6}));
  const first = await selectGroupRestaurant(db, "vhost", request);
  assert.equal((await selectGroupRestaurant(db, "vhost", request)).selectionId, first.selectionId);
  const voting = ref.collection("voting").doc("current");
  await voting.update({votes: {vhost: "yes"}, state: "confirmed"});
  const replace = {...request, placeId: "placeB", expectedSelectionId: first.selectionId};
  const outcomes = await Promise.allSettled([
    selectGroupRestaurant(db, "vhost", {...replace, requestId: "request0000000002"}),
    selectGroupRestaurant(db, "vhost", {...replace, requestId: "request0000000003"}),
  ]);
  assert.equal(outcomes.filter((x) => x.status === "fulfilled").length, 1);
  assert.deepEqual((await voting.get()).get("votes"), {});
  assert.notEqual((await voting.get()).get("selectionId"), first.selectionId);
  await ref.update({version: 8, allReady: false});
  await assert.rejects(selectGroupRestaurant(db, "vhost", request));
  await ref.update({version: 7, allReady: true, memberCount: 1});
  await assert.rejects(selectGroupRestaurant(db, "vhost", request));
  await ref.update({status: "closed", memberCount: 2});
  await assert.rejects(selectGroupRestaurant(db, "vhost", request));
});

test("active membership serializes concurrent creates and detects legacy conflicts", {skip: !emulatorEnabled}, async () => {
  const request = {action: "create", name: "Concurrency", location: {latitude: 3, longitude: 101, label: "Area"}};
  const attempts = await Promise.allSettled([
    groupOperation(db, "single-user", "Member", request, now),
    groupOperation(db, "single-user", "Member", request, now),
  ]);
  assert.equal(attempts.filter((result) => result.status === "fulfilled").length, 1);
  const active = await groupOperation(db, "single-user", "Member", {action: "active"}, now);
  assert.equal(typeof active.groupId, "string");
  const other = db.collection("groups").doc();
  await other.set({status: "open"});
  await other.collection("members").doc("single-user").set({name: "Legacy"});
  await assert.rejects(groupOperation(db, "single-user", "Member", {action: "active"}, now),
    (error: unknown) => (error as {code: string}).code === "failed-precondition");
  assert.equal((await other.collection("members").doc("single-user").get()).exists, true);
  await other.update({status: "closed"});
  await groupOperation(db, "single-user", "Member", {action: "leave", groupId: active.groupId}, now);
  assert.equal((await groupOperation(db, "single-user", "Member", {action: "active"}, now)).groupId, null);
});

test("concurrent join and create for one account cannot both succeed", {skip: !emulatorEnabled}, async () => {
  const request = {action: "create", name: "Race", location: {latitude: 3, longitude: 101, label: "Area"}};
  const host = await groupOperation(db, "race-host", "Host", request, now);
  const room = await db.collection("groups").doc(host.groupId as string).get();
  const attempts = await Promise.allSettled([
    groupOperation(db, "race-user", "Member", request, now),
    groupOperation(db, "race-user", "Member", {action: "join", code: room.data()?.code}, now),
  ]);
  assert.equal(attempts.filter((result) => result.status === "fulfilled").length, 1);
  assert.equal(typeof (await groupOperation(db, "race-user", "Member", {action: "active"}, now)).groupId, "string");
});

test("concurrent joins to different rooms permit only one membership", {skip: !emulatorEnabled}, async () => {
  const request = {action: "create", name: "Join race", location: {latitude: 3, longitude: 101, label: "Area"}};
  const first = await groupOperation(db, "join-race-host-a", "Host", request, now);
  const second = await groupOperation(db, "join-race-host-b", "Host", request, now);
  const refs = [first, second].map((room) => db.collection("groups").doc(room.groupId as string));
  const codes = await Promise.all(refs.map(async (ref) => (await ref.get()).get("code")));
  const attempts = await Promise.allSettled(codes.map((code) => groupOperation(db, "join-race-user", "Guest", {action: "join", code}, now)));
  assert.equal(attempts.filter((result) => result.status === "fulfilled").length, 1);
  const members = await Promise.all(refs.map((ref) => ref.collection("members").doc("join-race-user").get()));
  assert.equal(members.filter((member) => member.exists).length, 1);
});

test("paused cutover blocks create and join without blocking leave or later retry", {skip: !emulatorEnabled}, async () => {
  const request = {action: "create", name: "Cutover", location: {latitude: 3, longitude: 101, label: "Area"}};
  const group = await groupOperation(db, "cutover-host", "Host", request, now);
  const ref = db.collection("groups").doc(group.groupId as string);
  const code = (await ref.get()).get("code");
  await assert.rejects(groupOperation(db, "cutover-guest", "Guest", {action: "join", code}, now, undefined, false, false));
  await assert.rejects(groupOperation(db, "cutover-other", "Host", request, now, undefined, false, false));
  assert.equal((await ref.collection("members").doc("cutover-guest").get()).exists, false);
  await groupOperation(db, "cutover-host", "Host", {action: "leave", groupId: ref.id}, now, undefined, false, false);
  assert.equal((await ref.get()).get("status"), "closed");
  const retry = await groupOperation(db, "cutover-other", "Host", request, now, undefined, false, true);
  assert.equal(typeof retry.groupId, "string");
});

test("multiple members receive identical committed order and exact place associations", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "order-host", "Host", {action: "create", name: "Order", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "order-guest", "Guest", {action: "join", code}, now);
  for (const uid of ["order-host", "order-guest"]) await groupOperation(db, uid, "Member", {action: "preferences", groupId: id, preferences: prefs}, now);
  const place = (id: string, rating: number) => ({id, displayName: {text: id}, location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types: ["restaurant", "halal_restaurant"], businessStatus: "OPERATIONAL", rating, userRatingCount: 100});
  const placesTransport = {searchNearby: async () => ({places: [place("placeA", 3), place("placeB", 4), place("placeC", 5)]}), searchText: async () => ({places: []})};
  const generated = await generateGroupRecommendations(db, id, "order-host", {placesTransport});
  const expected = [...generated.mainResults, ...generated.alternatives].map((item) => item.restaurant.placeId);
  assert.equal(expected.length, 3);
  const details = async (placeId: string) => ({placeId: placeId === expected[1] ? "mismatch" : placeId, name: `Current ${placeId}`, address: null, latitude: 3, longitude: 101, types: [], rating: null, googleMapsUri: null, photos: [], halalStatus: "halal_unknown" as const});
  const first = await readGroupRecommendationCards(db, id, "order-host", details);
  const second = await readGroupRecommendationCards(db, id, "order-guest", details);
  const cards = [...first.mainResults, ...first.alternatives];
  assert.deepEqual(first, second);
  assert.deepEqual(cards.map((card) => card.placeId), expected);
  assert.equal(cards[1].detailsStatus, "unavailable");
  assert.equal(cards[1].details, null);
  assert.equal(cards[0].details?.placeId, expected[0]);
  assert.ok(cards.every((card) => card.matchPercent === null && card.historicalRank === null));
});

test("matching rejects in-flight group changes and never weakens halal", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "stale-host", "Host", {action: "create", name: "Dinner", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const code = (await db.collection("groups").doc(id).get()).get("code");
  await groupOperation(db, "stale-guest", "Guest", {action: "join", code}, now);
  await groupOperation(db, "stale-guest", "Guest", {action: "preferences", groupId: id, preferences: prefs}, now);
  await groupOperation(db, "stale-host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  let started!: () => void;
  let release!: () => void;
  const entered = new Promise<void>((resolve) => {
    started = resolve;
  });
  const proceed = new Promise<void>((resolve) => {
    release = resolve;
  });
  const placesTransport = {
    searchNearby: async () => {
      started(); await proceed; return {places: []};
    },
    searchText: async () => ({places: []}),
  };
  const pending = generateGroupRecommendations(db, id, "stale-host", {placesTransport});
  await entered;
  await assert.rejects(generateGroupRecommendations(db, id, "stale-host", {placesTransport}),
    (e: {code?: string}) => e.code === "resource-exhausted");
  await groupOperation(db, "stale-host", "Host", {action: "unready", groupId: id}, now);
  release();
  await assert.rejects(pending, (e: {code?: string}) => e.code === "aborted");
  await assert.rejects(readGroupRecommendationReferences(db, id, "stale-host"));
  await groupOperation(db, "stale-host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  const empty = await generateGroupRecommendations(db, id, "stale-host", {placesTransport: {
    searchNearby: async () => ({places: [{id: "unknown", displayName: {text: "Unknown"}, location: {latitude: 3, longitude: 101}, types: ["restaurant"], primaryType: "restaurant", businessStatus: "OPERATIONAL"}]}),
    searchText: async () => ({places: []}),
  }});
  assert.equal(empty.status, "no_eligible_candidates");
  assert.equal(empty.mainResults.length + empty.alternatives.length, 0);
});

test("group recommendations enforce halal, authorization and stale results", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "rank-host", "Host", {action: "create", name: "Dinner", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "rank-guest", "Guest", {action: "join", code}, now);
  await groupOperation(db, "rank-host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  await groupOperation(db, "rank-guest", "Guest", {action: "preferences", groupId: id, preferences: {...prefs, halalRequired: false}}, now);
  const place = (id: string, types: string[]) => ({id, displayName: {text: id}, location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types, businessStatus: "OPERATIONAL", rating: 4.5, userRatingCount: 10});
  const placesTransport = {searchNearby: async () => ({places: [place("halal", ["restaurant", "halal_restaurant"]), place("unknown", ["restaurant"])]}), searchText: async () => ({places: []})};
  await assert.rejects(generateGroupRecommendations(db, id, "rank-guest", {placesTransport}), (e: {code?: string}) => e.code === "permission-denied");
  const response = await generateGroupRecommendations(db, id, "rank-host", {placesTransport});
  const items = [...response.mainResults, ...response.alternatives];
  assert.deepEqual(items.map((item) => item.restaurant.placeId), ["halal"]);
  assert.equal(items[0].halalStatus, "google_listed_halal");
  assert.ok(items[0].explanations.some((item) => item.code === "google_listed_halal"));
  const stored = (await ref.collection("recommendations").doc("current").get()).data();
  assert.equal(response.generationId, stored?.generationId);
  assert.equal(response.groupVersion, stored?.groupVersion);
  assert.deepEqual(stored?.mainPlaceIds.concat(stored.alternativePlaceIds), ["halal"]);
  assert.equal(JSON.stringify(stored).includes("displayName"), false);
  await assert.rejects(readGroupRecommendationReferences(db, id, "outsider"), (e: {code?: string}) => e.code === "permission-denied");
  assert.equal((await readGroupRecommendationReferences(db, id, "rank-guest")).status, response.status);
  const details = async (placeId: string) => ({placeId, name: "Fresh name", address: null, latitude: 3, longitude: 101, types: ["halal_restaurant"], rating: 4, googleMapsUri: null, photos: [], halalStatus: "google_listed_halal" as const});
  const hostCards = await readGroupRecommendationCards(db, id, "rank-host", details);
  const guestCards = await readGroupRecommendationCards(db, id, "rank-guest", details);
  assert.deepEqual(hostCards, guestCards);
  assert.equal(hostCards.mainResults.concat(hostCards.alternatives)[0].placeId, "halal");
  assert.equal(hostCards.mainResults.concat(hostCards.alternatives)[0].matchPercent, null);
  assert.equal(hostCards.mainResults.concat(hostCards.alternatives)[0].details?.halalStatus, "google_listed_halal");
  const missing = await readGroupRecommendationCards(db, id, "rank-guest", async () => null);
  assert.equal(missing.mainResults.concat(missing.alternatives)[0].detailsStatus, "unavailable");
  await assert.rejects(readGroupRecommendationCards(db, id, "outsider", details), (e: {code?: string}) => e.code === "permission-denied");
  let entered!: () => void;
  let release!: () => void;
  const started = new Promise<void>((resolve) => {
    entered = resolve;
  });
  const proceed = new Promise<void>((resolve) => {
    release = resolve;
  });
  const inFlight = readGroupRecommendationCards(db, id, "rank-guest", async (placeId) => {
    entered();
    await proceed;
    return details(placeId);
  });
  await started;
  await groupOperation(db, "rank-guest", "Guest", {action: "unready", groupId: id}, now);
  release();
  await assert.rejects(inFlight, (e: {code?: string}) => e.code === "failed-precondition");
  await assert.rejects(readGroupRecommendationReferences(db, id, "rank-host"), (e: {code?: string}) => e.code === "failed-precondition");
  await groupOperation(db, "rank-guest", "Guest", {action: "leave", groupId: id}, now);
  await assert.rejects(readGroupRecommendationReferences(db, id, "rank-guest"), (e: {code?: string}) => e.code === "permission-denied");
});

test("matching snapshot requires the host and every current member ready", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "snapshot-host", "Host", {action: "create", name: "Dinner", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const code = (await db.collection("groups").doc(id).get()).get("code");
  await groupOperation(db, "snapshot-guest", "Guest", {action: "join", code}, now);
  await groupOperation(db, "snapshot-host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  await assert.rejects(readMatchingSnapshot(db, id, "snapshot-host"), (error: {code?: string}) => error.code === "failed-precondition");
  await assert.rejects(readMatchingSnapshot(db, id, "snapshot-guest"), (error: {code?: string}) => error.code === "permission-denied");
  await groupOperation(db, "snapshot-guest", "Guest", {action: "preferences", groupId: id, preferences: {...prefs, budgetPerPerson: 60, halalRequired: false}}, now);
  const result = await readMatchingSnapshot(db, id, "snapshot-host");
  assert.equal(result.preferences.budgetMedianMyr, 50);
  assert.equal(result.preferences.halalRequired, true);
  assert.equal(result.version, (await db.collection("groups").doc(id).get()).get("version"));
});

test("transactions enforce membership, readiness, concurrency, closure and expiry", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "host", "Host", {action: "create", name: "Dinner", location: {latitude: 3, longitude: 101, label: "Sunway"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code") as string;
  assert.match(code, /^[A-F0-9]{32}$/);
  await assert.rejects(groupOperation(db, "outsider", "Other", {action: "preferences", groupId: id, preferences: prefs}, now));
  await assert.rejects(groupOperation(db, "outsider", "Other", {action: "join", code: "F".repeat(32)}, now));
  await groupOperation(db, "host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  assert.equal((await ref.get()).get("allReady"), true);
  await Promise.all(Array.from({length: 5}, (_, i) => groupOperation(db, `member${i}`, `Member ${i}`, {action: "join", code}, now)));
  await groupOperation(db, "member0", "Member 0", {action: "join", code}, now);
  let group = await ref.get();
  assert.equal(group.get("memberCount"), 6);
  assert.equal(group.get("readyCount"), 1);
  assert.equal(group.get("allReady"), false);
  await assert.rejects(groupOperation(db, "member0", "Member 0", {action: "matchingEligibility", groupId: id}, now));
  await groupOperation(db, "member0", "Member 0", {action: "preferences", groupId: id, uid: "member1", preferences: prefs}, now);
  assert.equal((await ref.collection("members").doc("member1").get()).get("ready"), false);
  await Promise.all(Array.from({length: 5}, (_, i) => groupOperation(db, `member${i}`, `Member ${i}`, {action: "preferences", groupId: id, preferences: prefs}, now)));
  await Promise.all(Array.from({length: 3}, () => groupOperation(db, "member0", "Member 0", {action: "preferences", groupId: id, preferences: prefs}, now)));
  group = await ref.get();
  assert.equal(group.get("readyCount"), 6);
  assert.equal(group.get("allReady"), true);
  assert.equal((await groupOperation(db, "host", "Host", {action: "matchingEligibility", groupId: id}, now)).allReady, true);
  await groupOperation(db, "member1", "Member 1", {action: "unready", groupId: id}, now);
  assert.equal((await ref.get()).get("allReady"), false);
  await groupOperation(db, "member1", "Member 1", {action: "leave", groupId: id}, now);
  group = await ref.get();
  assert.equal(group.get("memberCount"), 5);
  assert.equal(group.get("readyCount"), 5);
  assert.equal(group.get("allReady"), true);
  await Promise.all(["member2", "member3"].map((uid) =>
    groupOperation(db, uid, uid, {action: "leave", groupId: id}, now)));
  group = await ref.get();
  assert.equal(group.get("memberCount"), 3);
  assert.equal(group.get("readyCount"), 3);
  assert.equal(group.get("allReady"), true);
  assert.equal((await db.collection("users").doc("member0").get()).exists, false);
  await groupOperation(db, "host", "Host", {action: "leave", groupId: id}, now);
  assert.equal((await ref.get()).get("status"), "closed");
  assert.equal((await ref.get()).get("allReady"), false);
  assert.equal((await db.collection("groupInvitations").doc(code).get()).exists, false);
  await assert.rejects(groupOperation(db, "new", "New", {action: "join", code}, now));
  const expired = await groupOperation(db, "host2", "Host", {action: "create", name: "Old", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const expiredRef = db.collection("groups").doc(expired.groupId as string);
  const expiredCode = (await expiredRef.get()).get("code") as string;
  assert.notEqual(expiredCode, code);
  await Promise.all(Array.from({length: 2}, () => groupOperation(db, "duplicate", "Member", {action: "join", code: expiredCode}, now)));
  assert.equal((await expiredRef.get()).get("memberCount"), 2);
  await groupOperation(db, "other", "Other", {action: "join", code: expiredCode}, now + 10 * 86400000);
  await cleanupClosedGroups(db, now + 10 * 86400000);
  assert.equal((await expiredRef.get()).exists, true);
});

test("six digit generation retries collisions and preserves zeroes", {skip: !emulatorEnabled}, async () => {
  const create = {action: "create", name: "Codes", location: {latitude: 3, longitude: 101, label: "Area"}};
  const first = await groupOperation(db, "zero-host", "Host", create, now, () => "038215", true);
  assert.equal((await db.collection("groups").doc(first.groupId as string).get()).get("code"), "038215");
  const values = ["038215", "000123"];
  const second = await groupOperation(db, "collision-host", "Host", create, now, () => values.shift() ?? "", true);
  assert.equal((await db.collection("groups").doc(second.groupId as string).get()).get("code"), "000123");
  await groupOperation(db, "zero-guest", "Guest", {action: "join", code: "038215"}, now);
});

test("join attempts are limited before lookup and old codes remain usable", {skip: !emulatorEnabled}, async () => {
  const group = await groupOperation(db, "legacy-host", "Host", {action: "create", name: "Legacy", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const ref = db.collection("groups").doc(group.groupId as string);
  const old = "ABCDEF0123456789ABCDEF0123456789";
  const oldCode = (await ref.get()).get("code");
  await db.collection("groupInvitations").doc(oldCode).delete();
  await ref.update({code: old});
  await db.collection("groupInvitations").doc(old).set({groupId: ref.id});
  await groupOperation(db, "legacy-guest", "Guest", {action: "join", code: old}, now);
  for (let i = 0; i < 5; i++) await assert.rejects(groupOperation(db, "guesser", "Guest", {action: "join", code: `00000${i}`}, now), (e: unknown) => (e as {code: string}).code === "not-found");
  await assert.rejects(groupOperation(db, "guesser", "Guest", {action: "join", code: old}, now), (e: unknown) => (e as {code: string}).code === "resource-exhausted");
  await groupOperation(db, "guesser", "Guest", {action: "join", code: old}, now + 15 * 60 * 1000);
});

test("malformed invitation attempts receive a generic response", {skip: !emulatorEnabled}, async () => {
  for (const code of ["", "NOM-123", "../other", "A".repeat(33)]) {
    await assert.rejects(groupOperation(db, "malformed-user", "Member", {action: "join", code}, now), (e: unknown) => (e as {code: string}).code === "not-found");
  }
});

test("global limit blocks attempts across accounts", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groupJoinLimits").doc("global");
  await ref.set({bucket: Math.floor(now / (15 * 60 * 1000)), count: 100});
  await assert.rejects(groupOperation(db, "new-account", "Member", {action: "join", code: "000000"}, now), (e: unknown) => (e as {code: string}).code === "resource-exhausted");
  await ref.delete();
});

test("concurrent join attempts cannot exceed a user budget", {skip: !emulatorEnabled}, async () => {
  const results = await Promise.allSettled(Array.from({length: 8}, (_, i) =>
    groupOperation(db, "concurrent-guesser", "Guest", {action: "join", code: `70000${i}`}, now)));
  const lookupAttempts = results.filter((result) => result.status === "rejected" && result.reason.code === "not-found").length;
  assert.ok(lookupAttempts <= 5);
  assert.ok(results.every((result) => result.status === "rejected"));
});

test("cleanup removes expired rate records without deleting refreshed ones", {skip: !emulatorEnabled}, async () => {
  const collection = db.collection("groupJoinLimits");
  await collection.doc("old-test").set({expiresAt: Timestamp.fromMillis(now - 1), count: 1});
  await collection.doc("fresh-test").set({expiresAt: Timestamp.fromMillis(now + 100000), count: 1});
  await cleanupClosedGroups(db, now);
  assert.equal((await collection.doc("old-test").get()).exists, false);
  assert.equal((await collection.doc("fresh-test").get()).exists, true);
});

function token(uid: string): string {
  const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  return `${encode({alg: "none", typ: "JWT"})}.${encode({iss: `https://securetoken.google.com/${projectId}`, aud: projectId, sub: uid, user_id: uid, iat: 1, exp: 4102444800, firebase: {sign_in_provider: "custom"}})}.`;
}

test("rules permit only members to read group data and reject direct writes", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "rules-host", "Host", {action: "create", name: "Rules", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "rules-guest", "Guest", {action: "join", code}, now);
  await groupOperation(db, "rules-guest", "Guest", {action: "preferences", groupId: id, preferences: prefs}, now);
  const base = `http://${host}/v1/projects/${projectId}/databases/(default)/documents`;
  const request = (path: string, uid?: string, method = "GET") => fetch(`${base}/${path}`, {
    method, headers: {...(uid ? {Authorization: `Bearer ${token(uid)}`} : {}), "Content-Type": "application/json"},
    ...(method === "PATCH" ? {body: JSON.stringify({fields: {readyCount: {integerValue: "99"}}})} : {}),
  });
  assert.equal((await request(`groups/${id}`, "rules-host")).status, 200);
  assert.equal((await request(`groups/${id}`, "outsider")).status, 403);
  assert.equal((await request(`groups/${id}`)).status, 403);
  assert.equal((await request(`groups/${id}`, "rules-host", "PATCH")).status, 403);
  assert.equal((await request(`groups/${id}/members/rules-host`, "rules-host", "PATCH")).status, 403);
  assert.equal((await request(`groups/${id}/recommendations/current`, "rules-host", "PATCH")).status, 403);
  assert.equal((await request(`groups/${id}/recommendations/current`, "rules-guest", "PATCH")).status, 403);
  assert.equal((await request(`groups/${id}/recommendations/current`, "outsider", "PATCH")).status, 403);
  assert.equal((await request(`groups/${id}/members`, "rules-host")).status, 200);
  assert.equal((await request(`groups/${id}/members`, "outsider")).status, 403);
  assert.equal((await request("groups", "rules-host")).status, 403);
  assert.equal((await request(`groups/${id}/privatePreferences/rules-guest`, "rules-guest")).status, 200);
  assert.equal((await request(`groups/${id}/privatePreferences/rules-guest`, "rules-host")).status, 403);
  assert.equal((await request(`groups/${id}/privatePreferences/rules-guest`, "outsider")).status, 403);
  assert.equal((await request(`groups/${id}/privatePreferences`, "rules-guest")).status, 403);
  assert.equal((await ref.collection("members").doc("rules-guest").get()).get("preferences"), undefined);
  assert.equal((await request(`groupInvitations/${code}`, "rules-host")).status, 403);
  assert.equal((await request(`groupInvitations/${code}`, "rules-host", "PATCH")).status, 403);
  assert.equal((await request("groupJoinLimits/global", "rules-host")).status, 403);
  assert.equal((await request("groupJoinLimits/global", "rules-host", "PATCH")).status, 403);
  assert.equal((await request("groupActiveMemberships/rules-host", "rules-host")).status, 403);
  assert.equal((await request("groupActiveMemberships/rules-host", "rules-host", "PATCH")).status, 403);
  assert.equal((await request("users/rules-host", "outsider")).status, 403);
  await groupOperation(db, "rules-host", "Host", {action: "preferences", groupId: id, preferences: prefs}, now);
  const version = (await ref.get()).get("version");
  assert.equal((await request(`groups/${id}/voting/current`, "rules-host")).status, 404);
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "rules-generation", groupVersion: version, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
  await selectGroupRestaurant(db, "rules-host", {action: "select", groupId: id, generationId: "rules-generation", groupVersion: version, placeId: "placeA", expectedSelectionId: null, requestId: "rules-request-00001"});
  const votingPath = `groups/${id}/voting/current`;
  assert.equal((await request(votingPath, "rules-host")).status, 200);
  assert.equal((await request(votingPath, "rules-guest")).status, 200);
  assert.equal((await request(votingPath, "outsider")).status, 403);
  assert.equal((await request(votingPath)).status, 403);
  assert.equal((await request(votingPath, "rules-host", "PATCH")).status, 403);
  assert.equal((await request(votingPath, "rules-guest", "PATCH")).status, 403);
  await ref.collection("recommendations").doc("current").update({generationId: "new-generation"});
  assert.equal((await request(votingPath, "rules-host")).status, 403);
  await ref.collection("recommendations").doc("current").update({generationId: "rules-generation"});
  await groupOperation(db, "rules-guest", "Guest", {action: "leave", groupId: id}, now);
  assert.equal((await request(votingPath, "rules-guest")).status, 403);
  assert.equal((await request(votingPath, "rules-host")).status, 403);
});

test("cleanup keeps active groups and removes closed group descendants after seven days", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "cleanup-host", "Host", {action: "create", name: "Cleanup", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const ref = db.collection("groups").doc(created.groupId as string);
  const code = (await ref.get()).get("code") as string;
  await groupOperation(db, "cleanup-host", "Host", {action: "preferences", groupId: ref.id, preferences: prefs}, now);
  await ref.collection("members").doc("cleanup-host").collection("nested").doc("child").set({value: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", mainPlaceIds: ["place1"]});
  await ref.collection("recommendations").doc("current").collection("nested").doc("child").set({value: true});
  await cleanupClosedGroups(db, now + 10 * 86400000);
  assert.equal((await ref.get()).exists, true);
  await groupOperation(db, "cleanup-host", "Host", {action: "leave", groupId: ref.id}, now);
  await db.collection("groupInvitations").doc(code).set({groupId: ref.id});
  assert.equal((await ref.get()).get("closedAt").toMillis(), now);
  await assert.rejects(groupOperation(db, "cleanup-host", "Host", {action: "preferences", groupId: ref.id, preferences: prefs}, now));
  await cleanupClosedGroups(db, now + 7 * 86400000 - 1);
  assert.equal((await ref.get()).exists, true);
  // Simulate a previous run stopping after claiming the group.
  await ref.update({status: "deleting"});
  await cleanupClosedGroups(db, now + 7 * 86400000);
  assert.equal((await ref.get()).exists, false);
  assert.equal((await db.collection("groupInvitations").doc(code).get()).exists, false);
  assert.equal((await ref.collection("privatePreferences").get()).empty, true);
  assert.equal((await ref.collection("members").doc("cleanup-host").collection("nested").get()).empty, true);
  assert.equal((await ref.collection("recommendations").doc("current").get()).exists, false);
  assert.equal((await ref.collection("recommendations").doc("current").collection("nested").get()).empty, true);
  await cleanupClosedGroups(db, now + 8 * 86400000);
});

test("cleanup resumes after a forced partial deletion failure", {skip: !emulatorEnabled}, async () => {
  const past = now - 20 * 86400000;
  const request = {action: "create", name: "Retry", location: {latitude: 3, longitude: 101, label: "Area"}};
  const closed = await groupOperation(db, "retry-host", "Host", request, past);
  const active = await groupOperation(db, "retry-active", "Active", request, past);
  const ref = db.collection("groups").doc(closed.groupId as string);
  const activeRef = db.collection("groups").doc(active.groupId as string);
  const code = (await ref.get()).get("code") as string;
  await groupOperation(db, "retry-host", "Host", {action: "preferences", groupId: ref.id, preferences: prefs}, past);
  await ref.collection("members").doc("retry-host").collection("nested").doc("child").set({test: true});
  await groupOperation(db, "retry-host", "Host", {action: "leave", groupId: ref.id}, past);
  await db.collection("groupInvitations").doc(code).set({groupId: ref.id});
  let deleted = 0;
  await assert.rejects(cleanupClosedGroups(db, now, async (collection) => {
    await db.recursiveDelete(collection);
    deleted++;
    throw new Error("simulated interruption");
  }), /simulated interruption/);
  assert.equal(deleted, 1);
  assert.equal((await ref.get()).get("status"), "deleting");
  assert.equal((await activeRef.get()).get("status"), "open");
  await assert.rejects(groupOperation(db, "retry-host", "Host", {action: "preferences", groupId: ref.id, preferences: prefs}, now));
  await assert.rejects(groupOperation(db, "retry-new", "New", {action: "join", code}, now));
  await cleanupClosedGroups(db, now);
  assert.equal((await ref.get()).exists, false);
  assert.equal((await ref.collection("members").get()).empty, true);
  assert.equal((await ref.collection("privatePreferences").get()).empty, true);
  assert.equal((await ref.collection("members").doc("retry-host").collection("nested").get()).empty, true);
  assert.equal((await db.collection("groupInvitations").doc(code).get()).exists, false);
  await cleanupClosedGroups(db, now);
  assert.equal((await activeRef.get()).get("status"), "open");
});

test("group capacity admits twenty members and rejects the next", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "capacity-host", "Host", {action: "create", name: "Capacity", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const ref = db.collection("groups").doc(created.groupId as string);
  const code = (await ref.get()).get("code") as string;
  for (let i = 0; i < 19; i++) await groupOperation(db, `capacity-${i}`, "Member", {action: "join", code}, now);
  assert.equal((await ref.get()).get("memberCount"), 20);
  await assert.rejects(groupOperation(db, "capacity-overflow", "Member", {action: "join", code}, now));
  await groupOperation(db, "capacity-0", "Member", {action: "join", code}, now);
  assert.equal((await ref.get()).get("memberCount"), 20);
});

test("score snapshots preserve associations, privacy, invalidation and closure", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "score-host", "Host", {action: "create", name: "Scores", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "score-guest", "Guest", {action: "join", code}, now);
  for (const uid of ["score-host", "score-guest"]) await groupOperation(db, uid, "Member", {action: "preferences", groupId: id, preferences: prefs}, now);
  const place = (id: string, rating: number) => ({id, displayName: {text: id}, location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types: ["restaurant", "halal_restaurant"], businessStatus: "OPERATIONAL", rating, userRatingCount: 100});
  const transport = {searchNearby: async () => ({places: [place("scoreA", 3), place("scoreB", 5)]}), searchText: async () => ({places: []})};
  const generated = await generateGroupRecommendations(db, id, "score-host", {placesTransport: transport}, true);
  const items = [...generated.mainResults, ...generated.alternatives];
  const stored = (await ref.collection("recommendations").doc("current").get()).data();
  assert.deepEqual(stored?.scores, items.map((item, index) => ({placeId: item.restaurant.placeId, rank: index + 1, score: item.relativeCloseness})));
  assert.ok(stored?.createdAt instanceof Timestamp);
  assert.equal(JSON.stringify(stored).includes("displayName"), false);
  assert.equal(JSON.stringify(stored).includes("rating"), false);
  const details = async () => null;
  const host = await readGroupRecommendationCards(db, id, "score-host", details, true);
  const member = await readGroupRecommendationCards(db, id, "score-guest", details, true);
  assert.deepEqual(host, member);
  assert.ok(host.generatedAt);
  assert.deepEqual([...host.mainResults, ...host.alternatives].map((item) => item.matchPercent), items.map((item) => item.relativeCloseness === null ? null : Math.round(item.relativeCloseness * 100)));
  assert.ok([...host.mainResults, ...host.alternatives].every((item) => item.detailsStatus === "unavailable"));
  const disabled = await readGroupRecommendationCards(db, id, "score-guest", details, false);
  assert.ok([...disabled.mainResults, ...disabled.alternatives].every((item) => item.matchPercent === null));
  await assert.rejects(readGroupRecommendationCards(db, id, "score-outsider", details, true));
  await assert.rejects(generateGroupRecommendations(db, id, "score-host", {placesTransport: {
    searchNearby: async () => {
      throw new Error("synthetic failure");
    },
    searchText: async () => {
      throw new Error("synthetic failure");
    },
  }}, true));
  assert.equal((await ref.collection("recommendations").doc("current").get()).get("generationId"), generated.generationId);
  const again = await generateGroupRecommendations(db, id, "score-host", {placesTransport: transport}, true);
  assert.notEqual(again.generationId, generated.generationId);
  assert.equal((await ref.collection("recommendations").doc("current").get()).get("generationId"), again.generationId);
  await groupOperation(db, "score-guest", "Guest", {action: "preferences", groupId: id, preferences: prefs}, now);
  assert.deepEqual(await readGroupRecommendationStatus(db, id, "score-host"), {state: "stale", reason: "preferences"});
  await assert.rejects(readGroupRecommendationCards(db, id, "score-host", details, true));
  await generateGroupRecommendations(db, id, "score-host", {placesTransport: transport}, true);
  await groupOperation(db, "score-guest", "Guest", {action: "leave", groupId: id}, now);
  assert.deepEqual(await readGroupRecommendationStatus(db, id, "score-host"), {state: "stale", reason: "membership"});
  assert.equal((await ref.get()).get("status"), "open");
  await assert.rejects(readMatchingSnapshot(db, id, "score-host"), (e: {code?: string}) => e.code === "failed-precondition");
  await assert.rejects(generateGroupRecommendations(db, id, "score-host", {placesTransport: transport}, true), (e: {code?: string}) => e.code === "failed-precondition");
  await assert.rejects(readGroupRecommendationCards(db, id, "score-guest", details, true));
  await assert.rejects(readGroupRecommendationCards(db, id, "score-host", details, true));
  await groupOperation(db, "score-new-guest", "Guest", {action: "join", code}, now);
  await groupOperation(db, "score-new-guest", "Guest", {action: "preferences", groupId: id, preferences: prefs}, now);
  const restored = await generateGroupRecommendations(db, id, "score-host", {placesTransport: transport}, true);
  assert.equal(typeof restored.generationId, "string");
  assert.deepEqual(await readGroupRecommendationStatus(db, id, "score-new-guest"), {state: "ready"});
  await groupOperation(db, "score-host", "Host", {action: "leave", groupId: id}, now);
  assert.equal((await ref.collection("recommendations").doc("current").get()).exists, false);
});

test("selection lifecycle rejects stale contexts and recovers after group changes", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "life-host", "Host", {action: "create", name: "Lifecycle", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "life-member", "Member", {action: "join", code}, now);
  const voting = ref.collection("voting").doc("current");
  const rec = ref.collection("recommendations").doc("current");
  assert.deepEqual(await readGroupSelectionStatus(db, "life-host", {action: "status", groupId: id}), {state: "none"});
  await assert.rejects(readGroupSelectionStatus(db, "outsider", {action: "status", groupId: id}));
  await assert.rejects(readGroupSelectionStatus(db, null, {action: "status", groupId: id}));
  const url = `http://${host}/v1/projects/${projectId}/databases/(default)/documents/groups/${id}/voting/current`;
  const read = (uid: string) => fetch(url, {headers: {Authorization: `Bearer ${token(uid)}`}});
  let count = 0;
  const ready = async (uids: string[]) => {
    for (const uid of uids) await groupOperation(db, uid, "Member", {action: "preferences", groupId: id, preferences: prefs}, now);
    const version = (await ref.get()).get("version");
    const generationId = `generation${++count}`;
    await rec.set({state: "ready", generationId, groupVersion: version, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
    const req = {action: "select", groupId: id, placeId: "placeA", generationId, groupVersion: version, expectedSelectionId: null, requestId: `lifecycle-request-${String(count).padStart(4, "0")}`};
    await selectGroupRestaurant(db, "life-host", req);
    const status = await readGroupSelectionStatus(db, "life-member", {action: "status", groupId: id});
    assert.equal(status.state, "valid");
    assert.equal((await read("life-host")).status, 200);
    return req;
  };
  const stale = async (req: Record<string, unknown>) => {
    assert.equal((await voting.get()).exists, true);
    assert.equal((await read("life-host")).status, 403);
    assert.deepEqual(await readGroupSelectionStatus(db, "life-host", {action: "status", groupId: id}), {state: "stale"});
    await assert.rejects(selectGroupRestaurant(db, "life-host", req));
  };
  let req = await ready(["life-host", "life-member"]);
  await groupOperation(db, "life-third", "Third", {action: "join", code}, now);
  await stale(req);
  req = await ready(["life-host", "life-member", "life-third"]);
  await groupOperation(db, "life-third", "Third", {action: "leave", groupId: id}, now);
  assert.equal((await read("life-third")).status, 403);
  await stale(req);
  req = await ready(["life-host", "life-member"]);
  await groupOperation(db, "life-member", "Member", {action: "preferences", groupId: id, preferences: {...prefs, budgetPerPerson: 50}}, now);
  await stale(req);
  req = await ready(["life-host", "life-member"]);
  await groupOperation(db, "life-member", "Member", {action: "unready", groupId: id}, now);
  await stale(req);
  req = await ready(["life-host", "life-member"]);
  await rec.update({generationId: "new-generation"});
  await stale(req);
  req = await ready(["life-host", "life-member"]);
  await groupOperation(db, "life-member", "Member", {action: "leave", groupId: id}, now);
  await stale(req);
  await groupOperation(db, "life-host", "Host", {action: "leave", groupId: id}, now);
  assert.equal((await read("life-host")).status, 403);
  assert.equal((await voting.get()).exists, false);
  await voting.set({selectionId: "orphan"});
  await cleanupClosedGroups(db, now + 8 * 86400000);
  assert.equal((await voting.get()).exists, false);
});

test("selection retries and races preserve a consistent current document", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "race-vhost", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  await ref.collection("members").doc("race-vhost").set({ready: true});
  await ref.collection("members").doc("race-vguest").set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "generation1", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const req = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "generation1", groupVersion: 1, expectedSelectionId: null, requestId: "race-request-00001"};
  await assert.rejects(selectGroupRestaurant(db, "outsider", req), (e: {code?: string}) => e.code === "permission-denied");
  const initial = await Promise.allSettled([selectGroupRestaurant(db, "race-vhost", req), selectGroupRestaurant(db, "race-vhost", {...req, requestId: "race-request-00002"})]);
  assert.equal(initial.filter((x) => x.status === "fulfilled").length, 1);
  const doc = ref.collection("voting").doc("current");
  const current = (await doc.get()).data();
  assert.ok(current);
  const winner = {...req, requestId: current.requestId};
  await doc.update({votes: {"race-vhost": "yes"}, state: "confirmed"});
  assert.equal((await selectGroupRestaurant(db, "race-vhost", winner)).selectionId, current.selectionId);
  assert.equal((await doc.get()).get("state"), "confirmed");
  await assert.rejects(selectGroupRestaurant(db, "race-vhost", {...winner, placeId: "placeB"}), (e: {code?: string}) => e.code === "already-exists");
  await assert.rejects(selectGroupRestaurant(db, "race-vhost", {...winner, expectedSelectionId: current.selectionId}), (e: {code?: string}) => e.code === "already-exists");
  const replacement = await selectGroupRestaurant(db, "race-vhost", {...req, placeId: "placeB", expectedSelectionId: current.selectionId, requestId: "race-request-00003"});
  const before = (await doc.get()).data();
  await assert.rejects(selectGroupRestaurant(db, "race-vhost", winner));
  await assert.rejects(selectGroupRestaurant(db, "race-vhost", {...req, expectedSelectionId: "outdated", requestId: "race-request-00004"}));
  await assert.rejects(selectGroupRestaurant(db, "race-vguest", {...req, expectedSelectionId: replacement.selectionId}));
  assert.deepEqual((await doc.get()).data(), before);
});

test("concurrent group version change cannot leave a selection actionable", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "version-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  await ref.collection("members").doc("version-host").set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "generation1", groupVersion: 1, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
  const req = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "generation1", groupVersion: 1, expectedSelectionId: null, requestId: "version-request-0001"};
  const attempts = await Promise.allSettled([selectGroupRestaurant(db, "version-host", req), ref.update({version: 2, allReady: false})]);
  assert.equal(attempts[1].status, "fulfilled");
  await assert.rejects(selectGroupRestaurant(db, "version-host", req));
  const selected = (await ref.collection("voting").doc("current").get()).data();
  if (selected) assert.notEqual(selected.groupVersion, (await ref.get()).get("version"));
  const url = `http://${host}/v1/projects/${projectId}/databases/(default)/documents/groups/${ref.id}/voting/current`;
  if (selected) assert.equal((await fetch(url, {headers: {Authorization: `Bearer ${token("version-host")}`}})).status, 403);
});

test("votes are authenticated, revision protected and confirmed by strict current-member majority", {skip: !emulatorEnabled}, async () => {
  const group = db.collection("groups").doc();
  await group.set({status: "open", hostUid: "vote-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["vote-host", "vote-member"]) await group.collection("members").doc(uid).set({ready: true});
  await group.collection("recommendations").doc("current").set({state: "ready", generationId: "generation", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const sel = await selectGroupRestaurant(db, "vote-host", {action: "select", groupId: group.id, placeId: "placeA", generationId: "generation", groupVersion: 1, expectedSelectionId: null, requestId: "select-request-0001"});
  const vote = (value: string, revision: number, requestId: string) => ({action: "vote", groupId: group.id, selectionId: sel.selectionId, vote: value, expectedVoteRevision: revision, requestId});
  const confirm = {action: "confirm", groupId: group.id, selectionId: sel.selectionId};
  await assert.rejects(groupVoteOperation(db, null, vote("yes", 0, "vote-request-0001")));
  await assert.rejects(groupVoteOperation(db, "outsider", vote("yes", 0, "vote-request-0001")));
  await assert.rejects(groupVoteOperation(db, "vote-member", vote("maybe", 0, "vote-request-0001")));
  await assert.rejects(groupVoteOperation(db, "vote-host", confirm));
  const first = vote("yes", 0, "vote-request-0001");
  const results = await Promise.all([groupVoteOperation(db, "vote-host", first), groupVoteOperation(db, "vote-member", vote("no", 0, "vote-request-0002"))]);
  assert.equal(results.length, 2);
  assert.equal((await groupVoteOperation(db, "vote-host", first)).voteRevision, 1);
  await assert.rejects(groupVoteOperation(db, "vote-host", confirm));
  await assert.rejects(groupVoteOperation(db, "vote-member", confirm));
  const changes = await Promise.allSettled([groupVoteOperation(db, "vote-member", vote("yes", 1, "vote-request-0003")), groupVoteOperation(db, "vote-member", vote("no", 1, "vote-request-0004"))]);
  assert.equal(changes.filter((x) => x.status === "fulfilled").length, 1);
  const current = (await group.collection("voting").doc("current").get()).data();
  if (current?.votes["vote-member"] !== "yes") await groupVoteOperation(db, "vote-member", vote("yes", 2, "vote-request-0005"));
  await assert.rejects(groupVoteOperation(db, "vote-member", vote("no", 1, "vote-request-late1")));
  assert.equal((await groupVoteOperation(db, "vote-host", confirm)).state, "confirmed");
  assert.equal((await groupVoteOperation(db, "vote-host", confirm)).state, "confirmed");
  await assert.rejects(groupVoteOperation(db, "vote-host", vote("no", 1, "vote-request-0006")));
  const replacement = await selectGroupRestaurant(db, "vote-host", {action: "select", groupId: group.id, placeId: "placeB", generationId: "generation", groupVersion: 1, expectedSelectionId: sel.selectionId, requestId: "select-request-0002"});
  assert.notEqual(replacement.selectionId, sel.selectionId);
  assert.deepEqual((await group.collection("voting").doc("current").get()).get("votes"), {});
  await assert.rejects(groupVoteOperation(db, "vote-host", confirm));
  await group.update({version: 2, allReady: false});
  await assert.rejects(groupVoteOperation(db, "vote-host", {...confirm, selectionId: replacement.selectionId}));
});

test("three and four member voting requires all votes and strict majority", {skip: !emulatorEnabled}, async () => {
  for (const size of [3, 4]) {
    const ref = db.collection("groups").doc();
    await ref.set({status: "open", hostUid: "m0", version: 1, allReady: true, memberCount: size, readyCount: size});
    for (let i = 0; i < size; i++) await ref.collection("members").doc(`m${i}`).set({ready: true});
    await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
    const sel = await selectGroupRestaurant(db, "m0", {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: `selection-${size}-request`});
    const confirm = {action: "confirm", groupId: ref.id, selectionId: sel.selectionId};
    for (let i = 0; i < size; i++) {
      await groupVoteOperation(db, `m${i}`, {action: "vote", groupId: ref.id, selectionId: sel.selectionId, vote: i < 2 ? "yes" : "no", expectedVoteRevision: 0, requestId: `member-${i}-request-id`});
    }
    if (size === 4) {
      await assert.rejects(groupVoteOperation(db, "m0", confirm));
      await groupVoteOperation(db, "m2", {action: "vote", groupId: ref.id, selectionId: sel.selectionId, vote: "yes", expectedVoteRevision: 1, requestId: "change-member-request"});
    }
    assert.equal((await groupVoteOperation(db, "m0", confirm)).state, "confirmed");
  }
});

test("confirmation racing replacement cannot confirm the replacement", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "rhost", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["rhost", "rmember"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const base = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: "race-confirm-select1"};
  const selection = await selectGroupRestaurant(db, "rhost", base);
  for (const uid of ["rhost", "rmember"]) await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: selection.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `request-for-${uid}-001`});
  const results = await Promise.allSettled([
    groupVoteOperation(db, "rhost", {action: "confirm", groupId: ref.id, selectionId: selection.selectionId}),
    selectGroupRestaurant(db, "rhost", {...base, placeId: "placeB", expectedSelectionId: selection.selectionId, requestId: "race-confirm-select2"}),
  ]);
  assert.equal(results[1].status, "fulfilled");
  const current = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(current?.placeId, "placeB");
  assert.equal(current?.state, "voting");
  assert.deepEqual(current?.votes, {});
});

for (const mutation of ["join", "leave", "preferences", "unready"] as const) {
  for (const action of ["select", "vote", "confirm"] as const) {
    test(`actual ${mutation} racing ${action} never leaves a current invalid decision`, {skip: !emulatorEnabled}, async () => {
      const prefix = `f-${mutation}-${action}`;
      const hostUid = `${prefix}-host`;
      const guestUid = `${prefix}-guest`;
      const thirdUid = `${prefix}-third`;
      const created = await groupOperation(db, hostUid, "Host", {action: "create", name: "Race", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
      const ref = db.collection("groups").doc(created.groupId as string);
      const code = (await ref.get()).get("code");
      await groupOperation(db, guestUid, "Guest", {action: "join", code}, now);
      for (const uid of [hostUid, guestUid]) await groupOperation(db, uid, "Member", {action: "preferences", groupId: ref.id, preferences: prefs}, now);
      const version = (await ref.get()).get("version");
      await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "race-generation", groupVersion: version, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
      const initial = await selectGroupRestaurant(db, hostUid, {action: "select", groupId: ref.id, generationId: "race-generation", groupVersion: version, placeId: "placeA", expectedSelectionId: null, requestId: "initial-request-00001"});
      if (action === "confirm") {
        for (const [uid, suffix] of [[hostUid, "host"], [guestUid, "guest"]]) {
          await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: initial.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `vote-request-${suffix}-001`});
        }
      }
      const target = action === "select" ? () => selectGroupRestaurant(db, hostUid, {action: "select", groupId: ref.id, generationId: "race-generation", groupVersion: version, placeId: "placeB", expectedSelectionId: initial.selectionId, requestId: "replacement-request-01"}) : action === "vote" ? () => groupVoteOperation(db, guestUid, {action: "vote", groupId: ref.id, selectionId: initial.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: "race-vote-request-001"}) : () => groupVoteOperation(db, hostUid, {action: "confirm", groupId: ref.id, selectionId: initial.selectionId});
      const update = mutation === "join" ? () => groupOperation(db, thirdUid, "Third", {action: "join", code}, now) : mutation === "leave" ? () => groupOperation(db, guestUid, "Guest", {action: "leave", groupId: ref.id}, now) : mutation === "preferences" ? () => groupOperation(db, guestUid, "Guest", {action: "preferences", groupId: ref.id, preferences: {...prefs, budgetPerPerson: 55}}, now) : () => groupOperation(db, guestUid, "Guest", {action: "unready", groupId: ref.id}, now);
      const results = await Promise.allSettled([target(), update()]);
      assert.equal(results[1].status, "fulfilled");
      assert.notEqual((await ref.get()).get("version"), version);
      assert.deepEqual(await readGroupSelectionStatus(db, hostUid, {action: "status", groupId: ref.id}), {state: "stale"});
      await assert.rejects(groupVoteOperation(db, hostUid, {action: "confirm", groupId: ref.id, selectionId: initial.selectionId}));
      const url = `http://${host}/v1/projects/${projectId}/databases/(default)/documents/groups/${ref.id}/voting/current`;
      assert.equal((await fetch(url, {headers: {Authorization: `Bearer ${token(hostUid)}`}})).status, 403);
    });
  }
}

test("vote racing confirmation and replacement cannot produce a false confirmation or carry votes", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "race-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["race-host", "race-member"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "race-gen", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const base = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "race-gen", groupVersion: 1, expectedSelectionId: null, requestId: "select-race-request-01"};
  const selected = await selectGroupRestaurant(db, "race-host", base);
  for (const uid of ["race-host", "race-member"]) await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `initial-vote-${uid}-01`});
  await Promise.allSettled([
    groupVoteOperation(db, "race-host", {action: "confirm", groupId: ref.id, selectionId: selected.selectionId}),
    groupVoteOperation(db, "race-member", {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "no", expectedVoteRevision: 1, requestId: "change-vote-request-01"}),
  ]);
  let stored = (await ref.collection("voting").doc("current").get()).data();
  if (stored?.state === "confirmed") assert.equal(stored.votes["race-member"], "yes");
  else assert.equal(stored?.votes["race-member"], "no");
  await Promise.allSettled([
    selectGroupRestaurant(db, "race-host", {...base, placeId: "placeB", expectedSelectionId: selected.selectionId, requestId: "replacement-request-01"}),
    groupVoteOperation(db, "race-member", {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "yes", expectedVoteRevision: 2, requestId: "late-vote-request-001"}),
  ]);
  stored = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(stored?.placeId, "placeB");
  assert.deepEqual(stored?.votes, {});
  await assert.rejects(groupVoteOperation(db, "race-host", {action: "confirm", groupId: ref.id, selectionId: selected.selectionId}));
});

test("actual regeneration invalidates confirmed selection and allows a fresh selection", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "regen-host", "Host", {action: "create", name: "Regenerate", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const ref = db.collection("groups").doc(created.groupId as string);
  const code = (await ref.get()).get("code");
  await groupOperation(db, "regen-member", "Member", {action: "join", code}, now);
  for (const uid of ["regen-host", "regen-member"]) await groupOperation(db, uid, "Member", {action: "preferences", groupId: ref.id, preferences: prefs}, now);
  const placesTransport = {searchNearby: async () => ({places: [{id: "placeA", displayName: {text: "Cafe"}, location: {latitude: 3, longitude: 101}, types: ["restaurant", "halal_restaurant"], primaryType: "restaurant", businessStatus: "OPERATIONAL", rating: 4, userRatingCount: 10}]}), searchText: async () => ({places: []})};
  const first = await generateGroupRecommendations(db, ref.id, "regen-host", {placesTransport});
  const select = await selectGroupRestaurant(db, "regen-host", {action: "select", groupId: ref.id, placeId: "placeA", generationId: first.generationId, groupVersion: first.groupVersion, expectedSelectionId: null, requestId: "regen-selection-request1"});
  for (const uid of ["regen-host", "regen-member"]) await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: select.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `regen-vote-${uid}-001`});
  await groupVoteOperation(db, "regen-host", {action: "confirm", groupId: ref.id, selectionId: select.selectionId});
  const second = await generateGroupRecommendations(db, ref.id, "regen-host", {placesTransport});
  assert.notEqual(first.generationId, second.generationId);
  assert.deepEqual(await readGroupSelectionStatus(db, "regen-host", {action: "status", groupId: ref.id}), {state: "stale"});
  await assert.rejects(groupVoteOperation(db, "regen-host", {action: "confirm", groupId: ref.id, selectionId: select.selectionId}));
  const next = await selectGroupRestaurant(db, "regen-host", {action: "select", groupId: ref.id, placeId: "placeA", generationId: second.generationId, groupVersion: second.groupVersion, expectedSelectionId: null, requestId: "regen-selection-request2"});
  assert.notEqual(next.selectionId, select.selectionId);
  assert.deepEqual((await ref.collection("voting").doc("current").get()).get("votes"), {});
});

test("vote identity is authenticated and cannot be redirected by payload", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "identity-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["identity-host", "identity-guest"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
  const selection = await selectGroupRestaurant(db, "identity-host", {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: "identity-selection-001"});
  await groupVoteOperation(db, "identity-host", {action: "vote", groupId: ref.id, selectionId: selection.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: "identity-vote-request1", uid: "identity-guest"});
  assert.deepEqual((await ref.collection("voting").doc("current").get()).get("votes"), {"identity-host": "yes"});
});

test("reopening preserves votes, fences previous rounds and permits reconfirmation", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "reopen-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["reopen-host", "reopen-guest"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const sel = await selectGroupRestaurant(db, "reopen-host", {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: "reopen-select-request1"});
  const vote = (value: string, revision: number, round: number, requestId: string) => ({action: "vote", groupId: ref.id, selectionId: sel.selectionId, vote: value, expectedVoteRevision: revision, expectedVotingRound: round, requestId});
  for (const uid of ["reopen-host", "reopen-guest"]) await groupVoteOperation(db, uid, vote("yes", 0, 0, `reopen-initial-${uid}`));
  await groupVoteOperation(db, "reopen-host", {action: "confirm", groupId: ref.id, selectionId: sel.selectionId, expectedVotingRound: 0});
  const reopen = {action: "reopen", groupId: ref.id, selectionId: sel.selectionId, expectedVotingRound: 0, requestId: "reopen-action-request1"};
  await assert.rejects(groupVoteOperation(db, null, reopen));
  await assert.rejects(groupVoteOperation(db, "reopen-guest", reopen), (e: {code?: string}) => e.code === "permission-denied");
  await assert.rejects(groupVoteOperation(db, "outsider", reopen));
  const result = await groupVoteOperation(db, "reopen-host", reopen);
  assert.equal(result.votingRound, 1);
  assert.equal((await groupVoteOperation(db, "reopen-host", reopen)).votingRound, 1);
  let current = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(current?.state, "voting"); assert.equal(current?.confirmedAt, null);
  assert.deepEqual(current?.votes, {"reopen-host": "yes", "reopen-guest": "yes"});
  await assert.rejects(groupVoteOperation(db, "reopen-guest", vote("no", 1, 0, "stale-vote-request01")));
  await assert.rejects(groupVoteOperation(db, "reopen-host", {action: "confirm", groupId: ref.id, selectionId: sel.selectionId, expectedVotingRound: 0}));
  await groupVoteOperation(db, "reopen-guest", vote("no", 1, 1, "new-vote-request001"));
  await assert.rejects(groupVoteOperation(db, "reopen-host", {action: "confirm", groupId: ref.id, selectionId: sel.selectionId, expectedVotingRound: 1}));
  await groupVoteOperation(db, "reopen-guest", vote("yes", 2, 1, "new-vote-request002"));
  await groupVoteOperation(db, "reopen-host", {action: "confirm", groupId: ref.id, selectionId: sel.selectionId, expectedVotingRound: 1});
  await assert.rejects(groupVoteOperation(db, "reopen-host", reopen));
  current = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(current?.state, "confirmed");
});

test("concurrent reopen and replacement cannot apply old round operations to new selection", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "round-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["round-host", "round-guest"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA", "placeB"], alternativePlaceIds: []});
  const base = {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: "round-selection-00001"};
  const selected = await selectGroupRestaurant(db, "round-host", base);
  for (const uid of ["round-host", "round-guest"]) await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `round-vote-${uid}-0001`});
  await groupVoteOperation(db, "round-host", {action: "confirm", groupId: ref.id, selectionId: selected.selectionId});
  const reopen = {action: "reopen", groupId: ref.id, selectionId: selected.selectionId, expectedVotingRound: 0, requestId: "round-reopen-request01"};
  const replacement = {...base, placeId: "placeB", expectedSelectionId: selected.selectionId, requestId: "round-replacement-0001"};
  const results = await Promise.allSettled([groupVoteOperation(db, "round-host", reopen), selectGroupRestaurant(db, "round-host", replacement), groupVoteOperation(db, "round-guest", {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "no", expectedVoteRevision: 1, requestId: "late-old-round-vote01"})]);
  assert.equal(results[1].status, "fulfilled");
  const current = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(current?.placeId, "placeB"); assert.equal(current?.votingRound, 0); assert.deepEqual(current?.votes, {});
  await assert.rejects(groupVoteOperation(db, "round-host", reopen));
  await assert.rejects(groupVoteOperation(db, "round-host", {action: "confirm", groupId: ref.id, selectionId: selected.selectionId, expectedVotingRound: 0}));
});

test("concurrent reopen and old confirmation cannot reconfirm the new round", {skip: !emulatorEnabled}, async () => {
  const ref = db.collection("groups").doc();
  await ref.set({status: "open", hostUid: "confirm-host", version: 1, allReady: true, memberCount: 2, readyCount: 2});
  for (const uid of ["confirm-host", "confirm-guest"]) await ref.collection("members").doc(uid).set({ready: true});
  await ref.collection("recommendations").doc("current").set({state: "ready", generationId: "gen", groupVersion: 1, mainPlaceIds: ["placeA"], alternativePlaceIds: []});
  const selected = await selectGroupRestaurant(db, "confirm-host", {action: "select", groupId: ref.id, placeId: "placeA", generationId: "gen", groupVersion: 1, expectedSelectionId: null, requestId: "confirm-race-select01"});
  for (const uid of ["confirm-host", "confirm-guest"]) await groupVoteOperation(db, uid, {action: "vote", groupId: ref.id, selectionId: selected.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: `confirm-race-${uid}`});
  const confirmation = {action: "confirm", groupId: ref.id, selectionId: selected.selectionId, expectedVotingRound: 0};
  await groupVoteOperation(db, "confirm-host", confirmation);
  const reopen = {action: "reopen", groupId: ref.id, selectionId: selected.selectionId, expectedVotingRound: 0, requestId: "confirm-race-reopen01"};
  const results = await Promise.allSettled([groupVoteOperation(db, "confirm-host", reopen), groupVoteOperation(db, "confirm-host", confirmation)]);
  assert.equal(results[0].status, "fulfilled");
  const current = (await ref.collection("voting").doc("current").get()).data();
  assert.equal(current?.state, "voting"); assert.equal(current?.votingRound, 1);
  await assert.rejects(groupVoteOperation(db, "confirm-host", confirmation));
});
