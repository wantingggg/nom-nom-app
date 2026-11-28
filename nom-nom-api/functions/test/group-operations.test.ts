import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";

test("rejects invalid group location before database access", async () => {
  const db = {} as Firestore;
  await assert.rejects(groupOperation(db, "user", "Member", {
    action: "create", name: "Dinner",
    location: {latitude: 91, longitude: 101, label: "Area"},
  }));
});

test("cutover gate rejects writes before database access", async () => {
  const db = {} as Firestore;
  for (const action of ["create", "join"]) {
    await assert.rejects(groupOperation(
      db, "user", "Member", {action}, undefined, undefined, true, false,
    ),
    (error: unknown) => (error as {code: string}).code === "unavailable");
  }
});
