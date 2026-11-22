/* eslint-disable max-len */
import {strict as assert} from "node:assert";
import {readFileSync} from "node:fs";
import {test} from "node:test";

test("Places and assistant failure logs use fixed codes, not provider messages", () => {
  const source = readFileSync("src/index.ts", "utf8");
  for (const label of ["Places Nearby Search failed", "Places Photo request failed",
    "Places Details request failed", "Recommendation orchestration failed", "AI Assistant callable failed"]) {
    const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const match = source.match(new RegExp(`logger\\.error\\("${escaped}", \\{([\\s\\S]*?)\\}\\);`));
    assert.ok(match, `missing diagnostic for ${label}`);
    assert.match(match[1], /code:\s*"[a-z_]+"/);
    assert.doesNotMatch(match[1], /message|error\.|placesStatus/);
  }
});
