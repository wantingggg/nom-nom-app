// Served files and headers from the Hosting emulator, plus a headless Chrome
// smoke test with every non-local host blocked (no production traffic).
import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import {existsSync, mkdtempSync, rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {test} from "node:test";

const BASE = "http://127.0.0.1:15005";
const CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const CODE = "AbC123_-xyzXYZ0987654321abcdefGHIJ";

const get = (path) => fetch(`${BASE}${path}`, {redirect: "manual"});

test("reset page is served with the security headers", async () => {
  const response = await get(`/auth/action?mode=resetPassword&oobCode=${CODE}&apiKey=x&lang=en`);
  assert.equal(response.status, 200);
  const h = response.headers;
  assert.match(h.get("content-type"), /text\/html/);
  assert.match(h.get("content-security-policy"), /default-src 'none'; script-src 'self'/);
  assert.match(h.get("content-security-policy"), /frame-ancestors 'none'/);
  assert.equal(h.get("referrer-policy"), "no-referrer");
  assert.equal(h.get("x-frame-options"), "DENY");
  assert.equal(h.get("x-content-type-options"), "nosniff");
  assert.equal(h.get("cache-control"), "no-store");
  assert.equal(h.get("cross-origin-opener-policy"), "same-origin");
  assert.match(await response.text(), /<script type="module" src="\/assets\/reset\/action\.js"><\/script>/);
});

test("clean URL redirect keeps the query; assets and vendor files are cacheable", async () => {
  const redirect = await get(`/auth/action.html?mode=resetPassword&oobCode=${CODE}`);
  assert.equal(redirect.status, 301);
  assert.equal(redirect.headers.get("location"), `/auth/action?mode=resetPassword&oobCode=${CODE}`);

  for (const [path, type, cache] of [
    ["/assets/reset/action.js", /javascript/, "public, max-age=3600"],
    ["/assets/reset/action-core.js", /javascript/, "public, max-age=3600"],
    ["/assets/reset/reset.css", /text\/css/, "public, max-age=3600"],
    ["/assets/reset/nom_nom_mascot_reset.svg", /image\/svg\+xml/, "public, max-age=3600"],
    ["/assets/reset/nom_nom_mascot_forgot_password.svg", /image\/svg\+xml/, "public, max-age=3600"],
    ["/assets/reset/nom_nom_mascot_verify_email.svg", /image\/svg\+xml/, "public, max-age=3600"],
    ["/assets/reset/nom_nom_mascot_email_verified.png", /image\/png/, "public, max-age=3600"],
    ["/assets/fonts/RobotoCondensed-ExtraBold.ttf", /font|octet-stream/, "public, max-age=3600"],
    ["/vendor/firebase/13.5.0/firebase-auth.js", /javascript/, "public, max-age=31536000, immutable"],
    ["/vendor/firebase/13.5.0/firebase-app.js", /javascript/, "public, max-age=31536000, immutable"],
  ]) {
    const response = await get(path);
    assert.equal(response.status, 200, path);
    assert.match(response.headers.get("content-type"), type, path);
    assert.equal(response.headers.get("cache-control"), cache, path);
    assert.equal(response.headers.get("x-content-type-options"), "nosniff", path);
    await response.arrayBuffer();
  }
});

test("unknown paths get the branded 404 with the same headers", async () => {
  for (const path of ["/", "/nope", "/package.json", "/test/unit/static.test.mjs", "/auth/action/extra"]) {
    const response = await get(path);
    assert.equal(response.status, 404, path);
    assert.match(response.headers.get("content-security-policy"), /default-src 'none'/, path);
    assert.match(await response.text(), /Page not found · Nom Nom/, path);
  }
});

function chromeDom(path) {
  const profile = mkdtempSync(join(tmpdir(), "nn-reset-chrome-"));
  try {
    const run = spawnSync(CHROME, [
      "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
      `--user-data-dir=${profile}`,
      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
      "--virtual-time-budget=45000", "--dump-dom", `${BASE}${path}`,
    ], {encoding: "utf8", timeout: 60000});
    return run.stdout;
  } finally {
    rmSync(profile, {recursive: true, force: true});
  }
}

const visible = (dom, state) => {
  const tag = dom.match(new RegExp(`<section id="state-${state}"[^>]*>`));
  assert.ok(tag, `state-${state} exists`);
  return !/\shidden(=|\s|>)/.test(tag[0]);
};

const mascotShown = (dom) => ["reset", "verify", "verified"].filter((flow) =>
  !/\shidden(=|\s|>)/.test(dom.match(new RegExp(`<img id="mascot-${flow}"[^>]*>`))[0]));

test("browser: a link without a code shows the invalid state", {skip: !existsSync(CHROME) && "Chrome not installed"}, () => {
  const dom = chromeDom("/auth/action");
  assert.equal(visible(dom, "invalid"), true);
  for (const s of ["loading", "form", "success", "network"]) assert.equal(visible(dom, s), false, s);
});

test("browser: reset link loads the self-hosted SDK under the CSP; unreachable Auth shows the network state",
  {skip: !existsSync(CHROME) && "Chrome not installed"}, () => {
    // A CSP that blocked our scripts would leave the page on "loading" and fail
    // here. Chrome does not print CSP console errors to stderr, so connect-src is
    // checked exactly in test/unit/static.test.mjs instead.
    const dom = chromeDom(`/auth/action?mode=resetPassword&oobCode=${CODE}`);
    assert.equal(visible(dom, "network"), true, "identitytoolkit is blocked, so verify fails as a network error");
    assert.equal(visible(dom, "form"), false);
    assert.doesNotMatch(dom, new RegExp(CODE), "the code is not written into the page");
  });

test("browser: a verify link waits for the button and sends nothing on load",
  {skip: !existsSync(CHROME) && "Chrome not installed"}, () => {
    // identitytoolkit is blocked here, so applying the code on load would end
    // on the network banner. The page must instead wait on Verify Email.
    const dom = chromeDom(`/auth/action?mode=verifyEmail&oobCode=${CODE}&apiKey=x&continueUrl=https%3A%2F%2Fevil.example`);
    assert.equal(visible(dom, "verify"), true);
    for (const s of ["loading", "form", "invalid", "network", "verified", "verifyError"]) {
      assert.equal(visible(dom, s), false, s);
    }
    assert.match(dom, /<p class="banner" id="verify-banner" role="alert" hidden="">/);
    assert.match(dom, /<button type="button" class="primary" id="verify-button">/, "enabled, not busy");
    assert.deepEqual(mascotShown(dom), ["verify"]);
    assert.match(dom, /<title>Verify your email · Nom Nom<\/title>/);
    assert.doesNotMatch(dom, new RegExp(CODE), "the code is not written into the page");
  });

test("browser: a reset link keeps its page title", {skip: !existsSync(CHROME) && "Chrome not installed"}, () => {
  const dom = chromeDom(`/auth/action?mode=resetPassword&oobCode=${CODE}`);
  assert.deepEqual(mascotShown(dom), ["reset"]);
  assert.match(dom, /<title>Reset your password · Nom Nom<\/title>/);
});

test("browser: a broken verify link keeps the verification wording and mascot",
  {skip: !existsSync(CHROME) && "Chrome not installed"}, () => {
    const dom = chromeDom("/auth/action?mode=verifyEmail&oobCode=short");
    assert.equal(visible(dom, "verifyInvalid"), true);
    assert.equal(visible(dom, "invalid"), false);
    assert.deepEqual(mascotShown(dom), ["verify"]);
  });
