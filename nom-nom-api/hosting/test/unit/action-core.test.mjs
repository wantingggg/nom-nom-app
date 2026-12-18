import assert from "node:assert/strict";
import {test} from "node:test";

import {
  DEFAULT_ACTION_HANDLER,
  FORWARD_MARKER,
  MESSAGES,
  PROJECT_API_KEYS,
  TRUSTED_FIREBASE_CONFIG,
  classifyError,
  createResetFlow,
  createVerifyFlow,
  maskEmail,
  pageFlow,
  parseAction,
  validatePasswords,
} from "../../public/assets/reset/action-core.js";

const CODE = "AbC123_-xyzXYZ0987654321abcdefGHIJ";
const IOS_KEY = PROJECT_API_KEYS[1];
const authError = (code) => Object.assign(new Error(`Firebase: secret ${CODE}`), {code});

test("reset links are handled on the page with the code only", () => {
  assert.deepEqual(
    parseAction(`?mode=resetPassword&oobCode=${CODE}&apiKey=attacker&lang=en`),
    {kind: "reset", code: CODE});
  assert.deepEqual(parseAction(`mode=resetPassword&oobCode=${CODE}`), {kind: "reset", code: CODE});
});

test("verification links are handled on the page with the code only", () => {
  assert.deepEqual(
    parseAction(`?mode=verifyEmail&oobCode=${CODE}&apiKey=attacker&lang=en` +
      "&continueUrl=https%3A%2F%2Fevil.example%2F"),
    {kind: "verify", code: CODE});
});

test("other actions forward only to the fixed Firebase handler", () => {
  for (const mode of ["verifyAndChangeEmail", "recoverEmail", "revertSecondFactorAddition"]) {
    const result = parseAction(`?mode=${mode}&oobCode=${CODE}&apiKey=${IOS_KEY}&lang=en-GB` +
      "&continueUrl=https%3A%2F%2Fevil.example%2F&tenantId=t1&extra=1");
    assert.equal(result.kind, "forward");
    const url = new URL(result.url);
    assert.equal(`${url.origin}${url.pathname}`, DEFAULT_ACTION_HANDLER);
    assert.deepEqual([...url.searchParams.keys()].sort(),
      ["apiKey", "lang", "mode", "oobCode", FORWARD_MARKER].sort());
    assert.equal(url.searchParams.get("mode"), mode);
    assert.equal(url.searchParams.get("oobCode"), CODE);
    assert.equal(url.searchParams.get("apiKey"), IOS_KEY, "a project key is kept as sent");
    assert.equal(url.searchParams.get("lang"), "en-GB");
    assert.equal(url.searchParams.get(FORWARD_MARKER), "1");
  }
});

test("forwarding never carries an unknown API key or a bad language", () => {
  for (const apiKey of ["", "AIzaSyAttackerKey000000000000000000000", "x&mode=resetPassword"]) {
    const url = new URL(parseAction(`?mode=recoverEmail&oobCode=${CODE}&apiKey=${encodeURIComponent(apiKey)}&lang=%3Cscript%3E`).url);
    assert.equal(url.searchParams.get("apiKey"), TRUSTED_FIREBASE_CONFIG.apiKey);
    assert.equal(url.searchParams.has("lang"), false);
  }
});

test("loops, duplicates, unknown modes and bad codes are refused", () => {
  const invalid = {kind: "invalid"};
  for (const search of [
    "", "?", "?mode=resetPassword",
    `?mode=verifyEmail&oobCode=${CODE}&${FORWARD_MARKER}=1`,
    `?mode=resetPassword&oobCode=${CODE}&${FORWARD_MARKER}=1`,
    `?mode=resetPassword&mode=verifyEmail&oobCode=${CODE}`,
    `?mode=resetPassword&oobCode=${CODE}&oobCode=${CODE}`,
    `?mode=verifyEmail&oobCode=${CODE}&apiKey=a&apiKey=b`,
    `?mode=signIn&oobCode=${CODE}`,
    `?mode=__proto__&oobCode=${CODE}`,
    `?mode=RESETPASSWORD&oobCode=${CODE}`,
    "?mode=resetPassword&oobCode=short",
    "?mode=verifyEmail",
    "?mode=verifyEmail&oobCode=short",
    `?mode=verifyEmail&oobCode=${CODE}&oobCode=${CODE}`,
    `?mode=VERIFYEMAIL&oobCode=${CODE}`,
    `?mode=resetPassword&oobCode=${CODE}%2Fslash`,
    `?mode=resetPassword&oobCode=${"a".repeat(1025)}`,
  ]) assert.deepEqual(parseAction(search), invalid, search);
  assert.deepEqual(parseAction(undefined), invalid);
});

test("the page flow follows the link, then the saved flow after a refresh", () => {
  assert.equal(pageFlow(`?mode=verifyEmail&oobCode=${CODE}`), "verify");
  assert.equal(pageFlow("?mode=verifyEmail&oobCode=short"), "verify", "a broken link keeps its flow");
  assert.equal(pageFlow(`?mode=resetPassword&oobCode=${CODE}`, "verify"), "reset", "the link wins");
  assert.equal(pageFlow("", "verify"), "verify");
  for (const saved of [undefined, null, "reset", "other", {}]) assert.equal(pageFlow("", saved), "reset");
  assert.equal(pageFlow("?mode=signIn"), "reset");
});

test("errors are grouped by code only", () => {
  const cases = {
    "auth/expired-action-code": "expired",
    "auth/invalid-action-code": "invalid",
    "auth/user-disabled": "invalid",
    "auth/user-not-found": "invalid",
    "auth/too-many-requests": "rateLimited",
    "auth/network-request-failed": "network",
    "auth/weak-password": "weakPassword",
    "auth/something-new": "error",
  };
  for (const [code, kind] of Object.entries(cases)) assert.equal(classifyError(authError(code)), kind);
  assert.equal(classifyError(null), "error");
  assert.equal(classifyError({code: 42}), "error");
});

test("password validation mirrors Firebase's 6-character minimum only", () => {
  assert.deepEqual(validatePasswords("", ""), {password: MESSAGES.passwordRequired, confirm: MESSAGES.confirmRequired});
  assert.deepEqual(validatePasswords("12345", "12345"), {password: MESSAGES.passwordTooShort});
  assert.deepEqual(validatePasswords("123456", "1234567"), {confirm: MESSAGES.mismatch});
  assert.deepEqual(validatePasswords("123456", "123456"), {}, "no complexity rule is added");
  assert.deepEqual(validatePasswords("pässwörd 🍜", "pässwörd 🍜"), {});
});

test("emails are masked", () => {
  assert.equal(maskEmail("person@example.com"), "p•••@example.com");
  assert.equal(maskEmail("a@b.co"), "a•••@b.co");
  for (const bad of ["", "@x.com", "nobody@", "plain", null, 3]) assert.equal(maskEmail(bad), "");
});

function fakeAuth({verify, confirm} = {}) {
  const calls = {verify: [], confirm: []};
  return {
    calls,
    deps: {
      verifyCode: async (code) => {
        calls.verify.push(code);
        if (verify) return verify(code);
        return "person@example.com";
      },
      confirmReset: async (code, password) => {
        calls.confirm.push([code, password]);
        if (confirm) return confirm(code, password);
      },
    },
  };
}

test("happy path: verify, reject bad input locally, confirm once", async () => {
  const auth = fakeAuth();
  const flow = createResetFlow(auth.deps);
  assert.deepEqual(await flow.start(CODE), {state: "form", email: "p•••@example.com"});
  assert.deepEqual(await flow.submit("abc", "abc"),
    {state: "invalidInput", errors: {password: MESSAGES.passwordTooShort}});
  assert.equal(auth.calls.confirm.length, 0, "invalid input never reaches Firebase");
  assert.deepEqual(await flow.submit("new-password", "new-password"), {state: "success"});
  assert.deepEqual(auth.calls.confirm, [[CODE, "new-password"]]);
  assert.deepEqual(await flow.submit("new-password", "new-password"), {state: "ignored"});
  assert.deepEqual(await flow.start(CODE), {state: "ignored"});
  assert.equal(auth.calls.confirm.length, 1);
});

test("double submit while confirming sends one request", async () => {
  let release;
  const auth = fakeAuth({confirm: () => new Promise((resolve) => (release = resolve))});
  const flow = createResetFlow(auth.deps);
  await flow.start(CODE);
  const first = flow.submit("new-password", "new-password");
  assert.deepEqual(await flow.submit("new-password", "new-password"), {state: "ignored"});
  release();
  assert.deepEqual(await first, {state: "success"});
  assert.equal(auth.calls.confirm.length, 1);
});

test("expired, used and invalid links never show the form", async () => {
  for (const [code, state] of [
    ["auth/expired-action-code", "expired"],
    ["auth/invalid-action-code", "invalid"],
    ["auth/user-disabled", "invalid"],
    ["auth/user-not-found", "invalid"],
    ["auth/too-many-requests", "rateLimited"],
    ["auth/network-request-failed", "network"],
    ["auth/unknown", "error"],
  ]) {
    const flow = createResetFlow(fakeAuth({verify: () => Promise.reject(authError(code))}).deps);
    const result = await flow.start(CODE);
    assert.deepEqual(result, {state}, code);
    assert.doesNotMatch(JSON.stringify(result), new RegExp(CODE));
    assert.deepEqual(await flow.submit("new-password", "new-password"), {state: "ignored"});
  }
});

test("network and rate-limit errors on start can be retried", async () => {
  let fail = true;
  const flow = createResetFlow(fakeAuth({
    verify: () => (fail ? Promise.reject(authError("auth/network-request-failed")) : "a@b.co"),
  }).deps);
  assert.deepEqual(await flow.start(CODE), {state: "network"});
  fail = false;
  assert.deepEqual(await flow.start(CODE), {state: "form", email: "a•••@b.co"});
});

test("confirm errors: weak password and retryable errors keep the form", async () => {
  let next = "auth/weak-password";
  const auth = fakeAuth({confirm: () => (next ? Promise.reject(authError(next)) : undefined)});
  const flow = createResetFlow(auth.deps);
  await flow.start(CODE);
  assert.deepEqual(await flow.submit("password1", "password1"),
    {state: "invalidInput", errors: {password: MESSAGES.weakPassword}});
  next = "auth/too-many-requests";
  assert.deepEqual(await flow.submit("password1", "password1"), {state: "retry", message: MESSAGES.rateLimited});
  next = "auth/network-request-failed";
  assert.deepEqual(await flow.submit("password1", "password1"), {state: "retry", message: MESSAGES.network});
  next = null;
  assert.deepEqual(await flow.submit("password1", "password1"), {state: "success"});
});

test("a link that expires or is used while typing ends the flow", async () => {
  for (const [code, state] of [["auth/expired-action-code", "expired"], ["auth/invalid-action-code", "invalid"]]) {
    const auth = fakeAuth({confirm: () => Promise.reject(authError(code))});
    const flow = createResetFlow(auth.deps);
    await flow.start(CODE);
    assert.deepEqual(await flow.submit("password1", "password1"), {state});
    assert.deepEqual(await flow.submit("password1", "password1"), {state: "ignored"});
    assert.equal(auth.calls.confirm.length, 1);
  }
});

test("results and messages never contain the code or the password", async () => {
  const flow = createResetFlow(fakeAuth({confirm: () => Promise.reject(authError("auth/weak-password"))}).deps);
  const results = [await flow.start(CODE), await flow.submit("Sup3rSecret!", "Sup3rSecret!")];
  const text = JSON.stringify(results) + JSON.stringify(MESSAGES);
  assert.doesNotMatch(text, /Sup3rSecret|AbC123/);
  assert.doesNotMatch(text, /Firebase:/, "Firebase error text is never surfaced");
});

function fakeApply(...outcomes) {
  const calls = [];
  return {
    calls,
    deps: {
      applyCode: async (code) => {
        calls.push(code);
        const next = outcomes.shift();
        if (next) throw authError(next);
      },
    },
  };
}

test("verify: nothing is applied until verify is called, then once only", async () => {
  const auth = fakeApply();
  const flow = createVerifyFlow(auth.deps, CODE);
  assert.deepEqual(auth.calls, [], "creating the flow (page load) applies nothing");
  assert.deepEqual(await flow.verify(), {state: "success"});
  assert.deepEqual(auth.calls, [CODE]);
  assert.deepEqual(await flow.verify(), {state: "ignored"});
  assert.equal(auth.calls.length, 1);
});

test("verify: a double press while applying sends one request", async () => {
  let release;
  const calls = [];
  const flow = createVerifyFlow({
    applyCode: (code) => {
      calls.push(code);
      return new Promise((resolve) => (release = resolve));
    },
  }, CODE);
  const first = flow.verify();
  assert.deepEqual(await flow.verify(), {state: "ignored"});
  release();
  assert.deepEqual(await first, {state: "success"});
  assert.equal(calls.length, 1);
});

test("verify: expired, used, invalid and unknown errors end the flow", async () => {
  for (const [code, state] of [
    ["auth/expired-action-code", "expired"],
    ["auth/invalid-action-code", "invalid"],
    ["auth/user-disabled", "invalid"],
    ["auth/user-not-found", "invalid"],
    ["auth/weak-password", "error"],
    ["auth/unknown", "error"],
  ]) {
    const auth = fakeApply(code);
    const flow = createVerifyFlow(auth.deps, CODE);
    const result = await flow.verify();
    assert.deepEqual(result, {state}, code);
    assert.doesNotMatch(JSON.stringify(result), /AbC123|Firebase:/);
    assert.deepEqual(await flow.verify(), {state: "ignored"}, `${code}: no retry`);
    assert.equal(auth.calls.length, 1);
  }
});

test("verify: network and rate limits can be retried, never reported as success", async () => {
  const auth = fakeApply("auth/network-request-failed", "auth/too-many-requests", "auth/timeout");
  const flow = createVerifyFlow(auth.deps, CODE);
  assert.deepEqual(await flow.verify(), {state: "retry", message: MESSAGES.network});
  assert.deepEqual(await flow.verify(), {state: "retry", message: MESSAGES.rateLimited});
  assert.deepEqual(await flow.verify(), {state: "retry", message: MESSAGES.network});
  assert.deepEqual(await flow.verify(), {state: "success"});
  assert.equal(auth.calls.length, 4);
});

test("verify: a retry after a request that did get through reports a used link", async () => {
  const auth = fakeApply("auth/network-request-failed", "auth/invalid-action-code");
  const flow = createVerifyFlow(auth.deps, CODE);
  assert.equal((await flow.verify()).state, "retry");
  assert.deepEqual(await flow.verify(), {state: "invalid"});
});
