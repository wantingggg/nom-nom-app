# Email verification

How Nom Nom asks users to verify their email address, what the app checks, and
the known gap on the backend.

## Flow in the app

1. **Sign up** (`SignupScreen` → `AuthService.signUp`).
   - Firebase creates the account and the app sets the display name. If either
     step fails, the user stays on Register with an error.
   - The app then asks Firebase to send the verification email. This result
     is reported separately (`SignUpResult.verificationEmailRequested`): a
     failed request does not hide that the account now exists.
   - The starting food preferences are saved. A failure here does not stop the
     flow.
   - The app opens **Verify your email**:
     - request accepted: "We have sent a verification link to …", with the
       60-second resend cooldown already running.
     - request failed: "Your account has been created, but we could not send
       the verification email to …", with Resend available immediately.
   - The Sign Up button shows a spinner and ignores further taps while the
     request is in progress.
2. **Log in with an unverified email** (`LoginScreen`).
   - After signing in, the app reloads the user. If `emailVerified` is false,
     it opens **Verify your email** with wording that does not claim a new
     email was sent. Nothing is sent automatically; Resend is available
     immediately.
3. **Verify your email** (`VerifyEmailScreen`).
   - Opening the screen never sends an email. Only **Resend verification
     email** does, through `AuthService.resendEmailVerification()` for the
     signed-in user.
   - Resend shows a spinner, ignores repeat taps and, after a successful
     request, waits 60 seconds before it can be used again. Firebase errors
     (for example `too-many-requests`) are shown and do not start the
     cooldown.
   - **Back to Login**, the back arrow and system back all sign the
     unverified session out and return to Login, leaving only the first route
     (Splash) below it.
4. **After verifying** in the browser, the user logs in again. Login's existing
   `emailVerified` check lets them through.
   - **Browser page.** The verification link opens Nom Nom's branded page,
     which applies the link only after the user presses **Verify Email**. See
     `nom-nom-api/hosting/EMAIL_VERIFICATION_PAGE.md`.
   - **Status.** Live since 2026-12-18.
   - **App code.** No app change was needed.

A successful Firebase request means Firebase accepted it. It is not proof that
the email reached the inbox.

## Delivery configuration (read on 2026-12-15, not changed)

- Sending method: Firebase's default sender. No custom domain is set up
  (`customDomainState: NOT_STARTED`), so mail comes from the project's
  `firebaseapp.com` address.
- Verification template: sender name "Nom Nom", subject
  "Verify your email for %APP_NAME%", body contains `%LINK%`.
- Action URL: the default Firebase handler on `nom-nom-cp2.firebaseapp.com`.
  Superseded: a read-only check on 2026-12-18 showed it is now
  `https://nom-nom-cp2.web.app/auth/action`, the Nom Nom page shared with
  password reset.
- No blocking functions on account creation.
- Identity Platform request logging is off, so there are no server logs of
  individual email requests.

## Test results

### Manual test in Chrome: 2026-12-15

Environment: production project `nom-nom-cp2`, Nom Nom web build in Chrome
(debug, VS Code), with the Verify your email changes. Performed by the tester; email checked in a Hotmail inbox.

| Step | Result |
|---|---|
| Register a new account | Passed: the Verify your email screen opened |
| Verify your email screen | Passed |
| Verification email delivered | Passed, but it arrived in the **junk folder** |
| Email branding | Sender name "Nom Nom"; subject "Verify your email for Nom Nom"; signature "Your Nom Nom team" (after the Google OAuth Branding app name was set to "Nom Nom") |
| Verify by the email link | Passed |
| Log in and onboarding after verifying | Passed |

The junk-folder delivery matches the default Firebase sender with no custom
domain (see above). The Verify your email screen already tells the user to
check spam or junk. Improving delivery (for example a custom sending domain)
would be a separate change to the Firebase configuration and needs its own
approval.

Earlier the same day, a verification email appeared not to arrive. The
investigation found the address already belonged to a verified account
created on 2026-10-31. The most likely explanation (not confirmed, as no
logs exist) is that the new sign-up was refused with "email already in use",
so no email was sent. That account was deleted through
the app (see `ACCOUNT_DELETION_TEST_RECORD.md`) before this test.

### Physical iPhone

Not yet tested.

## Known gap: verification is enforced only in the app

Status: **unresolved, documented for future work.** Not changed as part of the
Verify your email screen.

- The only check is `LoginScreen`'s `emailVerified` test.
- No Firestore Rule in the repository checks
  `request.auth.token.email_verified`, and no Cloud Function checks it.
- After sign-up, an unverified account holds a valid Firebase ID token. A
  client that talks to Firebase directly (not through the Nom Nom app) could
  use that token for anything the rules and callables allow a signed-in user.
- The Nom Nom app itself cannot reach Home without passing the Login check.

Possible future fix (needs its own review and approval): require
`request.auth.token.email_verified == true` in the Firestore Rules for user
data and in the callable Cloud Functions, while still allowing the few calls
an unverified account needs (for example saving the starting preferences
during sign-up and deleting the account).
