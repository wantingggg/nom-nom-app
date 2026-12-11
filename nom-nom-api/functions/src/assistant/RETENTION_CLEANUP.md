# Assistant chat retention and cleanup

## Policy

- A conversation expires 30 days after its last successful turn (`expiresAt`, renewed only by a committed turn).
- Opening, listing, paging, renaming and Group Dining reads never extend expiry.
- Expired or deletion-marked sessions are unavailable to every callable path and to new Group Dining selections.
- Users can delete a chat at any time. A chat's messages are only ever deleted together with the chat. Individual messages are never deleted from an active conversation.

## Mechanism

| Step | Where | What |
|---|---|---|
| Mark | Manual delete (`FirestoreAssistantSessionRepository.delete`) or cleanup claim (`claimExpiredSession`) | A transaction re-reads the session and sets `deletedAt`, which closes the chat to commits, reads, renames and selections. The cleanup claims a session only if it is still expired by at least 1 hour against Firestore's read time, or already marked. |
| Purge | `purgeMarkedSession`, shared by both paths | Deletes every subcollection, then deletes the parent in a transaction that confirms it is still marked and has no messages left. On any failure it keeps the marked parent and returns `pending`. |
| Recover | Scheduled `cleanupExpiredAssistantSessionsV1` | Daily. Finds sessions with `expiresAt <= now − 1h`, which includes pending manual deletions because marking moves `expiresAt` to the deletion time. |

The commit transaction re-checks availability. A commit therefore either finishes before the mark, in which case its messages are purged with the chat, or it is rejected. Overlapping or repeated attempts on the same session are safe: every step is idempotent.

A claim moves `expiresAt` to just after the run's cutoff, which puts the session at the back of the queue. A session that keeps failing is retried on every run, but older candidates no longer wait behind it.

The function does not call Gemini or Google Places.

Phase 3F historical recommendation references (`recommendationPlaces`, Place IDs only) are stored on message documents. The purge removes them together with the messages, so they need no separate step. See `HISTORY_REFERENCES.md`.

## Configuration

| Setting | Value |
|---|---|
| Function | `cleanupExpiredAssistantSessionsV1` (2nd gen, `asia-southeast1`, `every 24 hours`, `maxInstances: 1`, `timeoutSeconds: 300`) |
| Mode | `ASSISTANT_SESSION_CLEANUP_MODE=delete` enables deletion. Any other value, or unset, means a **dry run**: it reads and verifies candidates and logs counts, but writes and deletes nothing. |
| Bounds per run | 50 candidates per query page, at most 500 candidates, and a 240 s budget for starting new sessions. |
| Log | One `info` entry, "Assistant session cleanup finished", with aggregate counts only: `inspected`, `eligible`, `completed`, `pending`, `skipped`, `failed`, `dryRun`, `stoppedBy`. No identifiers and no content. |

Put the mode in the git-excluded `functions/.env.nom-nom-cp2`, and only once deletion is approved.

## Required Firestore index

The cleanup query (`collectionGroup("assistantSessions").where("expiresAt", "<=", cutoff).orderBy("expiresAt")`) needs a **collection-group** single-field index. Production currently has none; it was verified read-only before Phase 3D.

- **Console:** Firestore → Indexes → Single field → Add exemption. Set collection ID `assistantSessions` and field `expiresAt`. Enable *Collection group* ascending, and keep the default collection-scope indexes enabled.
- **Equivalent `firestore.indexes.json` entry** (only if Firestore deployment is later added to `firebase.json`; deploy it with `--only firestore:indexes` so rules are untouched):

```json
{"fieldOverrides": [{"collectionGroup": "assistantSessions", "fieldPath": "expiresAt", "indexes": [
  {"order": "ASCENDING", "queryScope": "COLLECTION"},
  {"order": "DESCENDING", "queryScope": "COLLECTION"},
  {"order": "ASCENDING", "queryScope": "COLLECTION_GROUP"}]}]}
```

If the index is missing, the query fails with `FAILED_PRECONDITION`. The run then deletes nothing, which is safe; the dry run will expose it.

Do **not** enable TTL:
- TTL on `assistantSessions.expiresAt` deletes the parent only and orphans its messages.
- TTL on `assistantMessages.expiresAt` deletes messages from active chats, because that field is the message's write time plus 30 days.

## Permissions

No new IAM. Like `cleanupClosedGroupsV1`, the function runs as the default 2nd-gen compute service account, which already has Firestore access. Firebase creates the Cloud Scheduler job `firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1` on deploy, and the Cloud Scheduler API is already enabled. Firestore rules are unchanged: clients still cannot read or write Assistant sessions or messages.

## Estimated cost

Per run with nothing to do: 1 billed read. Per cleaned session with T turns: about 2T + 5 reads, 1 write (the claim) and 2T + 1 deletes. A dry run costs about 2 reads per candidate.

Example: 200 expired sessions a month × 15 turns ≈ 7,000 reads, 200 writes and 6,200 deletes a month. That is far inside the free daily quotas (50,000 reads, 20,000 writes, 20,000 deletes), so it should cost US$0. Other costs:

- **Invocations:** 30 a month, a few seconds each, within the Cloud Run and Functions free tier.
- **Scheduler:** 2 jobs, within the 3 free jobs per billing account.
- **Index storage:** negligible.

## Controlled deployment and rollback (future; requires approval)

This is an operational procedure for a planned maintenance window. It is modelled on the Group Dining cutover: pause the incompatible path, drain old writers as far as the platform allows, release, then enable destructive cleanup in a separate step. It adds no new code or infrastructure. It reduces mixed-revision risk but does not eliminate it. The operator must accept the residual risk below before step 5.

Every production observation and check here belongs to the separately approved **production deployment preflight**. None of them is needed for local sign-off.

### Why a controlled window is needed

Production `assistantTurnV1` and `groupVotingV1` run code from before Phase 3C/3D. That code does not know about numbered turns or `deletedAt`. A rolling replacement, or an old execution still running after traffic moves, can overlap with the new code. These are the effects this source review identified. The list may not be complete.

| Old-writer action during an overlap | Possible effect |
|---|---|
| Old commit on an **active** numbered (Phase 3C) chat | It writes the turn without turn numbers and doesn't set the sequencing boundary. New paging then reports incomplete history for that chat, and may hide its newest turns. The messages stay stored, but the chat the user is actively using shows a damaged history. |
| Old commit on a session the new code has marked (manual delete or cleanup claim) | The old commit ignores the marker: it writes unnumbered messages and pushes `expiresAt` 30 days ahead. The marker stays and new code keeps the chat hidden, but any remaining old reader may still show it. The new purge's final check sees the new messages and keeps the parent (`pending`). Physical deletion is postponed, because the session is no longer eligible until the pushed expiry passes the grace period. If this happened on another device after the user deleted the chat, that turn is lost with the chat. |
| Old commit after the new purge removed the parent | The old commit's transaction finds no session and fails. |
| Old manual delete (`recursiveDelete` of the parent) while a new commit runs | The pre-Phase-3D.2 race: the new commit's messages can be left as **orphans** under a deleted parent. These are invisible, and nothing currently cleans them up. |
| Old `groupVotingV1` selection from a marked session | Usually rejected, because marking sets `expiresAt` to no later than now. But if an old commit pushed `expiresAt` (second row), a group selection could be made from a chat the user deleted. |

**New manual deletion is destructive as soon as the new `assistantTurnV1` serves traffic,** not only once the scheduled cleanup is enabled. So both paths depend on the fence and drain below.

### Production state observed (read-only, 2026-12-11)

- `assistantturnv1`: 100% traffic to `assistantturnv1-00015-way`, no revision tags, 45 s timeout, max 3 instances, service-level invoker `allUsers`.
- `groupvotingv1`: 100% traffic to `groupvotingv1-00004-hit`, no revision tags, 60 s timeout, service-level invoker `allUsers`.
- No TTL policies and no collection-group index on `assistantSessions.expiresAt`.

This is a snapshot only. The invoker IAM check setting, project-level bindings and alternative routes were **not** checked. All of these are preflight items.

### Procedure

All commands use `--project=nom-nom-cp2 --region=asia-southeast1` (`--location` for Scheduler). Cloud Run service names are the lowercase function names. `<url>` means both the `run.app` service URL and the `cloudfunctions.net` function URL.

0. **Preflight (before the window)**
   - Run the full backend emulator suite serially and get a passing result.
   - Create the collection-group index (above) and wait until it is **Enabled**. It is additive and safe ahead of time.
   - Make sure `ASSISTANT_SESSION_CLEANUP_MODE` is **not** set in `functions/.env.nom-nom-cp2`.
   - Announce a maintenance window, during which the Assistant and Group Dining selection are unavailable. Coordinate testers so nobody uses the app during it.
   - **Confirm the fence can work** for `assistantturnv1` and `groupvotingv1`:
     - The Cloud Run **invoker IAM check is enabled**: `gcloud run services describe <service> --format="value(metadata.annotations)"` must not show `run.googleapis.com/invoker-iam-disabled: 'true'`. If it is disabled, removing `allUsers` blocks nothing, so **stop**. A different fence then needs its own approval.
     - **Effective invokers:** list the service policy (`gcloud run services get-iam-policy <service>`) and the project policy (`gcloud projects get-iam-policy nom-nom-cp2`). Look for `allUsers` or `allAuthenticatedUsers` on `roles/run.invoker`, `roles/run.servicesInvoker`, or broader roles granted to them. App users authenticate with Firebase, not Google IAM, so only these public principals let app traffic through. Named service accounts and project owners can still invoke the service; that's acceptable because they are operator-controlled.
     - **Alternative routes:** no revision tags (step 2), and no Firebase Hosting rewrite, API Gateway or load balancer pointing at these services. The repo's `firebase.json` configures no Hosting; confirm in the console. Check the ingress setting so you know which URLs are reachable.
1. **Baseline rejection check.** Before fencing, an unauthenticated request should reach the function: `curl -s -o /dev/null -w "%{http_code}\n" -X POST <url> -H "Content-Type: application/json" -d '{"data":{}}'` should return the callable's own `401`. That confirms the request reaches the code.
2. **Record and check routing.** For each service, run `gcloud run services describe <service> --format="yaml(status.traffic,status.url)"` and `gcloud run revisions list --service=<service>`. Confirm 100% of traffic goes to one revision and that **no revision tags exist**, since a tag gives an old revision its own URL. Remove any tag (`gcloud run services update-traffic <service> --remove-tags=<tag>`). Record the revision names.
3. **Fence and prove rejection.** For both services, run `gcloud run services remove-iam-policy-binding <service> --member=allUsers --role=roles/run.invoker`. IAM changes can take several minutes to propagate. Repeat the step-1 request against every `<url>` until all return the platform's `403`, then once more about 2 minutes later. **Do not continue until every route rejects.**
4. **Drain, as a safeguard.** In Cloud Monitoring, wait until each service shows no requests for at least **5 minutes** (well past the 45 s and 60 s timeouts), and the old revisions' instance count falls to 0 if possible. Check the logs for no new entries from the old revisions. This is **not proof** that old executions have finished. Cloud Run may keep a container running, and its code processing, after a request times out or the client disconnects, until the instance is shut down.
5. **Approve and deploy.** The operator records acceptance of the residual risk below. Then, with the cleanup mode unset, run `firebase deploy --only functions:assistantTurnV1,functions:groupVotingV1,functions:cleanupExpiredAssistantSessionsV1 --project nom-nom-cp2`.
   - **Expect the deploy to end the fence.** Firebase applies public invoker access to callable functions on deploy, so the new revisions are probably publicly reachable as soon as the deploy completes, before step 6. That's intended, because the new code is compatible. But from here the fence is no longer continuous, and the overlap protection rests on steps 3 and 4 having stopped the old revisions' traffic.
6. **Verify immediately.** Repeat step 2: 100% of traffic to the new revisions, no tags, no traffic to the recorded old revisions. Repeat step 1: the request should return `401` from the new code. **If routing is wrong, re-fence at once** (step 3) and stop.
7. **Smoke test** with a dedicated test account:
   - Start a new chat, do two turns, then reopen it and page back through it with no incomplete-history notice.
   - Rename it, and check that its `expiresAt` is unchanged.
   - Delete it. The response should be `physicalDeletion: "complete"`, and the chat should be gone from the list.
   - Select an Assistant recommendation for a test group, and confirm an existing confirmed group selection still shows.
   - Check that the logs show no unexpected errors and no entries from old revisions.
8. **Dry-run cleanup.** Run `gcloud scheduler jobs run firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1`. The log entry should show `dryRun: true`, `failed: 0`, no `FAILED_PRECONDITION` (index error), and a plausible `eligible` count. Let at least one scheduled dry run happen on its own.
9. **Enable destructive cleanup**, as a separate approval:
   - Set `ASSISTANT_SESSION_CLEANUP_MODE=delete`, redeploy **only** `functions:cleanupExpiredAssistantSessionsV1`, and run it once manually.
   - `completed` should be close to the dry run's `eligible`, and `pending` and `failed` should be 0 or explained.
   - A known expired test chat should be gone, and the test account's active chats intact.

### Residual risk (accepted at step 5)

The fence is only proven for new requests, and only up to the deploy. The drain is a safeguard, not proof. If an old execution overlaps with the new code, any effect in the table above is possible:
- damaged numbered history in an active chat
- a marked chat whose physical deletion is postponed and which old readers may still show
- orphaned messages from the old manual-delete race
- a group selection from a deleted chat

No data is deleted from a session the new code considers active: the claim and purge both re-check eligibility in transactions. But that does not rule out every effect above.

**After the window:** check for late log entries from old revisions. If you find any, inspect the affected users' sessions for incomplete-history notices and for marked sessions with a future `expiresAt`. Fix any you find by hand with the user's consent.

### Stop conditions

Stop and do **not** go on to the next step if any of these happen:
- the invoker IAM check is disabled
- a public principal remains after fencing
- any route doesn't return `403` after fencing
- routing shows more than one serving revision or any tag
- requests don't drain
- the deploy fails
- routing or the `401` check fails after deploy
- a smoke test fails
- the dry run reports `failed > 0`, a query or index error, or an implausible `eligible` count
- after enabling, `pending` or `failed` keeps growing

To stop safely:
- **Before step 5:** add the `allUsers` invoker binding back to end the window. No code has changed.
- **Before step 9:** leave the cleanup in dry run. It writes nothing.
- **After step 9:** pause the job (`gcloud scheduler jobs pause firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1`), or remove the mode variable and redeploy only the cleanup function, which reverts it to a dry run.
- **If the new Assistant misbehaves:** fence it again (step 3), which takes it offline, rather than restoring old code.

### Rollback policy

- **Before step 5** nothing has changed: remove the fence to end the window.
- **After step 5,** once any numbered turn (`messageSequenceStartRevision`) or deletion marker (`deletedAt`) exists, **never** redeploy or route traffic to the pre-Phase-3C/3D `assistantTurnV1` or `groupVotingV1`. Old code ignores markers and writes unnumbered turns. The allowed responses are:
  - pause the cleanup job
  - set it back to dry run
  - fence the Assistant
  - roll forward with a fix
  - redeploy a previously tested revision of this same compatible code
- Deleted chats cannot be restored. That is intended for expired and user-deleted chats, so step 8's dry run comes first.

## Known limitations

- **Account deletion race (for the Final Backend Review).** `deleteAccountV1` runs `recursiveDelete(users/{uid})` without marking sessions first. An Assistant turn committing during that window can leave orphaned messages under the deleted user. It is unchanged here.
- **Orphans from before Phase 3D.2** are not searched for. That would need a scan of every message with a parent check, which isn't justified without evidence that any exist.
- **A failed claim isn't requeued.** A session whose claim transaction itself fails, rather than its purge, keeps its position. Such sessions only block others if more than 500 of them fail on every run.
- **Recovery timing is not guaranteed.** A marked or expired chat is hidden at once. Its documents are physically removed only when two things are true: the session is eligible (expired or marked, with `expiresAt` at least 1 hour in the past), and a successful **destructive** run reaches it. Several things delay that:
  - dry-run mode, a paused job, or a failed or timed-out run
  - a backlog beyond one run's limits
  - a claim that fails (the session keeps its place in the queue)
  - a purge that fails (the session was requeued when claimed, so it waits behind older candidates)
  - an old-revision commit pushing `expiresAt` forward during deployment
- **Unusually large purges.** The time budget is checked only before starting each session. Purging one very large chat (thousands of messages) is not split up and could run past the 300 s function timeout. The platform then stops the run mid-purge. The claimed parent stays marked, with its remaining messages, and it was already requeued when claimed, so a later destructive run continues it. Such a chat could keep using a whole run each time it is retried. Chats at FYP scale are far below this.
- **Mixed-revision deployment** carries the residual risk described under *Controlled deployment and rollback*. It is reduced by the procedure, but not eliminated.
