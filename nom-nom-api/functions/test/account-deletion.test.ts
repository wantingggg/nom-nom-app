import assert from "node:assert/strict";
import test from "node:test";
import {handleAccountDeletion} from "../src/account-deletion.js";

test("deletes only the authenticated user data and auth account", async () => {
  const calls: string[] = [];
  const result = await handleAccountDeletion({
    userId: "authenticated-user",
    authTimeSeconds: 900,
  }, {
    nowSeconds: () => 1000,
    leaveActiveGroup: async (userId) => {
      calls.push(`group:${userId}`);
    },
    deleteUserData: async (userId) => {
      calls.push(`data:${userId}`);
    },
    deleteAuthUser: async (userId) => {
      calls.push(`auth:${userId}`);
    },
  });

  assert.deepEqual(calls, [
    "group:authenticated-user",
    "data:authenticated-user",
    "auth:authenticated-user",
  ]);
  assert.deepEqual(result, {status: "deleted"});
});

test("rejects missing and stale authentication", async () => {
  const dependencies = {
    nowSeconds: () => 1000,
    leaveActiveGroup: async () => undefined,
    deleteUserData: async () => undefined,
    deleteAuthUser: async () => undefined,
  };
  await assert.rejects(
    handleAccountDeletion({userId: null, authTimeSeconds: 1000}, dependencies),
    (error: {code?: string}) => error.code === "unauthenticated",
  );
  await assert.rejects(
    handleAccountDeletion({
      userId: "user",
      authTimeSeconds: 600,
    }, dependencies),
    (error: {code?: string}) => error.code === "failed-precondition",
  );
});

test("does not expose internal deletion errors", async () => {
  await assert.rejects(
    handleAccountDeletion({
      userId: "user",
      authTimeSeconds: 1000,
    }, {
      nowSeconds: () => 1000,
      leaveActiveGroup: async () => undefined,
      deleteUserData: async () => {
        throw new Error("private database failure");
      },
      deleteAuthUser: async () => undefined,
    }),
    (error: {code?: string; message?: string}) =>
      error.code === "internal" &&
      !error.message?.includes("private database failure"),
  );
});

test("a failed group cleanup deletes nothing", async () => {
  const calls: string[] = [];
  await assert.rejects(
    handleAccountDeletion({userId: "user", authTimeSeconds: 1000}, {
      nowSeconds: () => 1000,
      leaveActiveGroup: async () => {
        throw new Error("Multiple active groups require reconciliation.");
      },
      deleteUserData: async () => {
        calls.push("data");
      },
      deleteAuthUser: async () => {
        calls.push("auth");
      },
    }),
    (error: {code?: string; message?: string}) =>
      error.code === "internal" &&
      !error.message?.includes("reconciliation"),
  );
  assert.deepEqual(calls, []);
});
