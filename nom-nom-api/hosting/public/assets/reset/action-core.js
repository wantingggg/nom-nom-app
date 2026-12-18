// Nom Nom email action page: pure logic only (no DOM, no SDK, no network).
//
// Security rules this module enforces:
// - The page always talks to Firebase with the project's own trusted config.
//   The `apiKey` in an incoming link is never used for that.
// - Email verification codes are applied only after the user presses
//   Verify Email, never on page load, so link scanners cannot use them up.
// - Other email actions are forwarded only to the fixed Firebase action
//   handler, with a rebuilt allowlisted query (no continueUrl, so no open
//   redirect) and a marker that stops forwarding loops.
// - Action codes and passwords never appear in messages or results, and Firebase
//   error text (error.message) is never shown.

export const TRUSTED_FIREBASE_CONFIG = Object.freeze({
  apiKey: "AIzaSyB6e_ihIIedWaOKjH5w8YYv8Tqyb-08JLs",
  authDomain: "nom-nom-cp2.firebaseapp.com",
  projectId: "nom-nom-cp2",
  appId: "1:34100791186:web:13a1db5fb12df3b410a34b",
});

/** This project's own public API keys (web, iOS, Android). */
export const PROJECT_API_KEYS = Object.freeze([
  "AIzaSyB6e_ihIIedWaOKjH5w8YYv8Tqyb-08JLs",
  "AIzaSyCOERSdxQd5iIfRcCFgcXxMfIi098gadK0",
  "AIzaSyDf1ZoQ8ZuppkNdhXkl4Z-P3rD93u9etg4",
]);

export const DEFAULT_ACTION_HANDLER =
  "https://nom-nom-cp2.firebaseapp.com/__/auth/action";

/** Added to forwarded links; a link that comes back with it is refused. */
export const FORWARD_MARKER = "nnForwarded";

/** Email actions the Nom Nom page hands to Firebase's own handler. */
export const FORWARDED_MODES = Object.freeze([
  "verifyAndChangeEmail",
  "recoverEmail",
  "revertSecondFactorAddition",
]);

/** Firebase Authentication's current minimum; no extra policy is added. */
export const MIN_PASSWORD_LENGTH = 6;

const CODE_PATTERN = /^[A-Za-z0-9_-]{16,1024}$/;
const LANG_PATTERN = /^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})?$/;
const SINGLE_VALUE_PARAMS = ["mode", "oobCode", "apiKey", "lang", FORWARD_MARKER];

/**
 * Reads an email action link's query string.
 * @param {string} search location.search, with or without "?"
 * @return {{kind: "reset"|"verify", code: string} |
 *   {kind: "forward", url: string} | {kind: "invalid"}}
 */
export function parseAction(search) {
  const params = new URLSearchParams(typeof search === "string" ? search : "");
  if (SINGLE_VALUE_PARAMS.some((name) => params.getAll(name).length > 1)) {
    return {kind: "invalid"};
  }
  if (params.has(FORWARD_MARKER)) return {kind: "invalid"};
  const mode = params.get("mode");
  const code = params.get("oobCode");
  if (!code || !CODE_PATTERN.test(code)) return {kind: "invalid"};
  if (mode === "resetPassword") return {kind: "reset", code};
  if (mode === "verifyEmail") return {kind: "verify", code};
  if (!FORWARDED_MODES.includes(mode)) return {kind: "invalid"};

  const incomingKey = params.get("apiKey");
  const apiKey = PROJECT_API_KEYS.includes(incomingKey) ?
    incomingKey : TRUSTED_FIREBASE_CONFIG.apiKey;
  const query = new URLSearchParams({mode, oobCode: code, apiKey});
  const lang = params.get("lang");
  if (lang && LANG_PATTERN.test(lang)) query.set("lang", lang);
  query.set(FORWARD_MARKER, "1");
  return {kind: "forward", url: `${DEFAULT_ACTION_HANDLER}?${query}`};
}

/**
 * Which flow's mascot, title and wording the page uses. Presentation only:
 * parseAction alone decides what a link may do.
 * @param {string} search location.search
 * @param {unknown} saved the flow kept in history.state, for a refresh after
 *   the query was removed from the address bar
 * @return {"verify"|"reset"}
 */
export function pageFlow(search, saved) {
  const mode = new URLSearchParams(search).get("mode");
  if (mode === null) return saved === "verify" ? "verify" : "reset";
  return mode === "verifyEmail" ? "verify" : "reset";
}

/**
 * Groups a Firebase error into a page state. Only `error.code` is read.
 * @param {unknown} error
 * @return {"expired"|"invalid"|"rateLimited"|"network"|"weakPassword"|"error"}
 */
export function classifyError(error) {
  const code = error && typeof error.code === "string" ? error.code : "";
  switch (code) {
  case "auth/expired-action-code":
    return "expired";
  case "auth/invalid-action-code":
  case "auth/user-disabled":
  case "auth/user-not-found":
    return "invalid";
  case "auth/too-many-requests":
  case "auth/quota-exceeded":
    return "rateLimited";
  case "auth/network-request-failed":
  case "auth/timeout":
  case "auth/internal-error":
    return "network";
  case "auth/weak-password":
  case "auth/password-does-not-meet-requirements":
    return "weakPassword";
  default:
    return "error";
  }
}

export const MESSAGES = Object.freeze({
  passwordRequired: "Enter a new password.",
  passwordTooShort: `Use at least ${MIN_PASSWORD_LENGTH} characters.`,
  confirmRequired: "Confirm your new password.",
  mismatch: "Passwords do not match.",
  weakPassword: "Choose a stronger password.",
  rateLimited: "Too many attempts. Please wait a few minutes and try again.",
  network: "We couldn't reach Nom Nom. Check your connection and try again.",
});

/**
 * Inline validation; mirrors Firebase's current rule without adding policy.
 * @param {string} password
 * @param {string} confirm
 * @return {{password?: string, confirm?: string}}
 */
export function validatePasswords(password, confirm) {
  const errors = {};
  if (!password) errors.password = MESSAGES.passwordRequired;
  else if (password.length < MIN_PASSWORD_LENGTH) {
    errors.password = MESSAGES.passwordTooShort;
  }
  if (!confirm) errors.confirm = MESSAGES.confirmRequired;
  else if (password !== confirm) errors.confirm = MESSAGES.mismatch;
  return errors;
}

/**
 * Shows enough of the account email to recognise it: "a•••@example.com".
 * @param {unknown} email
 * @return {string}
 */
export function maskEmail(email) {
  if (typeof email !== "string") return "";
  const at = email.lastIndexOf("@");
  if (at < 1 || at === email.length - 1) return "";
  return `${email[0]}•••${email.slice(at)}`;
}

/**
 * The reset state machine. `verifyCode` and `confirmReset` wrap Firebase's
 * verifyPasswordResetCode and confirmPasswordReset; nothing signs the user in.
 * @param {{verifyCode: function(string): Promise<string>,
 *   confirmReset: function(string, string): Promise<void>}} deps
 * @return {{start: function(string): Promise<object>,
 *   submit: function(string, string): Promise<object>}}
 */
export function createResetFlow({verifyCode, confirmReset}) {
  let code = null;
  let busy = false;
  let done = false;

  return {
    async start(nextCode) {
      if (busy || done) return {state: "ignored"};
      busy = true;
      try {
        const email = await verifyCode(nextCode);
        code = nextCode;
        return {state: "form", email: maskEmail(email)};
      } catch (error) {
        const kind = classifyError(error);
        return {state: kind === "weakPassword" ? "error" : kind};
      } finally {
        busy = false;
      }
    },

    async submit(password, confirm) {
      if (busy || done || code === null) return {state: "ignored"};
      const errors = validatePasswords(password, confirm);
      if (errors.password || errors.confirm) return {state: "invalidInput", errors};
      busy = true;
      try {
        await confirmReset(code, password);
        done = true;
        code = null;
        return {state: "success"};
      } catch (error) {
        const kind = classifyError(error);
        if (kind === "weakPassword") {
          return {state: "invalidInput", errors: {password: MESSAGES.weakPassword}};
        }
        if (kind === "rateLimited" || kind === "network") {
          return {state: "retry", message: MESSAGES[kind]};
        }
        code = null;
        done = true;
        return {state: kind};
      } finally {
        busy = false;
      }
    },
  };
}

/**
 * The email verification flow. `applyCode` wraps Firebase's applyActionCode
 * and is called only from `verify`, which the page runs when the user presses
 * Verify Email. Nothing signs the user in.
 *
 * - Success, an expired link, a used or invalid link, and unknown errors end
 *   the flow: pressing again does nothing.
 * - A network failure or rate limit keeps the button for another try. If the
 *   first try did reach Firebase, the retry reports the link as used, and the
 *   page tells the user to log in; it never claims success it didn't see.
 * @param {{applyCode: function(string): Promise<void>}} deps
 * @param {string} code
 * @return {{verify: function(): Promise<object>}}
 */
export function createVerifyFlow({applyCode}, code) {
  let busy = false;
  let done = false;

  return {
    async verify() {
      if (busy || done) return {state: "ignored"};
      busy = true;
      try {
        await applyCode(code);
        done = true;
        return {state: "success"};
      } catch (error) {
        const kind = classifyError(error);
        if (kind === "rateLimited" || kind === "network") {
          return {state: "retry", message: MESSAGES[kind]};
        }
        done = true;
        return {state: kind === "expired" || kind === "invalid" ? kind : "error"};
      } finally {
        busy = false;
      }
    },
  };
}
