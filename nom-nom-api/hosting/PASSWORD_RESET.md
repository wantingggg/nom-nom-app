# Nom Nom password reset page (Firebase Hosting)

> **Current status (2026-12-15): temporary fallback to Firebase's default page.**
> - **Page deployed, not linked yet.** The branded page is live at `https://nom-nom-cp2.web.app/auth/action` (release `1797264577631000`) and fully tested. Reset emails still link to Firebase's default page, `https://nom-nom-cp2.firebaseapp.com/__/auth/action`. The page is harmless meanwhile, because nothing points to it.
> - **Why.** The action URL couldn't be changed. The Auth admin API returned 400 `EMAIL_TEMPLATE_UPDATE_NOT_ALLOWED`, and the console showed "An error occurred when updating action URL."
>   - A read-only investigation ruled out IAM (owner, `firebaseauth.configs.update` granted), authorised domains and the URL itself.
>   - It is a server-side Firebase restriction on email-template changes for this project. Other developers report the same thing, and it isn't documented.
>   - Identity Platform, custom SMTP and a custom sender domain were deliberately not used.
> - **Pending.** The owner has filed a Firebase Support ticket asking for a custom action URL on the project's own Hosting domain.
> - **App.** The app needs no rebuild to switch. It calls `sendPasswordResetEmail` without `ActionCodeSettings`, so links always follow the project's action URL. The Check your email screen uses neutral wording ("on the password reset page in your browser"), which is correct for both pages.
> - **Once Support lifts the restriction:**
>   1. Save `https://nom-nom-cp2.web.app/auth/action` in the console (step 3 below).
>   2. Verify `callbackUri` read-only.
>   3. Run the compatibility tests, with test accounts and approval for each email.
> - **Preview cleanup.** `reset-preview` was deleted on 2026-12-15. The CLI removed its domain from authorised domains automatically, leaving exactly `localhost`, `nom-nom-cp2.firebaseapp.com` and `nom-nom-cp2.web.app`. That line was the only Auth config difference.

Nom Nom handles password reset emails on its own branded page instead of Firebase's default page. There are no Cloud Functions, no Firestore storage, no custom URL schemes and no Universal Links.

**User flow:**

1. Login → Forgot password → enter email.
2. The app shows **Check your email**.
3. The user taps the link in the email, which opens `https://nom-nom-cp2.web.app/auth/action` in the browser.
4. The user enters and confirms a new password and sees **Password reset successful**.
5. The user switches back to the Nom Nom app by hand and logs in.

The page cannot open the app itself, because the app has no URL scheme and the Personal Team signing rules out Universal Links.

## Files

| Path | Purpose |
|---|---|
| `firebase.json` → `hosting` | Public folder, clean URLs, security headers. No rewrites or redirects |
| `public/auth/action.html` | Markup for every page state: loading, form, success, expired, invalid, rate-limited, network error, unexpected error |
| `public/assets/reset/action-core.js` | Pure logic: link parsing, forwarding, error mapping, validation, the reset state machine |
| `public/assets/reset/action.js` | DOM wiring only |
| `public/assets/reset/reset.css`, `nom_nom_mascot_reset.svg`, `assets/fonts/RobotoCondensed-ExtraBold.ttf` | App colours, mascot and title font |
| `public/vendor/firebase/13.5.0/` | Self-hosted Firebase JS SDK 13.5.0 (`@firebase/app` 0.16.8, `@firebase/auth` 1.13.12). `firebase-app.js` is byte-identical to `https://www.gstatic.com/firebasejs/13.5.0/`. `firebase-auth.js` differs only in its import of `firebase-app.js`, rewritten to `./firebase-app.js`. The hashes are pinned in `test/unit/static.test.mjs` |
| `public/404.html` | Branded not-found page; `/` also returns it |
| `test/` | Unit tests, Auth and Hosting emulator tests, and a headless Chrome smoke test |

App side, in `nom-nom-mobile`:
- **`forgot_password_screen.dart`:** calls `AuthService.sendPasswordReset`, with a loading state and inline errors.
- **`check_email_screen.dart`:**
  - neutral wording
  - browser instructions
  - Resend with a 60-second cooldown
  - Back to Login
- **`auth_service.dart`:** treats `user-not-found` as sent.
- **Removed:** the mock 6-digit code and new-password screens.

## How the page works

1. **Read the link, then clear it.** `parseAction` reads the query string. The page then removes the query from the address bar and the current history entry with `history.replaceState`, before any network request.
2. **`mode=resetPassword`:**
   - The page loads the self-hosted SDK.
   - It starts Auth with the project's trusted web config and `inMemoryPersistence`, so nothing is written to IndexedDB, localStorage or cookies.
   - It calls `verifyPasswordResetCode` and shows the form with the account email masked (`p•••@example.com`).
   - On submit it calls `confirmPasswordReset`. The page never signs the user in.
3. **`verifyEmail`, `verifyAndChangeEmail`, `recoverEmail`, `revertSecondFactorAddition`:**
   - The page forwards with `location.replace` to the fixed handler `https://nom-nom-cp2.firebaseapp.com/__/auth/action`.
   - The query is rebuilt from an allowlist: `mode`, `oobCode`, `apiKey`, a validated `lang`, and `nnForwarded=1`.
   - `continueUrl`, `tenantId` and every other parameter are dropped, so the page can't be used as an open redirect.
   - A link that arrives with `nnForwarded` is refused, which stops forwarding loops.
4. **Anything else** shows the **invalid** state. That covers a missing or malformed code, duplicated parameters, `signIn` (email-link sign-in, which the app doesn't use) and unknown modes.

### Page states

| Firebase error code | State shown |
|---|---|
| `expired-action-code` | Expired. Request a new link in the app |
| `invalid-action-code`, `user-disabled`, `user-not-found` | Invalid ("used already or incomplete"). These are deliberately combined so the page doesn't reveal whether an account exists |
| `too-many-requests`, `quota-exceeded` | Rate limited, with Try again (on the form: a banner, and the form is kept) |
| `network-request-failed`, `timeout`, `internal-error`, or the SDK failing to load | Network error, with Try again |
| `weak-password` | Inline password error |
| anything else | "Something went wrong. Your password was not changed." |

After success, or after an expired or invalid reply to a submit, the flow ends. Pressing the button again, or reusing the link, does nothing.

### Security and privacy

- **Firebase config.** The page always uses `TRUSTED_FIREBASE_CONFIG`, the web app config from `firebase_options.dart`; a unit test keeps them in sync. It never uses the `apiKey` from an incoming link.
- **Forwarded API key.** The page keeps the incoming `apiKey` only if it is one of this project's three keys, which preserves today's behaviour exactly. Otherwise it uses the web key.
- **No leaks.** Our scripts contain no logging, storage, `innerHTML`, `fetch` or analytics, and show only fixed text. Firebase error text (`error.message`) is never displayed. Static tests enforce all of this.
- **The form can't send passwords anywhere.** Its `<input>`s have no `name` attribute, and the CSP sets `form-action 'none'`. If the script failed to load, the browser still could not submit the passwords.
- **Headers on every response:**
  - **CSP:** `default-src 'none'`; `script-src`, `style-src`, `img-src` and `font-src` are `'self'`. `connect-src` allows only `https://identitytoolkit.googleapis.com` and `https://securetoken.googleapis.com`. `base-uri`, `form-action`, `frame-ancestors` and `object-src` are `'none'`.
  - `Referrer-Policy: no-referrer`
  - `X-Frame-Options: DENY`
  - `X-Content-Type-Options: nosniff`
  - `Cross-Origin-Opener-Policy` and `Cross-Origin-Resource-Policy: same-origin`
  - `Permissions-Policy`
  - HSTS
  - `X-Robots-Tag: noindex`
- **Caching:** HTML is `Cache-Control: no-store`; `/assets/**` is cached for one hour; `/vendor/**` is immutable.
- **Password rule:** the page checks only that the password is non-empty, at least 6 characters (Firebase's current minimum), and that the confirmation matches. No new complexity policy is added; registration and the server-side policy are unchanged.
- **Email enumeration protection (Auth, already on):** Firebase reports success for unknown addresses. The app also treats `user-not-found` as sent, and the Check your email screen always says "If an account exists for …". Resend has a 60-second cooldown on top of Firebase's own rate limits.

## API key assessment (read-only, 2026-12-14)

| Key | Application restriction | API restriction | Used by |
|---|---|---|---|
| Browser key (auto created by Firebase), the web `apiKey` | **None** | Firebase API set, including `identitytoolkit` and `securetoken` | This page's own Auth calls |
| iOS key (auto created by Firebase) | iOS bundle `com.example.nomNomMobile` | Firebase API set | The app. Reset and verify emails requested from the iPhone carry this key |
| Android key (auto created by Firebase) | Android apps | Firebase API set | Android build |

**Why the page uses the web key:** the iOS key only accepts requests from the iOS app, so a browser page must not depend on it. Forwarded emails keep their original key and therefore behave exactly as they do today.

**Recommendation (needs approval, not done):** add an HTTP-referrer restriction to the browser key for:
- `https://nom-nom-cp2.web.app/*`
- `https://nom-nom-cp2.firebaseapp.com/*`
- any local development origins still in use

Check first that no Flutter web or local tooling needs the key from other origins.

## Deployment procedure (each step needs approval)

**Preconditions:**
- `firebase --version` is 15.23.0.
- All tests below pass.
- `firebase.json` has the `hosting` block. The `functions` block is unchanged.

1. **Preview channel (live site and functions untouched).**
   ```
   cd nom-nom-api
   firebase hosting:channel:deploy reset-preview --expires 2d --project nom-nom-cp2
   ```
   - With a **test account**, request a reset in the app.
   - In the email, replace `https://nom-nom-cp2.firebaseapp.com/__/auth/action` with `<preview URL>/auth/action`, keeping the query, and open it.
   - Run checks 1–3 and 7 of the compatibility tests below.
   **Done 2026-12-14.**
   - **Channel:** `reset-preview` at `https://nom-nom-cp2--reset-preview-0qwzwsqm.web.app`, expiring 2026-12-16 15:30 UTC.
   - **Production untouched:** the live channel still has no release, and the functions are unchanged.
   - **Side effect:** the CLI automatically added `nom-nom-cp2--reset-preview-0qwzwsqm.web.app` to Authentication → **Authorized domains**. The page doesn't need it; it is kept, as decided, until preview testing ends.
   - **Cleanup:**
     - Delete the channel (`firebase hosting:channel:delete reset-preview --project nom-nom-cp2`) or let it expire. *Done 2026-12-15: deleted. The domain was removed automatically and verified read-only.*
     - Confirm the domain has gone from authorized domains. The expected list is `localhost`, `nom-nom-cp2.firebaseapp.com`, `nom-nom-cp2.web.app`.
     - If the domain is still there, remove it in the console (separate approval).
   - **Test email:** one reset email was sent to the owner's test account at 2026-12-14 15:39:54 UTC. The owner tests it by hand.
   - **Result:** the owner reset the password on the preview page.
     - Read-only `accounts:lookup`: `passwordUpdatedAt` and `validSince` moved from 2026-10-19 15:07:38 UTC to 2026-12-14 15:52:15 UTC, about 12 minutes after the email was sent.
     - `validSince` moving means Firebase revoked the account's existing sessions, as expected.
     - The account is still verified and enabled.
     - Signing in with the new password and the old one being rejected are deferred to the final iOS test, because the Personal Team provisioning profile had expired.
2. **Live Hosting deploy.** Always name the target; a plain `firebase deploy` would also deploy functions.
   ```
   firebase deploy --only hosting --project nom-nom-cp2
   ```
   Then check `https://nom-nom-cp2.web.app/auth/action`: invalid state, headers, and assets returning 200.

   **Done 2026-12-15.** Live release `1797264577631000`, version `0b64b862bf2cfcda`.
   - **Files:** every page, asset and vendor file is byte-identical to the tested preview and the local build. All security headers and the CSP are present, and unknown paths return the branded 404.
   - **Real Chrome, using fake codes:**
     - A reset link reaches Firebase Auth and shows **invalid**.
     - A missing code, the loop marker and `mode=signIn` show **invalid**.
     - `verifyEmail` forwards to `https://nom-nom-cp2.firebaseapp.com/__/auth/action` with only `mode`, `oobCode`, the project `apiKey`, `lang` and `nnForwarded`; `continueUrl` is dropped.
   - **Unchanged:** the 13 functions, the Auth config (including authorized domains, which still holds the preview domain) and the API keys.
3. **Authentication setting (console).**
   - Go to Authentication → Templates → Password reset → edit → **Customize action URL**, and set it to `https://nom-nom-cp2.web.app/auth/action`.
   - Before saving, record the current value. On 2026-12-14 it was the default, `https://nom-nom-cp2.firebaseapp.com/__/auth/action`.
   - **This one URL applies to every email template:** verify email, change email, recover email and 2-step undo. That is why the page forwards non-reset actions.
   - **Console only.** On 2026-12-15 the Auth admin API refused `PATCH config?updateMask=notification.sendEmail.callbackUri` with `EMAIL_TEMPLATE_UPDATE_NOT_ALLOWED`. On a standard Firebase Auth project (not Identity Platform), the action URL and templates can only be changed in the console. A read-back confirmed nothing changed.
   - **Verify after any change (read-only):** `GET https://identitytoolkit.googleapis.com/admin/v2/projects/nom-nom-cp2/config`, then check `notification.sendEmail.callbackUri`. Diff the rest of the config against a copy saved before the change.
   - **Rollback:**
     1. Console → Authentication → Templates → any template → edit (pencil) → **Customize action URL**.
     2. Set it to `https://nom-nom-cp2.firebaseapp.com/__/auth/action`, or clear it to restore the default, and save.
     3. Verify `callbackUri` read-only as above.

     Links already sent keep pointing at `web.app` and still work while the site is live.
4. Run all the compatibility tests below.
5. *(Optional, separate approval.)* Set the templates' sender name and subject to "Nom Nom".

## Compatibility tests (production, test accounts only)

1. **Reset happy path:** Forgot password → email → branded page → new password → success. Log in with the new password works; the old password fails.
2. **Used link:** open the same link again and expect the **invalid** state.
3. **Expired link:** a link older than its lifetime (about an hour for password reset) shows **expired**.
4. **Superseded link:** request two resets and use the older link. Expect **invalid** or **expired**, depending on Firebase.
5. **Sign-up verification:** sign up, open the verify link, and expect it to be forwarded to Firebase's page and succeed. Logging in then works.
6. **Change email (Personal Information):** open the confirmation link at the new address and expect forwarding and the email to change.
   - The old address receives an undo (`recoverEmail`) link. Open it, expect forwarding, and the email reverts.
   - This step also confirms that Firebase's handler accepts the extra `nnForwarded` parameter.
7. **Browser and device checks:**
   - iPhone Safari and Gmail's in-app browser
   - desktop Chrome
   - show/hide toggles, inline errors, rate limiting after repeated attempts
   - no console CSP errors (check in desktop DevTools)
8. **In the app:**
   - neutral wording for an unknown address
   - resend cooldown
   - Back to Login
   - log in afterwards with the new password

## Rollback

| Problem | Action |
|---|---|
| Any email action misbehaves | Reset **Customize action URL** to the default, `https://nom-nom-cp2.firebaseapp.com/__/auth/action`. New emails go straight back to Firebase's page. Links already sent still point at `web.app` and keep working while the site stays deployed |
| A bad page release | Firebase console → Hosting → Release history → **Roll back** to the previous release, or redeploy the previous commit with `--only hosting` |
| Removing the site | Only after the action URL has been reverted. Keep the site live for at least 7 days so outstanding links still forward, then run `firebase hosting:disable --project nom-nom-cp2` |
| App | The app only sends the email, so it works with either handler. Reverting the app commit restores the old (mock) screens and isn't needed for a Hosting rollback |

## Tests

```
cd nom-nom-api/hosting
npm ci                   # @firebase/app + @firebase/auth, pinned for the emulator tests
npm test                 # unit + static tests
npm run test:emulators   # Auth + Hosting emulators (demo-nomnom-reset, ports 19099/15005) and headless Chrome
```

```
cd nom-nom-mobile
flutter test test/screens/auth/password_reset_test.dart
```

**What the emulator tests can't cover:**
- **Expiry:** the emulator never expires codes, so expiry is unit-tested with fakes.
- **`recoverEmail`:** the emulator issues no recover link, so it is unit-tested and covered by production test 6.
- **The real browser path:** the headless Chrome test blocks every non-local host. It proves the self-hosted SDK loads under the CSP and that an unreachable Auth API shows the network state. The successful browser path is covered by the preview-channel test.

## Known limitations

- **No return to the app:** the page cannot open the app, so users switch back themselves.
- **Unbranded forwarded pages:** forwarded actions (verify, change and recover email) still use Firebase's default page.
- **Password rule:** the 6-character minimum is Firebase's server rule. The page only mirrors it.
- **Email wording:** the email text itself is still Firebase's default template.
