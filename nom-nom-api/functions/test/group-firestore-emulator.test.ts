/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";
import {cleanupClosedGroups} from "../src/group-dining/cleanup.js";

const projectId = "demo-nomnom-group-phase1";
const host = "127.0.0.1:18285";
const emulatorEnabled = process.env.FIRESTORE_EMULATOR_HOST !== undefined;
if (emulatorEnabled && (process.env.FIRESTORE_EMULATOR_HOST !== host || process.env.GCLOUD_PROJECT !== projectId)) {
  throw new Error("This test requires the isolated group emulator.");
}
const db = new Firestore({projectId});
const now = Date.now();
const prefs = {cuisineIds: ["japanese"], budgetPerPerson: 40, preferredDistanceKm: 5, halalRequired: true};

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
  assert.equal((await request("users/rules-host", "outsider")).status, 403);
});

test("cleanup keeps active groups and removes closed group descendants after seven days", {skip: !emulatorEnabled}, async () => {
  const created = await groupOperation(db, "cleanup-host", "Host", {action: "create", name: "Cleanup", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const ref = db.collection("groups").doc(created.groupId as string);
  const code = (await ref.get()).get("code") as string;
  await groupOperation(db, "cleanup-host", "Host", {action: "preferences", groupId: ref.id, preferences: prefs}, now);
  await ref.collection("members").doc("cleanup-host").collection("nested").doc("child").set({value: true});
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
