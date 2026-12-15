# Account Deletion: end-to-end test record (CP2)

**Overall status:**

| Platform | Status |
|---|---|
| Chrome (web, debug build, manual) | **Passed** in test run 2, after the app fix found in test run 1 |
| Physical iPhone | **Not yet tested** |

The app fix is described in test run 1, Part B. The backend was not changed.

## Test run 1: 2026-12-15

- Environment: production project `nom-nom-cp2`, Nom Nom web build in Chrome
  (debug, VS Code), `deleteAccountV1` revision `deleteaccountv1-00002-non`.
- Account: a test account created on 2026-10-31 (password sign-in, email
  verified, onboarding completed), UID removed.
- Steps: log in → Profile → Delete Account → confirm → enter password →
  Continue.

### Part A: backend (PASSED)

Before the test, the only data linked to the account was its profile document
`users/{uid}` (no subcollections, favourites, Assistant
sessions, notifications, group memberships, locks, votes, join limits or
Storage files). A read-only snapshot of the project was taken at 07:30:31 UTC
and compared with the state at 07:39:51 UTC.

| Check | Result |
|---|---|
| Auth account (looked up by email and by UID) | Not found: deleted |
| `users/{uid}` and subcollections | Not found: deleted |
| Documents still mentioning the UID | None |
| Firestore documents | 179 → 178; the only one removed is the target profile; none added; none changed |
| Other Auth accounts | 4 → 3; the 3 others identical to the snapshot |
| Group Dining, Assistant, Notification and other data | Unchanged (content and update times) |
| Storage objects | 23 → 23, unchanged |
| `deleteAccountV1` logs | One call at 07:37:48–07:37:50 UTC: pre-flight 204, request 200 (1.46 s), "Callable request verification passed", no `account_deletion_failed` |

### Part B: app (FAILED, fixed locally, retest pending)

Immediately after deletion the app showed a red Flutter error screen:
`'package:flutter/src/widgets/framework.dart': Failed assertion: line 6268
pos 12: '_dependents.isEmpty': is not true.`

The original debug console output was not kept. The error was reproduced in
automated widget tests, without touching production.

**Root cause (confirmed by tests).** The first exception is
`A TextEditingController was used after being disposed`, raised by the
password field of the Delete Account password dialog. The dialog code
disposed the text controller as soon as the dialog returned its result, but
the dialog was still animating closed and rebuilt the field with the disposed
controller. The `_dependents.isEmpty` assertion follows from that first error.
It happens even when the deletion fails and no navigation takes place, so it
is independent of the navigation below.

**Second issue (confirmed, separate).** After a sign-out, two places navigated
to Splash: Home's auth state listener and Profile (after Log Out or Delete
Account). Both checked only `mounted`, so both could run, creating Splash
twice and discarding the first one mid-transition. This did not produce the
assertion on its own in tests, but it is a real duplicate navigation.

**Fix (local, not deployed).**
- The password dialog is now its own widget that owns its text controller,
  disposed only when the dialog is fully gone. Its appearance is unchanged.
- One shared redirect (`SignedOutRedirect`) is used by Home's listener,
  Profile Log Out and Profile Delete Account. It navigates only once: a
  request is ignored if the caller's screen has already been removed or if
  the Splash opened by an earlier request is still showing. The navigator is
  looked up only after these checks.
- No backend, Firebase configuration, Rules or Cloud Functions changes.

**Automated tests** (`test/screens/auth/signed_out_redirect_test.dart`, 11
tests, all passing):
- Two simultaneous redirect requests: one navigation.
- A request from a removed screen: ignored, and it does not look up the
  navigator.
- Sign-out after logging in again (account switching): redirects again.
- Log Out and Delete Account, with Home's listener and Profile both reacting,
  in both orders: exactly one Splash, nothing below it, no framework
  exceptions.
- Profile opened over Home (as from Favourites): one Splash.
- Cancelling the password dialog, stepping through its closing animation: no
  exceptions.
- Failed deletion: stays on Profile, shows the error, no redirect, no
  exceptions. (Before the fix this test reproduced the disposed controller
  error and the `_dependents.isEmpty` assertion.)
- Verify your email after a sign-out redirect: Back to Login shows Login with
  only Splash below it; the removed Home does not navigate again.

Full suite: 466 passed, 5 failed, all 5 failing before this change and unrelated
(Google Maps logo height, two photo attribution tests, one Directory test, one
Group voting panel test). Flutter analyzer: no issues.

## Test run 2: 2026-12-15 (retest after the fix)

- Environment: production project `nom-nom-cp2`, Nom Nom web build in Chrome
  (debug, VS Code) with the local fix, `deleteAccountV1` revision
  `deleteaccountv1-00002-non` (unchanged).
- Account: a new test account registered in this session with the same email
  address as test run 1, then verified and onboarded (see
  `EMAIL_VERIFICATION.md`).
- Manual steps (performed by the tester in Chrome): Log Out with another
  account → register → Verify your email → verify by email link → log in →
  onboarding → Profile → Delete Account → confirm → password → Continue.

### Part A: backend (PASSED)

**Limitation:** no snapshot was taken immediately before this deletion, and
the new account's UID was not recorded before it was deleted (the function
does not log it). The comparison below is against the state recorded at
07:39:51 UTC (after test run 1, before this account was created), checked at
08:06:46 UTC. It shows the end state, not an exact before/after of this
deletion.

| Check | Result |
|---|---|
| Auth account for the test email address | Not found: deleted |
| `deleteAccountV1` logs | One call at 08:06:03–08:06:05 UTC: pre-flight 204, request 200 (1.50 s), "Callable request verification passed", no `account_deletion_failed` |
| Auth accounts | 3 at 07:39:51, 3 now; none added or removed |
| Firestore documents | 178 at 07:39:51, 178 now; none added or removed, so nothing created for the new account (profile, notifications or other data) remains |
| Profiles, membership locks, join limits and group members without an Auth account | None (3 profiles, 2 locks, 0 user join limits, 2 group member documents: all belong to existing accounts) |
| Documents that exist only as parents of subcollections | None |
| Storage objects | 23, unchanged |
| Other changes since 07:39:51 | One existing account (created 2026-10-19) signed in at 08:01:43 UTC and its profile was updated at 08:01:46 UTC: the tester's other account, consistent with the Log Out test login. Not related to the deletion at 08:06 |

### Part B: app (PASSED in Chrome)

Reported by the tester: Log Out, registration, the Verify your email screen,
verification email delivery, email verification, login and onboarding,
account deletion and the navigation after deletion all worked. The red
Flutter error screen did not occur.

### Still to do

1. Repeat the end-to-end test on a physical iPhone with a release build (see
   `RELEASE_BUILD.md`), then update the platform table above.
