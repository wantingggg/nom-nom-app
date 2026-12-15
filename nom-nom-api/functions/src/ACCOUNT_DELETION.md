# Account deletion

`deleteAccountV1` (callable, `asia-southeast1`) deletes the signed-in user's account. The app calls it from Profile after re-authentication, and then signs out.

## Order of operations

1. **Checks.** The request must be authenticated, and the token's `auth_time` must be at most 5 minutes old. Otherwise the function changes nothing.
2. **Group.** `leaveActiveGroupForAccountDeletion` finds the active group with the same server-side lookup as the `active` action, and leaves it in the same transaction, using the shared `leaveGroup` body. A user with no active group only has a stale `groupActiveMemberships` lock removed.
   - **Host:** the group closes. The invitation, current recommendations and voting are deleted, and remaining members get `group_closed`. The host's member record, private preferences and `hostName` are also removed.
   - **Member:** the member record and private preferences are deleted, and the counts and `allReady` are updated. The host gets `member_left`, plus `all_ready` if the member was the last one not ready. The member's entries in `voting/current` are removed; the membership change already makes that selection stale.
3. **User data.** `recursiveDelete(users/{uid})` removes the profile, Assistant sessions and messages, and notifications.
4. **Auth.** The Firebase Auth user is deleted.

Any failure returns a generic `internal` error. It logs `account_deletion_failed` with the failed stage (`group`, `data` or `auth`) only: no user ID or error details.
- If the group step fails, for example two open groups from legacy data or more than 200 open groups, nothing is deleted.
- A retry after a later failure finds no active group, so it does not leave again or notify again. Notification IDs are also deterministic.

Tests: `test/account-deletion.test.ts` and `test/account-deletion-emulator.test.ts`. Run the emulator suites with `--test-concurrency=1` on a fresh Firestore emulator.

## Deployment record

**2026-12-15:** `deleteaccountv1-00002-non`. Replaces `deleteaccountv1-00001-qef` from 2026-10-31, which only deleted `users/{uid}` and the Auth user.

- **Unchanged:** nodejs24, 256Mi memory, 1 CPU, 30 s timeout, at most 3 instances, concurrency 80, ingress ALLOW_ALL, default compute service account, public invoker (authentication is enforced in code), no secrets.
- **Environment:** this deploy added the shared env file values for the first time, including `IN_APP_NOTIFICATIONS_ENABLED=true`, which the group step needs to notify remaining members.
- **Other values:** the remaining values (`ASSISTANT_*`, `GROUP_*`) are not read by this function.
- **Verified after deploy:**
  - Ready, with 100% of traffic.
  - The deployed source matches the repository.
  - Requests without a token, or with an invalid token, return 401.
  - Other functions, Firestore Rules, indexes, TTL, scheduled jobs, Hosting and Auth configuration are unchanged.
  - No account was deleted during verification.

## Orphaned profile cleanup

**2026-12-15** (Final Backend Review finding I2). Three `users/{uid}` profile documents had no Firebase Auth account. Their accounts had been removed outside the app, which skips this function. The documents held profile and preference data, and had no subcollections.

- **Checks immediately before deletion:**
  - No Auth account (direct lookup).
  - Last-updated times unchanged since the review.
  - No subcollections, group membership, private preferences, membership lock or join-limit record.
  - No reference in any other production document (179 scanned) or in Cloud Storage.
- **Deleted:** the three `users/{uid}` documents (IDs removed). One atomic commit, with a last-updated-time precondition per document, at 2026-12-15T00:59:58Z.
- **Afterwards:**
  - Exactly those three documents were removed (179 → 176).
  - No other document was added or modified.
  - The 3 Auth accounts and their 3 profiles are unchanged.
  - Group Dining, Assistant and notification data are unchanged.
- **Not recoverable:** there is no backup copy. The data belonged to accounts that no longer exist.

## Rollback

Route traffic back to the previous revision. It is retained.

```sh
gcloud run services update-traffic deleteaccountv1 \
  --to-revisions=deleteaccountv1-00001-qef=100 \
  --region asia-southeast1 --project nom-nom-cp2
```

The previous revision has no group step: deleted users stay in their group (Final Backend Review finding I1). A later `firebase deploy` of this function sends traffic to the new latest revision again. For a lasting rollback, revert the source and redeploy only `deleteAccountV1`.

## Known limitations

- **Token window.** A deleted user's ID token stays valid for up to one hour. A request made with it after the group step, such as joining a group or an Assistant turn, is not blocked and could recreate a little data. The app signs out immediately, so this needs a stale or hostile client.
  - Not implemented: a deleted-account marker checked by create and join, or an Auth lookup on every call.
- **Earlier closed groups.** A user's member record and preferences in groups that were already closed are not found, because there is no queryable UID field. They are deleted with the group by `cleanupClosedGroupsV1`, at most 7 days after closure.
- **Fail-closed lookup.** Deletion is blocked while the user's membership cannot be resolved: legacy multiple active groups, or more than 200 open groups. This matches create and join, and the user sees a retryable error.
- **Outside the app.** Deleting a user in the Firebase console or with the Admin SDK skips all of this, and leaves `users/{uid}` and any group data behind. Delete test accounts through the app.
