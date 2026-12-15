import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {readFileSync, readdirSync, statSync} from "node:fs";
import {dirname, join} from "node:path";
import {test} from "node:test";
import {fileURLToPath} from "node:url";

import {PROJECT_API_KEYS, TRUSTED_FIREBASE_CONFIG} from "../../public/assets/reset/action-core.js";

const hosting = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const publicDir = join(hosting, "public");
const read = (...parts) => readFileSync(join(...parts), "utf8");
const sha256 = (path) => createHash("sha256").update(readFileSync(path)).digest("hex");

// Firebase JS SDK 13.5.0 from https://www.gstatic.com/firebasejs/13.5.0/.
// firebase-app.js is byte-identical; firebase-auth.js differs only in its one
// absolute import of firebase-app.js, rewritten to "./firebase-app.js".
const VENDOR = {
  "firebase-app.js": "71f2f267fc1a40f376ad04d7620909550fa1198bc9a504c436021f104af6139b",
  "firebase-auth.js": "32263577ef0864996c6d8257b6492aeb80c9618022043598794199b67cf9ebff",
};

function files(dir) {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? files(path) : [path];
  });
}

test("vendored SDK is pinned and loads nothing from other origins", () => {
  const dir = join(publicDir, "vendor", "firebase", "13.5.0");
  assert.deepEqual(readdirSync(dir).sort(), Object.keys(VENDOR).sort());
  for (const [name, hash] of Object.entries(VENDOR)) assert.equal(sha256(join(dir, name)), hash, name);
  const auth = read(dir, "firebase-auth.js");
  assert.match(auth, /from"\.\/firebase-app\.js"/);
  assert.doesNotMatch(auth, /gstatic\.com\/firebasejs/);
});

test("pages have no inline script, inline style or event handler (CSP-safe)", () => {
  for (const page of ["auth/action.html", "404.html"]) {
    const html = read(publicDir, page);
    for (const tag of html.match(/<script\b[^>]*>/g) ?? []) assert.match(tag, /\ssrc="\/[^/]/, `${page}: ${tag}`);
    assert.doesNotMatch(html, /\sstyle=/i, page);
    assert.doesNotMatch(html, /\son[a-z]+=/i, page);
    assert.doesNotMatch(html, /(src|href)="(https?:)?\/\//i, `${page} loads only same-origin resources`);
    assert.match(html, /<meta name="robots" content="noindex, nofollow">/);
  }
});

test("the reset form cannot submit passwords anywhere", () => {
  const html = read(publicDir, "auth/action.html");
  assert.match(html, /<form id="reset-form" method="post" novalidate>/);
  assert.doesNotMatch(html, /<form[^>]*\saction=/);
  for (const input of html.match(/<input\b[^>]*>/g)) {
    assert.doesNotMatch(input, /\sname=/, "unnamed inputs are never serialised");
    assert.match(input, /autocomplete="new-password"/);
  }
  for (const id of ["loading", "form", "success", "expired", "invalid", "rateLimited", "network", "error"]) {
    assert.match(html, new RegExp(`id="state-${id}"`), id);
  }
});

test("our scripts avoid logging, storage, HTML injection and Firebase error text", () => {
  for (const name of ["action.js", "action-core.js"]) {
    const source = read(publicDir, "assets", "reset", name).replace(/^\s*\/\/.*$/gm, "");
    for (const banned of [/console\./, /localStorage/, /sessionStorage/, /indexedDB/, /document\.cookie/,
      /innerHTML/, /outerHTML/, /insertAdjacentHTML/, /\beval\(/, /new Function/, /\b(error|err|e|cause)\.message\b/,
      /\bfetch\(/, /XMLHttpRequest/, /sendBeacon/]) {
      assert.doesNotMatch(source, banned, `${name}: ${banned}`);
    }
  }
  const page = read(publicDir, "assets", "reset", "action.js");
  assert.match(page, /inMemoryPersistence/);
  assert.match(page, /history\.replaceState/);
  assert.doesNotMatch(page, /signIn/, "the page never signs the user in");
});

test("trusted config and key allowlist match the app's Firebase options", () => {
  const options = read(hosting, "..", "..", "nom-nom-mobile", "lib", "firebase_options.dart");
  const keys = [...options.matchAll(/apiKey: '([^']+)'/g)].map((m) => m[1]);
  assert.deepEqual([...PROJECT_API_KEYS].sort(), [...new Set(keys)].sort());
  const web = options.slice(options.indexOf("FirebaseOptions web"));
  for (const field of ["apiKey", "authDomain", "projectId", "appId"]) {
    assert.match(web, new RegExp(`${field}: '${TRUSTED_FIREBASE_CONFIG[field].replace(/[.:]/g, "\\$&")}'`), field);
  }
});

test("hosting config: CSP, headers and an untouched functions block", () => {
  const config = JSON.parse(read(hosting, "..", "firebase.json"));
  assert.equal(config.functions[0].source, "functions");
  assert.equal(config.hosting.public, "hosting/public");
  const all = Object.fromEntries(config.hosting.headers.find((h) => h.source === "**").headers.map((h) => [h.key, h.value]));
  const csp = Object.fromEntries(all["Content-Security-Policy"].split("; ").map((d) => [d.split(" ")[0], d]));
  assert.equal(csp["default-src"], "default-src 'none'");
  assert.equal(csp["script-src"], "script-src 'self'");
  assert.equal(csp["connect-src"], "connect-src https://identitytoolkit.googleapis.com https://securetoken.googleapis.com");
  assert.equal(csp["frame-ancestors"], "frame-ancestors 'none'");
  assert.equal(csp["form-action"], "form-action 'none'");
  assert.equal(csp["base-uri"], "base-uri 'none'");
  assert.equal(all["Referrer-Policy"], "no-referrer");
  assert.equal(all["X-Frame-Options"], "DENY");
  assert.equal(all["Cache-Control"], "no-store");
  assert.equal(Object.keys(config.hosting).includes("rewrites"), false, "no rewrites, no functions");
  assert.equal(Object.keys(config.hosting).includes("redirects"), false);
});

test("nothing private or test-only is published", () => {
  for (const path of files(publicDir)) {
    assert.doesNotMatch(path, /\.(md|map|mjs|env|json)$|node_modules|\/test\//, path);
  }
});
