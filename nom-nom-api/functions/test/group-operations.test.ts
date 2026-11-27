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
