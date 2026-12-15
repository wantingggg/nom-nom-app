// Runs the emulator tests against the real hosting block of ../firebase.json.
// Uses a demo- project, so the emulators cannot reach production.
import {spawnSync} from "node:child_process";
import {readFileSync, rmSync, writeFileSync} from "node:fs";
import {dirname, join} from "node:path";
import {fileURLToPath} from "node:url";

const hosting = join(dirname(fileURLToPath(import.meta.url)), "..");
const {hosting: hostingConfig} = JSON.parse(readFileSync(join(hosting, "..", "firebase.json"), "utf8"));
const configPath = join(hosting, ".emulator-firebase.json");

writeFileSync(configPath, JSON.stringify({
  hosting: {...hostingConfig, public: "public"},
  emulators: {
    auth: {host: "127.0.0.1", port: 19099},
    hosting: {host: "127.0.0.1", port: 15005},
    ui: {enabled: false},
    singleProjectMode: true,
  },
}, null, 2));

try {
  const result = spawnSync("firebase", [
    "emulators:exec", "--config", configPath, "--only", "auth,hosting",
    "--project", "demo-nomnom-reset",
    "node --test --test-concurrency=1 test/emulator/*.test.mjs",
  ], {cwd: hosting, stdio: "inherit"});
  process.exitCode = result.status ?? 1;
} finally {
  rmSync(configPath, {force: true});
}
