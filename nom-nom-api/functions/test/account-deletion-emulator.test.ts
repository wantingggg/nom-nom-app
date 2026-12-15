/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore, Timestamp} from "firebase-admin/firestore";
import {handleAccountDeletion} from "../src/account-deletion.js";
import {groupOperation, leaveActiveGroupForAccountDeletion} from "../src/group-dining/operations.js";
import {groupVoteOperation, readGroupSelectionStatus, selectGroupRestaurant} from "../src/group-dining/voting.js";
import {generateGroupRecommendations} from "../src/group-dining/recommendations.js";
import {notificationRetentionMs} from "../src/notifications/events.js";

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

const user = (uid: string) => db.collection("users").doc(uid);
const lock = (uid: string) => db.collection("groupActiveMemberships").doc(uid);
async function ofType(uid: string, type: string) {
  return (await user(uid).collection("notifications").get()).docs.filter((doc) => doc.get("type") === type);
}
async function makeGroup(prefix: string, guests: string[]) {
  const hostUid = `${prefix}-host`;
  const created = await groupOperation(db, hostUid, "Host Person", {action: "create", name: "Secret Dinner", location: {latitude: 3, longitude: 101, label: "Area"}}, now);
  const id = created.groupId as string;
  const ref = db.collection("groups").doc(id);
  const code = (await ref.get()).get("code") as string;
  for (const guest of guests) await groupOperation(db, guest, "Guest Person", {action: "join", code}, now);
  return {id, ref, hostUid, code};
}
const ready = (uid: string, groupId: string) => groupOperation(db, uid, "Member", {action: "preferences", groupId, preferences: prefs}, now);
async function profile(uid: string) {
  await user(uid).set({displayName: "Someone", halalRequired: true});
  await user(uid).collection("assistantSessions").doc("s1").set({title: "chat"});
}

/** Real Firestore operations; Auth deletion is recorded instead of performed. */
function deletion(uid: string, overrides: Partial<Parameters<typeof handleAccountDeletion>[1]> = {}) {
  const deletedAuth: string[] = [];
  const run = () => handleAccountDeletion({userId: uid, authTimeSeconds: now / 1000}, {
    nowSeconds: () => now / 1000,
    leaveActiveGroup: async (id) => {
      await leaveActiveGroupForAccountDeletion(db, id, now);
    },
    deleteUserData: (id) => db.recursiveDelete(user(id)),
    deleteAuthUser: async (id) => {
      deletedAuth.push(id);
    },
    ...overrides,
  });
  return {run, deletedAuth};
}
const place = (id: string) => ({id, displayName: {text: id}, location: {latitude: 3, longitude: 101}, primaryType: "restaurant", types: ["restaurant"], businessStatus: "OPERATIONAL", rating: 4.5, userRatingCount: 100});
const halalTransport = {searchNearby: async () => ({places: [place("placeA"), place("placeB")]}), searchText: async () => ({places: []})};
let requestCounter = 0;
const requestId = () => `delete-request-${String(++requestCounter).padStart(6, "0")}`;

test("recent authentication is still required before any group change", {skip}, async () => {
  const group = await makeGroup("ad-auth", ["ad-auth-a"]);
  let left = false;
  await assert.rejects(handleAccountDeletion({userId: group.hostUid, authTimeSeconds: now / 1000 - 600}, {
    nowSeconds: () => now / 1000,
    leaveActiveGroup: async () => {
      left = true;
    },
    deleteUserData: async () => undefined,
    deleteAuthUser: async () => undefined,
  }), {code: "failed-precondition"});
  assert.equal(left, false);
  assert.equal((await group.ref.get()).get("status"), "open");
  await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
});

test("deleting an account with no active group deletes user data and a stale lock only", {skip}, async () => {
  const other = await makeGroup("ad-none-other", ["ad-none-other-a"]);
  await profile("ad-none");
  await lock("ad-none").set({groupId: other.id}); // stale: not a member there
  const before = (await other.ref.get()).data();
  const {run, deletedAuth} = deletion("ad-none");
  assert.deepEqual(await run(), {status: "deleted"});
  assert.equal((await user("ad-none").get()).exists, false);
  assert.equal((await user("ad-none").collection("assistantSessions").get()).size, 0);
  assert.equal((await lock("ad-none").get()).exists, false);
  assert.deepEqual(deletedAuth, ["ad-none"]);
  assert.deepEqual((await other.ref.get()).data(), before);
  await groupOperation(db, other.hostUid, "Host", {action: "leave", groupId: other.id}, now);
});

test("deleting the host closes the group, notifies remaining members once and removes the host's group data", {skip}, async () => {
  const group = await makeGroup("ad-host", ["ad-host-a", "ad-host-b"]);
  await ready(group.hostUid, group.id);
  await ready("ad-host-a", group.id);
  await profile(group.hostUid);
  const {run, deletedAuth} = deletion(group.hostUid);
  await run();
  const closed = (await group.ref.get()).data();
  assert.equal(closed?.status, "closed");
  assert.equal(closed?.allReady, false);
  assert.ok(closed?.closedAt instanceof Timestamp);
  assert.equal(closed?.hostName, undefined);
  assert.equal((await db.collection("groupInvitations").doc(group.code).get()).exists, false);
  assert.equal((await group.ref.collection("members").doc(group.hostUid).get()).exists, false);
  assert.equal((await group.ref.collection("privatePreferences").doc(group.hostUid).get()).exists, false);
  assert.equal((await lock(group.hostUid).get()).exists, false);
  assert.equal((await user(group.hostUid).get()).exists, false);
  assert.deepEqual(deletedAuth, [group.hostUid]);
  // Remaining members keep their own records until closed-group cleanup.
  assert.equal((await group.ref.collection("privatePreferences").doc("ad-host-a").get()).exists, true);
  for (const member of ["ad-host-a", "ad-host-b"]) {
    const notes = await ofType(member, "group_closed");
    assert.equal(notes.length, 1);
    assert.equal(notes[0].get("expiresAt").toMillis(), now + notificationRetentionMs);
    assert.deepEqual(await groupOperation(db, member, "Member", {action: "active"}, now), {groupId: null});
  }
  assert.equal((await user(group.hostUid).collection("notifications").get()).size, 0);
  await assert.rejects(groupOperation(db, "ad-host-c", "Guest", {action: "join", code: group.code}, now), {code: "not-found"});
});

test("deleting a not-ready member updates counts and readiness and notifies the host once", {skip}, async () => {
  const group = await makeGroup("ad-member", ["ad-member-a", "ad-member-b"]);
  await ready(group.hostUid, group.id);
  await ready("ad-member-a", group.id);
  await profile("ad-member-b");
  const before = (await group.ref.get()).data();
  assert.equal(before?.allReady, false);
  await deletion("ad-member-b").run();
  const after = (await group.ref.get()).data();
  assert.equal(after?.status, "open");
  assert.equal(after?.memberCount, 2);
  assert.equal(after?.readyCount, 2);
  assert.equal(after?.allReady, true);
  assert.equal(after?.version, before?.version + 1);
  assert.equal(after?.membershipRevision, (before?.membershipRevision ?? 0) + 1);
  assert.equal((await group.ref.collection("members").doc("ad-member-b").get()).exists, false);
  assert.equal((await group.ref.collection("privatePreferences").doc("ad-member-b").get()).exists, false);
  assert.equal((await lock("ad-member-b").get()).exists, false);
  assert.equal((await user("ad-member-b").get()).exists, false);
  assert.equal((await ofType(group.hostUid, "member_left")).length, 1);
  assert.equal((await ofType(group.hostUid, "all_ready")).length, 1);
  assert.equal((await ofType("ad-member-a", "member_left")).length, 0);
  assert.deepEqual(await groupOperation(db, group.hostUid, "Host", {action: "matchingEligibility", groupId: group.id}, now),
    {groupId: group.id, allReady: true, version: after?.version});
  // Later group events never reach the deleted account.
  await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
  assert.equal((await ofType("ad-member-a", "group_closed")).length, 1);
  assert.equal((await user("ad-member-b").collection("notifications").get()).size, 0);
});

test("deleting a member removes their ballot and voting resumes with the remaining members", {skip}, async () => {
  const group = await makeGroup("ad-vote", ["ad-vote-a", "ad-vote-b"]);
  for (const uid of [group.hostUid, "ad-vote-a", "ad-vote-b"]) await ready(uid, group.id);
  const generated = await generateGroupRecommendations(db, group.id, group.hostUid, {placesTransport: halalTransport});
  const selected = await selectGroupRestaurant(db, group.hostUid, {action: "select", groupId: group.id, placeId: "placeA",
    generationId: generated.generationId, groupVersion: generated.groupVersion, requestId: requestId(), expectedSelectionId: null});
  for (const uid of [group.hostUid, "ad-vote-a", "ad-vote-b"]) {
    await groupVoteOperation(db, uid, {action: "vote", groupId: group.id, selectionId: selected.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: requestId()});
  }
  await deletion("ad-vote-b").run();
  const voting = (await group.ref.collection("voting").doc("current").get()).data();
  assert.deepEqual(Object.keys(voting?.votes ?? {}).sort(), [group.hostUid, "ad-vote-a"].sort());
  assert.equal(voting?.voteRevisions?.["ad-vote-b"], undefined);
  assert.equal(voting?.voteRequests?.["ad-vote-b"], undefined);
  // The membership change makes the old selection stale; it cannot be confirmed.
  assert.deepEqual(await readGroupSelectionStatus(db, group.hostUid, {action: "status", groupId: group.id}), {state: "stale"});
  await assert.rejects(groupVoteOperation(db, group.hostUid, {action: "confirm", groupId: group.id, selectionId: selected.selectionId}), {code: "failed-precondition"});
  // The remaining two members can match, vote and confirm.
  const regenerated = await generateGroupRecommendations(db, group.id, group.hostUid, {placesTransport: halalTransport});
  const next = await selectGroupRestaurant(db, group.hostUid, {action: "select", groupId: group.id, placeId: "placeB",
    generationId: regenerated.generationId, groupVersion: regenerated.groupVersion, requestId: requestId(), expectedSelectionId: null});
  for (const uid of [group.hostUid, "ad-vote-a"]) {
    await groupVoteOperation(db, uid, {action: "vote", groupId: group.id, selectionId: next.selectionId, vote: "yes", expectedVoteRevision: 0, requestId: requestId()});
  }
  assert.deepEqual(await groupVoteOperation(db, group.hostUid, {action: "confirm", groupId: group.id, selectionId: next.selectionId}),
    {selectionId: next.selectionId, state: "confirmed"});
  assert.equal((await user("ad-vote-b").collection("notifications").get()).size, 0);
  await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
});

test("a failed group cleanup blocks deletion and changes nothing", {skip}, async () => {
  // Legacy conflict: member records in two open groups.
  const first = await makeGroup("ad-fail-1", []);
  const second = await makeGroup("ad-fail-2", []);
  for (const group of [first, second]) await group.ref.collection("members").doc("ad-fail").set({name: "Legacy", ready: false, version: 0});
  await profile("ad-fail");
  const firstBefore = (await first.ref.get()).data();
  const {run, deletedAuth} = deletion("ad-fail");
  await assert.rejects(run(), (error: {code?: string; message?: string}) =>
    error.code === "internal" && !error.message?.includes("reconciliation"));
  assert.equal((await user("ad-fail").get()).exists, true);
  assert.equal((await user("ad-fail").collection("assistantSessions").get()).size, 1);
  assert.deepEqual(deletedAuth, []);
  assert.deepEqual((await first.ref.get()).data(), firstBefore);
  assert.equal((await first.ref.collection("members").doc("ad-fail").get()).exists, true);
  for (const group of [first, second]) await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
});

test("retrying after a data or auth deletion failure neither repeats the leave nor duplicates notifications", {skip}, async () => {
  const group = await makeGroup("ad-retry", ["ad-retry-a", "ad-retry-b"]);
  await profile("ad-retry-b");
  const failing = deletion("ad-retry-b", {deleteUserData: async () => {
    throw new Error("simulated data deletion failure");
  }});
  await assert.rejects(failing.run(), {code: "internal"});
  assert.deepEqual(failing.deletedAuth, []);
  const afterLeave = (await group.ref.get()).data();
  assert.equal(afterLeave?.memberCount, 2);
  assert.equal((await user("ad-retry-b").get()).exists, true);

  const authFailing = deletion("ad-retry-b", {deleteAuthUser: async () => {
    throw new Error("simulated auth failure");
  }});
  await assert.rejects(authFailing.run(), {code: "internal"});
  assert.equal((await user("ad-retry-b").get()).exists, false);

  const retry = deletion("ad-retry-b");
  assert.deepEqual(await retry.run(), {status: "deleted"});
  assert.deepEqual(retry.deletedAuth, ["ad-retry-b"]);
  assert.deepEqual((await group.ref.get()).data(), afterLeave); // no second decrement or version bump
  assert.equal((await ofType(group.hostUid, "member_left")).length, 1);
  await groupOperation(db, group.hostUid, "Host", {action: "leave", groupId: group.id}, now);
});

test("host deletion racing a join leaves a closed group and notifies any member who got in", {skip}, async () => {
  const group = await makeGroup("ad-race", ["ad-race-a"]);
  const [joined, deleted] = await Promise.allSettled([
    groupOperation(db, "ad-race-b", "Guest", {action: "join", code: group.code}, now),
    leaveActiveGroupForAccountDeletion(db, group.hostUid, now),
  ]);
  assert.equal(deleted.status, "fulfilled");
  const closed = (await group.ref.get()).data();
  assert.equal(closed?.status, "closed");
  const memberB = await group.ref.collection("members").doc("ad-race-b").get();
  if (joined.status === "fulfilled") {
    assert.equal(memberB.exists, true);
    assert.equal((await ofType("ad-race-b", "group_closed")).length, 1);
  } else {
    assert.equal((joined.reason as {code?: string}).code, "not-found");
    assert.equal(memberB.exists, false);
  }
  assert.equal((await ofType("ad-race-a", "group_closed")).length, 1);
  assert.equal((await lock(group.hostUid).get()).exists, false);
});
