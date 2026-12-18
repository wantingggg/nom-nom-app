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

test("page script: every top-level variable is declared before the page starts", () => {
  // The dispatch runs at load; a top-level let/const declared after it is not
  // yet usable when the reset flow reads it, which broke reset once.
  const page = read(publicDir, "assets", "reset", "action.js");
  const start = page.indexOf("const action = parseAction(");
  assert.ok(start > 0);
  const later = page.slice(start).match(/^(let|const|var) \w+/gm) ?? [];
  assert.deepEqual(later, ["const action", "const flow"], "no top-level declarations after the dispatch");
});

test("verification: a plain button, applied only from its click handler", () => {
  const html = read(publicDir, "auth/action.html");
  for (const id of ["verify", "verified", "verifyExpired", "verifyInvalid", "verifyError"]) {
    assert.match(html, new RegExp(`<section id="state-${id}" class="state" hidden>`), id);
  }
  const section = html.slice(html.indexOf('id="state-verify"'), html.indexOf('id="state-verified"'));
  assert.match(section, /<button type="button" class="primary" id="verify-button">/);
  assert.match(section, />Verify Email</);
  assert.doesNotMatch(section, /<form|<input/);

  const page = read(publicDir, "assets", "reset", "action.js");
  assert.equal(page.match(/applyActionCode/g).length, 1, "one call site");
  const click = page.slice(page.indexOf("function setupVerify"));
  assert.ok(click.indexOf("applyActionCode") > 0, "the call lives in setupVerify");
  assert.ok(click.indexOf("button.disabled = true") < click.indexOf("await flow.verify()"),
    "the button is disabled before Firebase is called");
  assert.doesNotMatch(read(publicDir, "assets", "reset", "action-core.js"), /applyActionCode\(/,
    "the pure module never calls Firebase");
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

test("each flow has its own mascot, identical to the app's and sized the same", () => {
  const html = read(publicDir, "auth/action.html");
  const css = read(publicDir, "assets", "reset", "reset.css");
  const app = join(hosting, "..", "..", "nom-nom-mobile");
  const width = Number(read(app, "lib", "widgets", "nom_nom_mascot.dart").match(/authMascotWidth = (\d+)\.0;/)[1]);
  const height = Math.round(width * 120 / 158);
  for (const [flow, name] of [["reset", "forgot_password"], ["verify", "verify_email"]]) {
    const file = `nom_nom_mascot_${name}.svg`;
    assert.match(html, new RegExp(`<img id="mascot-${flow}" class="mascot-${flow}" src="/assets/reset/${file}" alt="" width="${width}" height="${height}" hidden>`));
    assert.equal(sha256(join(publicDir, "assets", "reset", file)), sha256(join(app, "assets", "images", file)), file);
  }
  assert.match(css, new RegExp(`\\.mascot-verify \\{ width: ${width}px; height: ${height}px; \\}`));
  assert.doesNotMatch(html, /nom_nom_mascot_reset/);
});

test("the green tick mascot appears only when Firebase confirms verification", () => {
  const html = read(publicDir, "auth/action.html");
  assert.match(html, /<img id="mascot-verified" class="mascot-verified" src="\/assets\/reset\/nom_nom_mascot_email_verified\.png" alt="" width="97" height="68" hidden>/);
  const page = read(publicDir, "assets", "reset", "action.js");
  assert.equal(page.match(/mascot-verified/g).length, 1, "shown from one place");
  assert.match(page, /if \(result\.state === "success"\) \{\s*\$\("mascot-verify"\)\.hidden = true;\s*\$\("mascot-verified"\)\.hidden = false;\s*\}/);

  const png = readFileSync(join(publicDir, "assets", "reset", "nom_nom_mascot_email_verified.png"));
  const [width, height] = [png.readUInt32BE(16), png.readUInt32BE(20)];
  assert.equal(png[25], 6, "RGBA, so the background stays transparent");
  assert.ok(Math.abs(width / height - 1498 / 1050) < 0.005, "original proportions");
  assert.ok(Math.abs(97 / 68 - width / height) < 0.005, "shown without stretching");
});

test("no standalone brand label; the name stays in titles and instructions", () => {
  for (const page of ["auth/action.html", "404.html"]) {
    const html = read(publicDir, page);
    assert.doesNotMatch(html, />\s*Nom Nom\s*<\/(p|span|div|h\d)>/i, page);
    assert.match(html, /<title>[^<]*Nom Nom<\/title>/, page);
    assert.match(html, /Nom Nom app/, page);
  }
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
