// Nom Nom email action page: DOM wiring. All decisions live in action-core.js.
// Nothing here logs, stores or displays the action code or the password.
import {
  TRUSTED_FIREBASE_CONFIG,
  createResetFlow,
  createVerifyFlow,
  pageFlow,
  parseAction,
  validatePasswords,
} from "./action-core.js";

const SDK = "/vendor/firebase/13.5.0";
const STATES = [
  "loading", "form", "success", "expired", "invalid", "rateLimited", "network",
  "error", "verify", "verified", "verifyExpired", "verifyInvalid", "verifyError",
];

const TITLES = {
  reset: "Reset your password · Nom Nom",
  verify: "Verify your email · Nom Nom",
};

const VERIFY_STATES = {
  success: "verified",
  expired: "verifyExpired",
  invalid: "verifyInvalid",
  error: "verifyError",
};

const $ = (id) => document.getElementById(id);

// Declared before the code below runs the page; reading it earlier would throw.
let sdk = null;

function show(state) {
  for (const name of STATES) $(`state-${name}`).hidden = name !== state;
  const heading = document.querySelector(`#state-${state} h1`);
  if (heading) heading.focus({preventScroll: true});
}

// Read the link, then take the query (and its code) out of the address bar
// and the current history entry before doing anything else.
const action = parseAction(window.location.search);
const flow = pageFlow(window.location.search, window.history.state?.flow);
if (window.location.search || window.location.hash) {
  // Only the flow's name is kept, so a refresh shows the right wording.
  window.history.replaceState({flow}, "", window.location.pathname);
}

if (TITLES[action.kind]) document.title = TITLES[action.kind];
$(`mascot-${flow}`).hidden = false;
if (flow === "verify") {
  document.querySelector("link[rel=icon]").href = $("mascot-verify").src;
}

if (action.kind === "forward") {
  window.location.replace(action.url);
} else if (action.kind === "reset") {
  runReset(action.code);
} else if (action.kind === "verify") {
  setupVerify(action.code);
} else {
  show(flow === "verify" ? "verifyInvalid" : "invalid");
}

/** Loads the SDK once; a failed load can be tried again. */
function loadSdk() {
  sdk ??= (async () => {
    const [{initializeApp}, authSdk] = await Promise.all([
      import(`${SDK}/firebase-app.js`),
      import(`${SDK}/firebase-auth.js`),
    ]);
    const app = initializeApp(TRUSTED_FIREBASE_CONFIG, "nom-nom-action");
    // In-memory only: nothing is written to IndexedDB, localStorage or cookies.
    const auth = authSdk.initializeAuth(app, {
      persistence: authSdk.inMemoryPersistence,
    });
    return {auth, authSdk};
  })().catch((error) => {
    sdk = null;
    throw error;
  });
  return sdk;
}

async function loadAuth() {
  const {auth, authSdk} = await loadSdk();
  return createResetFlow({
    verifyCode: (code) => authSdk.verifyPasswordResetCode(auth, code),
    confirmReset: (code, password) =>
      authSdk.confirmPasswordReset(auth, code, password),
  });
}

async function runReset(code) {
  show("loading");
  let flow;
  try {
    flow = await loadAuth();
  } catch {
    showRetry("network", () => runReset(code));
    return;
  }
  const begin = async () => {
    show("loading");
    const result = await flow.start(code);
    if (result.state === "form") {
      setupForm(flow, result.email);
    } else if (result.state === "network" || result.state === "rateLimited") {
      showRetry(result.state, begin);
    } else if (result.state !== "ignored") {
      show(result.state);
    }
  };
  await begin();
}

function showRetry(state, retry) {
  const button = $(`retry-${state}`);
  button.onclick = () => {
    button.onclick = null;
    retry();
  };
  show(state);
}

function setupForm(flow, maskedEmail) {
  const form = $("reset-form");
  const password = $("new-password");
  const confirm = $("confirm-password");
  const submit = $("submit-button");
  const banner = $("form-banner");
  let attempted = false;

  $("account-email").textContent = maskedEmail;
  $("account-line").hidden = !maskedEmail;

  for (const toggle of document.querySelectorAll("[data-toggle]")) {
    const input = $(toggle.dataset.toggle);
    toggle.addEventListener("click", () => {
      const reveal = input.type === "password";
      input.type = reveal ? "text" : "password";
      toggle.setAttribute("aria-pressed", String(reveal));
      toggle.setAttribute("aria-label", reveal ? "Hide password" : "Show password");
    });
  }

  const setError = (input, message) => {
    const slot = $(`${input.id}-error`);
    slot.textContent = message || "";
    slot.hidden = !message;
    input.setAttribute("aria-invalid", message ? "true" : "false");
    input.closest(".field").classList.toggle("has-error", Boolean(message));
  };

  const showErrors = (errors) => {
    setError(password, errors.password);
    setError(confirm, errors.confirm);
  };

  const revalidate = () => {
    if (attempted) showErrors(validatePasswords(password.value, confirm.value));
  };
  password.addEventListener("input", revalidate);
  confirm.addEventListener("input", revalidate);
  password.addEventListener("blur", () => {
    if (password.value) attempted = true;
    revalidate();
  });
  confirm.addEventListener("blur", () => {
    if (confirm.value) attempted = true;
    revalidate();
  });

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (submit.disabled) return;
    attempted = true;
    banner.hidden = true;
    submit.disabled = true;
    submit.setAttribute("aria-busy", "true");
    const result = await flow.submit(password.value, confirm.value);
    submit.disabled = false;
    submit.removeAttribute("aria-busy");

    if (result.state === "invalidInput") {
      showErrors(result.errors);
      (result.errors.password ? password : confirm).focus();
    } else if (result.state === "retry") {
      banner.textContent = result.message;
      banner.hidden = false;
    } else if (result.state !== "ignored") {
      password.value = "";
      confirm.value = "";
      show(result.state);
    }
  });

  show("form");
  password.focus();
}

// Nothing is sent to Firebase until the user presses Verify Email, so a
// scanner that opens the link cannot use up the code.
function setupVerify(code) {
  const button = $("verify-button");
  const banner = $("verify-banner");
  const flow = createVerifyFlow({
    applyCode: async (actionCode) => {
      let loaded;
      try {
        loaded = await loadSdk();
      } catch {
        // Nothing reached Firebase, so this is a connection problem to retry.
        throw {code: "auth/network-request-failed"};
      }
      await loaded.authSdk.applyActionCode(loaded.auth, actionCode);
    },
  }, code);

  button.addEventListener("click", async () => {
    if (button.disabled) return;
    banner.hidden = true;
    button.disabled = true;
    button.setAttribute("aria-busy", "true");
    const result = await flow.verify();
    button.removeAttribute("aria-busy");
    if (result.state === "retry") {
      button.disabled = false;
      banner.textContent = result.message;
      banner.hidden = false;
      button.focus();
    } else if (result.state !== "ignored") {
      if (result.state === "success") {
        $("mascot-verify").hidden = true;
        $("mascot-verified").hidden = false;
      }
      show(VERIFY_STATES[result.state]);
    }
  });

  show("verify");
}
