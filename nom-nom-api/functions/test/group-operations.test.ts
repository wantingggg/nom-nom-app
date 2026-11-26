import {strict as assert} from "node:assert";
import {test} from "node:test";
import {Firestore} from "firebase-admin/firestore";
import {groupOperation} from "../src/group-dining/operations.js";

test("rejects malformed invitation codes before database access", async () => {
  const db = {} as Firestore;
  for (const code of ["", "NOM-123", "../other", "A".repeat(33)]) {
    await assert.rejects(groupOperation(db, "user", "Member", {
      action: "join", code,
    }));
  }
});

test("rejects invalid group location before database access", async () => {
  const db = {} as Firestore;
  await assert.rejects(groupOperation(db, "user", "Member", {
    action: "create", name: "Dinner",
    location: {latitude: 91, longitude: 101, label: "Area"},
  }));
});
