# Final Backend Review (2026-12-15)

A read-only review of account deletion, Group Dining membership, notifications, Assistant retention, auth and rules, configuration and failure handling. Findings and their resolution:

| Finding | Resolution | Details |
|---|---|---|
| I1: account deletion left the user in their active group | Fixed and deployed (`deleteaccountv1-00002-non`) | [ACCOUNT_DELETION.md](ACCOUNT_DELETION.md) |
| I2: three orphaned `users/{uid}` profiles without Auth accounts | Deleted atomically with preconditions | [ACCOUNT_DELETION.md](ACCOUNT_DELETION.md) |
| I3: Assistant retention cleanup still in dry run | Delete mode enabled (`cleanupexpiredassistantsessionsv1-00002-qip`). **The first scheduled deletion, 2026-12-20 at about 07:06 UTC, must be verified.** | [assistant/RETENTION_CLEANUP.md](assistant/RETENTION_CLEANUP.md) |
| I4: a release build without the two `--dart-define` flags disables recommendations and the Assistant | Release build documented | `nom-nom-mobile/docs/RELEASE_BUILD.md` |
| M5: wrong flag consumers in a doc | Corrected | [assistant/HISTORY_REFERENCES.md](assistant/HISTORY_REFERENCES.md) |
| M6: `cleanupClosedGroupsV1` logged nothing | Logs the aggregate "Closed group cleanup finished" counts | below |
| M7: three functions behind the repository | Synchronised; no change for users | below |
| M10: stale invitation-code statement | Corrected | [group-dining/INVITATIONS.md](group-dining/INVITATIONS.md) |

**Accepted as limitations or existing behaviour:**
- M1: writes during the deleted user's remaining token lifetime.
- M2: open groups have no inactivity expiry.
- M3: no App Check, per-user quotas or `maxInstances` on two group functions.
- M4: no schema validation on the owner-only profile rule.
- M8: stale membership locks after a host closes a group.
- M9: departed members' ballots after a normal leave.

## Deployment: M6 and M7 synchronisation (2026-12-15)

Four functions were deployed together. No other function was deployed.

| Function | Previous revision (kept) | New revision | Change |
|---|---|---|---|
| `cleanupClosedGroupsV1` | `cleanupclosedgroupsv1-00002-hot` | `cleanupclosedgroupsv1-00003-cim` | Summary log with aggregate counts only. Deletion behaviour unchanged. |
| `recommendRestaurantsV1` | `recommendrestaurantsv1-00006-dar` | `recommendrestaurantsv1-00007-boj` | Picks up the shared Group Dining cuisine-retrieval code. It is inactive for individual recommendations, so the same Places calls are made. Ranking (CBF, AHP, TOPSIS), weights, Match % and snapshots are unchanged. |
| `nearbyRestaurants` | `nearbyrestaurants-00007-vev` | `nearbyrestaurants-00008-xuk` | Places errors log a fixed code instead of Google's message. One response field moved position; its content is identical. |
| `restaurantPhotoUrl` | `restaurantphotourl-00001-hox` | `restaurantphotourl-00002-ciy` | Same logging change. |

**Verified after the deploy:**
- **Revisions:** all four are Ready and receive 100% of traffic.
- **Settings:** runtime, memory, CPU, timeout, maximum instances, ingress, service account, `PLACES_API_KEY` secret (version 1) and invoker IAM are unchanged.
- **Environment:** each function gained the six shared values: `ASSISTANT_SESSION_CLEANUP_MODE=delete`, `ASSISTANT_HISTORY_REFERENCES_ENABLED`, the three `GROUP_*` flags and `IN_APP_NOTIFICATIONS_ENABLED`. None of these functions reads them. Firebase also added `FUNCTION_SIGNATURE_TYPE` to `restaurantPhotoUrl`.
- **Deployed source:** identical to the repository (all 81 `.ts` files).
- **Access:**
  - The three callables return 401 with no token or an invalid token.
  - `cleanupClosedGroupsV1` refuses public requests with 403.
  - The Scheduler job is unchanged: every 24 hours UTC, OIDC as the compute service account.
- **Other resources unchanged:** the other 9 functions, Firestore Rules, the composite index, notification TTL, both Scheduler jobs, the Hosting release and the Auth configuration.
- **Logs:** no unexpected warnings or errors. The only warnings came from the deliberate unauthenticated test requests.
- **Not run:** the cleanup jobs were not triggered manually.

After the next scheduled run, check the summary line: `gcloud logging read 'jsonPayload.message="Closed group cleanup finished"' --project nom-nom-cp2 --limit 1`.

## Rollback

All previous revisions are kept. To roll back one function, route its traffic back:

```sh
gcloud run services update-traffic <service> --to-revisions=<previous-revision>=100 \
  --region asia-southeast1 --project nom-nom-cp2
```

- **Service names:** `cleanupclosedgroupsv1`, `recommendrestaurantsv1`, `nearbyrestaurants` and `restaurantphotourl`. Previous revisions are in the table above.
- **Later deploys:** a later `firebase deploy` of the same function routes traffic to its newest revision again. For a lasting rollback, revert the source and redeploy that function only.
- **Older rollbacks:** `deleteAccountV1` and `cleanupExpiredAssistantSessionsV1` have their own procedures in the linked documents.
