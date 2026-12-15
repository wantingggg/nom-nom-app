// End-to-end reset logic against the Firebase Auth emulator, using the same
// SDK versions as the vendored 13.5.0 files. No real email is sent.
import assert from "node:assert/strict";
import {test} from "node:test";

import {deleteApp, initializeApp} from "@firebase/app";
import {
  applyActionCode,
  confirmPasswordReset,
  connectAuthEmulator,
  createUserWithEmailAndPassword,
  inMemoryPersistence,
  initializeAuth,
  sendEmailVerification,
  sendPasswordResetEmail,
  signInWithEmailAndPassword,
  signOut,
  verifyBeforeUpdateEmail,
  verifyPasswordResetCode,
} from "@firebase/auth";

import {
  DEFAULT_ACTION_HANDLER,
  TRUSTED_FIREBASE_CONFIG,
  classifyError,
  createResetFlow,
  parseAction,
} from "../../public/assets/reset/action-core.js";

const PROJECT = "demo-nomnom-reset";
const EMULATOR = "http://127.0.0.1:19099";
let appCount = 0;

function newAuth() {
  const app = initializeApp({apiKey: "fake-api-key", projectId: PROJECT}, `app-${appCount++}`);
  const auth = initializeAuth(app, {persistence: inMemoryPersistence});
  connectAuthEmulator(auth, EMULATOR, {disableWarnings: true});
  return {app, auth};
}

async function oobLink(email, requestType) {
  const response = await fetch(`${EMULATOR}/emulator/v1/projects/${PROJECT}/oobCodes`);
  const {oobCodes} = await response.json();
  const matches = oobCodes.filter((c) => c.email === email && c.requestType === requestType);
  assert.ok(matches.length, `${requestType} link for ${email}`);
  return new URL(matches.at(-1).oobLink);
}

function pageFlow(auth) {
  return createResetFlow({
    verifyCode: (code) => verifyPasswordResetCode(auth, code),
    confirmReset: (code, password) => confirmPasswordReset(auth, code, password),
  });
}

test.before(async () => {
  await fetch(`${EMULATOR}/emulator/v1/projects/${PROJECT}/accounts`, {method: "DELETE"});
});

test("reset link: verify, confirm, no sign-in, link single-use, new password works", async () => {
  const user = newAuth();
  const page = newAuth();
  const email = "reset-user@example.com";
  await createUserWithEmailAndPassword(user.auth, email, "old-pass-1");
  await signOut(user.auth);

  await sendPasswordResetEmail(user.auth, email);
  const link = await oobLink(email, "PASSWORD_RESET");
  const action = parseAction(link.search);
  assert.equal(action.kind, "reset");
  assert.equal(action.code, link.searchParams.get("oobCode"));

  const flow = pageFlow(page.auth);
  assert.deepEqual(await flow.start(action.code), {state: "form", email: "r•••@example.com"});
  assert.equal((await flow.submit("new-pass-1", "other")).state, "invalidInput");
  assert.deepEqual(await flow.submit("new-pass-1", "new-pass-1"), {state: "success"});
  assert.equal(page.auth.currentUser, null, "the page never signs the user in");

  // The same link again (fresh page load) is refused before any form appears.
  assert.deepEqual(await pageFlow(newAuth().auth).start(action.code), {state: "invalid"});

  await assert.rejects(signInWithEmailAndPassword(user.auth, email, "old-pass-1"));
  const signedIn = await signInWithEmailAndPassword(user.auth, email, "new-pass-1");
  assert.equal(signedIn.user.email, email);
  await Promise.all([deleteApp(user.app), deleteApp(page.app)]);
});

test("server-side weak password and garbage codes map to page states", async () => {
  const user = newAuth();
  const email = "weak@example.com";
  await createUserWithEmailAndPassword(user.auth, email, "old-pass-1");
  await sendPasswordResetEmail(user.auth, email);
  const code = (await oobLink(email, "PASSWORD_RESET")).searchParams.get("oobCode");
  const error = await confirmPasswordReset(user.auth, code, "123").catch((e) => e);
  assert.equal(classifyError(error), "weakPassword");
  assert.deepEqual(await pageFlow(user.auth).start("AAAAAAAAAAAAAAAAAAAAAAAA"), {state: "invalid"});
  await deleteApp(user.app);
});

test("unknown email: Firebase reply is one the app treats as sent", async () => {
  const user = newAuth();
  const outcome = await sendPasswordResetEmail(user.auth, "nobody-here@example.com")
    .then(() => "sent", (e) => e.code);
  // Production has enumeration protection (always "sent"); the emulator may
  // answer user-not-found, which AuthService.sendPasswordReset also treats as sent.
  assert.ok(["sent", "auth/user-not-found"].includes(outcome), outcome);
  await deleteApp(user.app);
});

test("verify-email and change-email links forward with a code Firebase accepts", async (t) => {
  const user = newAuth();
  const handler = newAuth();
  const email = "verify@example.com";
  const {user: account} = await createUserWithEmailAndPassword(user.auth, email, "pass-word-1");
  await sendEmailVerification(account);

  const forwardOf = async (address, type, mode) => {
    const link = await oobLink(address, type);
    const action = parseAction(link.search);
    assert.equal(action.kind, "forward", type);
    const target = new URL(action.url);
    assert.equal(`${target.origin}${target.pathname}`, DEFAULT_ACTION_HANDLER);
    assert.equal(target.searchParams.get("mode"), mode);
    assert.equal(target.searchParams.get("oobCode"), link.searchParams.get("oobCode"));
    // The emulator's "fake-api-key" is not a project key, so the trusted key is used.
    assert.equal(target.searchParams.get("apiKey"), TRUSTED_FIREBASE_CONFIG.apiKey);
    return target.searchParams.get("oobCode");
  };

  // Apply the forwarded code the way Firebase's own handler does.
  await applyActionCode(handler.auth, await forwardOf(email, "VERIFY_EMAIL", "verifyEmail"));
  await account.reload();
  assert.equal(account.emailVerified, true);

  const newEmail = "verify-new@example.com";
  await verifyBeforeUpdateEmail(account, newEmail);
  await applyActionCode(handler.auth,
    // The emulator files this code under the current (old) address.
    await forwardOf(email, "VERIFY_AND_CHANGE_EMAIL", "verifyAndChangeEmail"));
  const relogin = await signInWithEmailAndPassword(user.auth, newEmail, "pass-word-1");
  assert.equal(relogin.user.email, newEmail);

  const codes = await (await fetch(`${EMULATOR}/emulator/v1/projects/${PROJECT}/oobCodes`)).json();
  if (codes.oobCodes.some((c) => c.email === email && c.requestType === "RECOVER_EMAIL")) {
    await applyActionCode(handler.auth, await forwardOf(email, "RECOVER_EMAIL", "recoverEmail"));
    const back = await signInWithEmailAndPassword(user.auth, email, "pass-word-1");
    assert.equal(back.user.email, email);
  } else {
    t.diagnostic("emulator issued no RECOVER_EMAIL link; recoverEmail forwarding is covered by unit tests");
  }
  await Promise.all([deleteApp(user.app), deleteApp(handler.app)]);
});
