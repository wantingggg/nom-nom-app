# Nom Nom email verification page (Firebase Hosting)

> **Status: live since 2026-12-18 16:06 MYT.** Hosting release `1797581181332000`, version `757bba949dded2f2`. The owner reviewed it on the temporary `auth-verify` preview, which has been deleted along with its authorised domain. A real email on the live site, and reopening a used real link, have not been recorded yet.

The verification email keeps Firebase's own mechanism. Only the page that opens in the browser is branded. There is no email OTP, deep link, Universal Link or new authentication system.

## Why no Firebase setting changes

- **One Action URL for every template.** Firebase uses a single Action URL for all of a project's email templates.
- **Already pointing at Nom Nom.** A read-only check on 2026-12-18 showed `notification.sendEmail.callbackUri` is `https://nom-nom-cp2.web.app/auth/action`, the same page as password reset. Verification links therefore already arrive at this page.
- **What changed.** Only what the page does with `mode=verifyEmail`.
- **Untouched:** templates, authorised domains, Auth settings, Firestore Rules, Cloud Functions and the Flutter app.

## User flow

1. The user registers in the app, or logs in unverified and taps **Resend verification email**.
2. The user taps the link in the email. **Verify your email** opens with a **Verify Email** button.
3. Firebase is called only when the user presses the button. Opening the page sends nothing, so an email security scanner that opens the link cannot use the code up.
4. The page shows **Email verified**: return to the Nom Nom app and log in.
5. Login's existing `emailVerified` check lets the user through, as before.

## How it works

- **`parseAction`** (`action-core.js`) returns `{kind: "verify", code}` for `mode=verifyEmail` with a well-formed code.
  - The same strict checks as reset apply: duplicated parameters, the forwarding marker and malformed codes all show **invalid**.
  - `continueUrl`, `apiKey`, `lang` and everything else in the link are ignored.
- **`createVerifyFlow`** (`action-core.js`) is the state machine. It calls `applyCode` only from `verify()`.
- **`setupVerify`** (`action.js`) runs as soon as the page opens a verification link:
  - It shows the button and does nothing else.
  - On click, the button is disabled and shows a spinner (`aria-busy`). Only then does the page load the self-hosted SDK (in-memory persistence) and call `applyActionCode`.
- **Address bar.** The code is removed from the address bar and history before anything else, as for reset.
- **Mascot.** `pageFlow` picks the mascot and icon: `nom_nom_mascot_verify_email.svg` for verification, `nom_nom_mascot_forgot_password.svg` otherwise. It has no effect on what a link may do. The green tick, `nom_nom_mascot_email_verified.png`, replaces the verification mascot only after `applyActionCode` succeeds.
- **Other actions unchanged.**
  - `resetPassword` is still handled on this page.
  - `verifyAndChangeEmail`, `recoverEmail` and `revertSecondFactorAddition` are still forwarded to Firebase's default handler with the allowlisted query and loop marker.

### Results

| What happens | Page shows | Button again? |
|---|---|---|
| Code applied | **Email verified**, return to the app and log in | No (flow ends) |
| `expired-action-code` | **This link has expired**: log in and tap Resend verification email | No |
| `invalid-action-code`, `user-disabled`, `user-not-found` | **This link can’t be used**: if already verified, log in; otherwise resend | No |
| Network error, timeout, or the SDK failing to load | Banner: "We couldn't reach Nom Nom…" | Yes |
| `too-many-requests`, `quota-exceeded` | Banner: "Too many attempts…" | Yes |
| Anything else | **Something went wrong**: we couldn’t confirm it was verified; log in, and resend if asked | No |

Notes on these results:
- **Used or invalid links.** Without signing the user in, the page cannot tell a used link from an invalid one, so the wording covers both. Disabled and deleted accounts get the same reply, so the page doesn't reveal whether an account exists.
- **No false success.** The page never reports success it didn't receive. If a request reached Firebase but the reply was lost, the retry reports the link as used, and the page says to log in.
- **Unknown errors.** These end the flow rather than retrying, because the code may already have been used.
- **Refresh or broken link.** Both show **This link can’t be used** with the verification wording and mascot. Only the flow's name (never the code) is kept in the history entry for this.

## Security and privacy

- **Same protections as the reset page.** Trusted project config only, in-memory persistence, no logging or storage, fixed text only (no `error.message`), and the same CSP and headers.
- **Nothing exposed.** No sign-in, no email lookup (`checkActionCode` is not used), so the page never shows or receives the email address.
- **No new dependencies or Firebase settings, and no extra cost.** `applyActionCode` is in the already-pinned SDK 13.5.0, and the CSP already allows `identitytoolkit.googleapis.com`. Each verification is one Auth API call, as before.

## Tests

| Command (in `nom-nom-api/hosting`) | Covers |
|---|---|
| `npm test` | Verify parsing, flow (nothing applied before `verify()`, single request on double press, retry after network/rate limit, end states, no code or Firebase text in results), and static checks (button markup, one `applyActionCode` call site inside the click handler, button disabled before the call) |
| `npm run test:emulators` | Real verify codes against the Auth emulator: applied only on verify, no sign-in, second use is invalid, resend behaviour. Headless Chrome: a verify link shows the button and sends nothing on load; page titles |

Password reset tests run in the same suites, unchanged.

**What the emulator cannot cover:**
- **Expiry:** the emulator never expires codes, so expiry is unit-tested with fakes.
- **Resend:** after a resend, the emulator still accepted the older link. Production may refuse it, and the page handles either.

## Deployment procedure (each step needs approval)

1. Preview channel. The CLI adds the preview domain to authorised domains automatically and removes it when the channel is deleted.
2. One test registration. Edit the link to the preview URL and check: the button, success, login, link reuse and a resent link.
3. Password reset regression, plus change-email forwarding.
4. Live deploy with `firebase deploy --only hosting --project nom-nom-cp2`.

**Rollback:** Firebase console → Hosting → Release history → version `0b64b862bf2cfcda` (2026-12-15) → Roll back. Verification links are then forwarded to Firebase's page again. No Firebase settings are involved.

## Known limitation, out of scope: verification is enforced only in the app

**Unchanged by this page; recorded here so it isn't mistaken for fixed.**

- **App only.** Only the app's Login screen checks `emailVerified`. No Firestore Rule or Cloud Function checks `request.auth.token.email_verified`.
- **Direct access.** An unverified account still holds a valid ID token. A client talking to Firebase directly, rather than through the app, could use anything the rules allow a signed-in user.
- **What this page changes.** Only how the verification link looks and behaves. It doesn't add or remove any enforcement.
- **Details and a possible future fix:** `nom-nom-mobile/docs/EMAIL_VERIFICATION.md`, "Known gap". Any fix needs its own review and approval.
