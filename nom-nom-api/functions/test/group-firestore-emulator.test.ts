/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";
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
