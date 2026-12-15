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

This is an operational procedure for a planned maintenance window. It is modelled on the Group Dining cutover: pause the incompatible path, drain old writers as far as the platform allows, release, then enable destructive cleanup in a separate step. It adds no new code or infrastructure. An optional, separately approved step deletes the old revisions before public access returns. The procedure reduces mixed-revision risk substantially, but it does not guarantee zero overlap. The operator must accept the residual risk below before step 5.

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

**New manual deletion is destructive as soon as the new `assistantTurnV1` serves traffic,** not only once the scheduled cleanup is enabled. So both paths depend on the fence, drain and verification steps below.

### Production state observed (read-only)

**2026-12-11 (Codex Phase 3H.1C evidence, `manifest.json`).** Serving revisions and settings:

| Service | Serving revision | Timeout | Max instances | Flags |
|---|---|---|---|---|
| `assistantturnv1` | `assistantturnv1-00015-way` | 45 s | 3 | none set |
| `groupvotingv1` | `groupvotingv1-00004-hit` | 60 s | — | the three `GROUP_*` flags are `true` |
| `restaurantdetails` | `restaurantdetails-00004-wam` | 10 s | 3 | none set |

- `ASSISTANT_HISTORY_REFERENCES_ENABLED` and `ASSISTANT_SESSION_CLEANUP_MODE` are unset everywhere.
- No TTL policies, and no collection-group index on `assistantSessions.expiresAt`.

**2026-12-12 (focused fence preflight; read-only, nothing changed).**

- **Invoker IAM check is enabled** on both services: there is no `invoker-iam-disabled` annotation, and the v2 API's `invokerIamDisabled` is unset. Removing `allUsers` therefore fences them.
- **Effective invokers.**
  - Service level: the only `roles/run.invoker` member on `assistantturnv1`, `groupvotingv1` and `restaurantdetails` is `allUsers`.
  - Project level: no `allUsers` or `allAuthenticatedUsers`, and the custom roles grant no Run, Functions or IAM permissions. `get-ancestors` shows no folder or organization, so nothing is inherited.
  - Privileged identities that can still invoke a fenced service:
    - the project owner
    - three service accounts with `roles/editor`: the default compute account, the App Engine default account, and the Google APIs service agent
    - `firebase-adminsdk-fbsvc`, through project-wide `roles/iam.serviceAccountTokenCreator`

    No service account has a user-managed key.
- **Routes.**
  - Each service answers on three URLs, all with the same IAM: the `cloudfunctions.net` URL, `<service>-34100791186.asia-southeast1.run.app`, and `<service>-32mixc6kfq-as.a.run.app`.
  - Ingress is `all`, 100% of traffic goes to `LATEST`, and there are no revision tags.
  - The only Cloud Scheduler job targets `cleanupclosedgroupsv1`, as the compute account; none were found in the other locations checked.
  - There are no Pub/Sub topics or subscriptions and no Eventarc triggers.
  - The Hosting site `nom-nom-cp2` has no releases, and its `live` channel has no rewrites.
  - The API Gateway, Compute Engine (load balancers) and Cloud Tasks APIs are disabled. This is **not** taken as proof that no such front end exists: one could live in another project.
  - **The real control is IAM.** A front end without a Google identity, such as Hosting or a load balancer without IAP, gets the same `403` as the app. A front end with an identity must appear as an invoker principal above. No function calls another function: the only outbound `fetch` calls go to Google Places.
- **Firestore Rules.** The live `cloud.firestore` release (ruleset `e228d567-d344-42e7-8217-0e70535a300f`, released 2026-12-09) is byte-identical to `firestore.group-phase1.rules`. Only `(default)` exists.
  - Clients can write only their own `users/{uid}` document. `assistantSessions`, `assistantMessages`, `voting` and `systemConfig` are not client-writable.
  - So Firestore offers no client route to the data this cutover protects.
- **CPU allocation.** Both services use request-based CPU: `cpuIdle: true`, which means CPU is throttled outside requests. Work left running after a request ends barely progresses. It can speed up again only if that instance receives another request, and it stops when the instance shuts down.
- **Revisions present** (all predate Phases 3C/3D, so all are incompatible):
  - `assistantturnv1-00001-zev` … `assistantturnv1-00015-way`: 15 revisions
  - `groupvotingv1-00001-zoj`, `-00002-hek` and `-00004-hit`
- **Instance count.** `run.googleapis.com/container/instance_count` showed no instances for either service in the hour before the check. The query works, and steps 4 and 7 use it.

### Firebase CLI behaviour (pinned to 15.23.0)

This was established from the local CLI source (`lib/deploy/functions/release/fabricator.js`) with `firebase-functions` 7.4.0, where `onCall` produces a `callableTrigger` endpoint:

- **Creating a callable function** sets `allUsers` as invoker.
- **Updating a callable function** sets no invoker, so the fence on `assistantTurnV1` and `groupVotingV1` should survive the deploy. `restaurantDetails` is unaffected.
- **Creating a scheduled function** sets the runtime service account as its only invoker. This applies to the new `cleanupExpiredAssistantSessionsV1`.

Other CLI versions may behave differently. Step 6 therefore checks the policy and does not rely on this.

### Procedure

All commands use `--project=nom-nom-cp2 --region=asia-southeast1` (`--location` for Scheduler). Cloud Run service names are the lowercase function names. `<url>` means **each** of the three URLs listed above. Record the time and output of every step.

0. **Preflight (before the window).**
   - Run the full backend emulator suite serially and get a passing result.
   - Create the collection-group index (above) and wait until it is **Enabled**. It is additive and safe to do early.
   - Make sure `ASSISTANT_SESSION_CLEANUP_MODE` is **not** set in `functions/.env.nom-nom-cp2`. The deploy must keep the 2026-12-11 flag values; this cutover changes no flag.
   - **Pin the CLI:** `firebase --version` must print `15.23.0`. Otherwise use `npx --yes firebase-tools@15.23.0` for every Firebase command below.
   - **Leave AI Group Selection as it is.** Do not run `assistant-feature-admin.cjs` or edit `systemConfig/groupAssistantSelection`. Disabling and re-enabling it issues a new `activationId`, which makes confirmed Assistant selections stale.
   - Repeat the 2026-12-12 checks if more than a few days have passed, or if IAM, routes or rules may have changed:
     - the invoker IAM check
     - service, project and ancestor policies
     - tags and URLs
     - Scheduler, Pub/Sub and Eventarc targets
     - Hosting rewrites
     - the live ruleset

     **Stop** if the IAM check is disabled, or if a public principal or an unexpected invoker appears anywhere except the service-level `allUsers` binding.
   - Announce a maintenance window. During it the Assistant and Group Dining selection are unavailable. Coordinate testers so nobody uses the app.
1. **Baseline check.** Run `curl -s -o /dev/null -w "%{http_code}\n" -X POST <url> -H "Content-Type: application/json" -d '{"data":{}}'`. It should return the callable's own `401`, which shows the request reaches the code.
2. **Record routing and the revisions that may be deleted.**
   - For each service, run `gcloud run services describe <service> --format="yaml(status.traffic,status.url)"` and `gcloud run revisions list --service=<service>`.
   - Confirm 100% of traffic goes to one revision and that no tags exist. A tag gives an old revision its own URL; remove any with `--remove-tags`.
   - **Save the complete revision lists of `assistantturnv1` and `groupvotingv1` as the incompatible set.** Only these exact names may ever be deleted in step 7. Never add the new revisions created by step 5, revisions of any other service, or any other service.
3. **Fence and prove rejection.**
   - For both services, run `gcloud run services remove-iam-policy-binding <service> --member=allUsers --role=roles/run.invoker`.
   - IAM can take several minutes to propagate. Repeat the step-1 request against every `<url>` until all return the platform's `403`, then once more about 2 minutes later.
   - **Do not continue until every route rejects.** The privileged identities listed above can still invoke the services: run nothing as them during the window.
4. **Drain (quiet window).**
   - Wait until Cloud Monitoring shows no requests to either service for at least **5 minutes**, well past the 45 s and 60 s timeouts.
   - Check that the logs show no new entries from the recorded revisions.
   - Note whether the old revisions' instance count has reached 0. With request-based CPU, an instance left over after a timeout is throttled, but it is not stopped.
   - This reduces the chance of an old execution still running. It does **not** prove there is none.
5. **Approve and deploy.**
   - The operator records acceptance of the residual risk below.
   - Then, with the cleanup mode unset, run `firebase deploy --only functions:assistantTurnV1,functions:groupVotingV1,functions:restaurantDetails,functions:cleanupExpiredAssistantSessionsV1 --project nom-nom-cp2`.
   - **From the moment this command starts, treat new-format data as possibly existing.** See *Rollback policy*.
6. **Verify the fence and routing immediately. Do not assume them.**
   - **Fence:** run `gcloud run services get-iam-policy <service>` for both services. `allUsers` must still be absent. Repeat the step-1 request against every `<url>`: all must return `403`.
     - If `allUsers` reappeared (for example, because a different CLI was used), remove it at once (step 3) and wait for `403` again.
     - Traffic already points only at the new revision, so new requests cannot reach old code. But treat the gap as part of the overlap window.
   - **Routing:** 100% to the new revision of each service, no tags, and no traffic on any recorded revision. If routing is wrong, keep the services fenced and stop.
   - **Environment:** the new revisions' environment variables match the 2026-12-11 values, apart from deliberately added keys. `ASSISTANT_*` must stay unset.
7. **Optional, and needs its own approval: delete the incompatible revisions before restoring access.** This replaces "probably stopped" with a platform-enforced stop for old instances. If it isn't approved, use the fallback below.
   - **Before each deletion,** check that the name is in the step-2 list, belongs to `assistantturnv1` or `groupvotingv1`, and carries `0%` traffic. Cloud Run refuses to delete a revision that is serving traffic, but don't rely on that.
   - Delete them one at a time with `gcloud run revisions delete <recorded-revision>`, starting with the previously serving `assistantturnv1-00015-way` and `groupvotingv1-00004-hit`.
   - **Verify completion:**
     - `gcloud run revisions describe <revision>` returns `NOT_FOUND` for each deleted name.
     - `revisions list` shows only the new revision of each service.
     - Note the time of the last deletion, T.
   - **Verify the old instances have stopped,** allowing for monitoring delay:
     - Metrics are sampled every 60 s and can arrive several minutes late. Wait **at least 10 minutes after T**.
     - Then confirm that `container/instance_count` has data points timestamped after T + 2 minutes, and that none of them belong to a deleted revision. A series that has simply not arrived yet does not count as zero.
     - Confirm that `gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.revision_name="<revision>" AND timestamp>="<T>"'` returns nothing after the shutdown grace period.
   - **Fallback, without deletion:** wait until the instance count shows no instances for any recorded revision for at least **15 minutes**, with data points timestamped inside that period. This reduces the overlap risk but does not eliminate it.
   - **Never delete:** the new revisions, `restaurantdetails` revisions, revisions of any other service, or any service.
8. **Restore public access** on both services with `gcloud run services add-iam-policy-binding <service> --member=allUsers --role=roles/run.invoker`. Repeat step 1: every `<url>` should return `401` from the new code.
9. **Smoke test** with a dedicated test account:
   - Start a new chat, do two turns, then reopen it and page back through it with no incomplete-history notice.
   - Rename it, and check that its `expiresAt` is unchanged.
   - Delete it. The response should be `physicalDeletion: "complete"`, and the chat should be gone from the list.
   - Select an Assistant recommendation for a test group, and confirm an existing confirmed group selection still shows.
   - Check that the logs show no unexpected errors and no entries from any recorded revision.
10. **Dry-run cleanup.** Run `gcloud scheduler jobs run firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1`. The log should show `dryRun: true`, `failed: 0`, no `FAILED_PRECONDITION` (index error), and a plausible `eligible` count. Let at least one scheduled dry run happen on its own.
11. **Enable destructive cleanup**, as a separate approval:
    - Set `ASSISTANT_SESSION_CLEANUP_MODE=delete`, redeploy **only** `functions:cleanupExpiredAssistantSessionsV1`, and run it once manually.
    - `completed` should be close to the dry run's `eligible`, and `pending` and `failed` should be 0 or explained.
    - A known expired test chat should be gone, and the test account's active chats intact.

### Residual risk (accepted at step 5)

The procedure is meant to keep any Phase 3C/3D write from happening while old code could still run. It **does not guarantee zero overlap.** Known gaps:

- **Fence proof is sampled.** The `403` checks show rejection at the moment they run. IAM propagation is eventually consistent, so repeat them.
- **Privileged invocations.** The owner and the Editor or token-creator service accounts can still invoke the services while they are fenced. The only automated caller, the `cleanupClosedGroupsV1` job, targets a different service.
- **Database operations in flight.** A Firestore commit sent just before an old instance stopped can still be applied after it. The drain makes this unlikely, but it is not excluded. Transactions are atomic. The old non-transactional `recursiveDelete` can be left half done.
- **Shutdown and monitoring timing.**
  - Without step 7, an idle old instance stops only when Cloud Run decides to stop it.
  - With step 7, the platform stops it, but the evidence arrives late.
- **The step 6 gap.** If a different CLI reopens access, the new code can serve requests before step 7.

If an overlap happened, any effect in the table above is possible:

- damaged numbered history in an active chat
- a marked chat whose physical deletion is postponed
- orphaned messages from the old manual-delete race
- a group selection from a deleted chat

No data is deleted from a session the new code considers active: the claim and purge both re-check eligibility in transactions.

**After the window:** check for late log entries from any recorded revision. If you find any, inspect the affected users' sessions for incomplete-history notices and for marked sessions with a future `expiresAt`. Fix any you find by hand, with the user's consent.

### Stop conditions

Stop, and do **not** go on to the next step, if any of these happen:

- the invoker IAM check is disabled
- a public principal or an unexpected invoker remains after fencing
- any `<url>` doesn't return `403` after fencing, or after the deploy
- routing shows more than one serving revision or any tag
- requests don't drain
- the CLI isn't 15.23.0
- the deploy fails
- environment variables differ unexpectedly
- a revision outside the step-2 list would be deleted
- deletion or instance shutdown can't be confirmed
- a smoke test fails
- the dry run reports `failed > 0`, a query or index error, or an implausible `eligible` count
- after enabling, `pending` or `failed` keeps growing

To stop safely:

- **Before step 5:** add the `allUsers` binding back to end the window. No code has changed.
- **From step 5 onwards:** keep the services fenced and roll forward (see *Rollback policy*). This includes a deploy that fails partway, and a failure before step 8.
- **Before step 11:** leave the cleanup in dry run. It writes nothing.
- **After step 11:** pause the job (`gcloud scheduler jobs pause firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1`), or remove the mode variable and redeploy only the cleanup function, which reverts it to a dry run.
- **If the new Assistant misbehaves:** fence it again (step 3), which takes it offline, rather than restoring old code.

### Rollback policy

- **Before step 5** nothing has changed: remove the fence to end the window.
- **From the start of step 5,** treat numbered turns (`messageSequenceStartRevision`) and deletion markers (`deletedAt`) as possibly existing, whether or not the smoke test has run. A new revision may already have served a request through a privileged identity, an IAM propagation gap or a reopened binding. So **never** redeploy, re-create, or route traffic to the pre-Phase-3C/3D `assistantTurnV1` or `groupVotingV1`. Old code ignores markers and writes unnumbered turns. The allowed responses are:
  - keep or restore the fence
  - pause the cleanup job
  - set it back to dry run
  - roll forward with a fix
  - redeploy a previously tested revision of this same compatible code
- **The Phase 3H.1C source archives are evidence, not rollback targets,** once step 5 has started.
- **Deleted chats cannot be restored.** That is intended for expired and user-deleted chats, so step 10's dry run comes first.

## Activation record (step 11)

**2026-12-15. Destructive cleanup enabled** (Final Backend Review finding I3). This was approved before the first eligible dry run, on the following evidence:
- The deployed code is byte-identical to the tested source, and the full emulator suite passed (477/477).
- Three scheduled dry runs (12-12 to 12-14) succeeded with `failed: 0`.
- No session could become eligible before 2026-12-19 12:26 UTC.

**Deployment:**
- `cleanupexpiredassistantsessionsv1-00002-qip` replaces `-00001-mif`, which is retained. Only this function was deployed.
- **Unchanged:** runtime nodejs24, 256Mi, 300 s timeout, `maxInstances` 1, service account, invoker IAM, and the Scheduler job (every 24 hours UTC, about 07:06, OIDC as the compute service account).
- **Env from the shared file:**
  - `ASSISTANT_SESSION_CLEANUP_MODE` changed from `dry-run` to `delete`.
  - `ASSISTANT_HISTORY_REFERENCES_ENABLED` changed from `false` to `true`, and `IN_APP_NOTIFICATIONS_ENABLED=true` was added. Neither is read by this function.

**Verification:**
- **Before the manual run:**
  - 35 sessions and 122 messages.
  - 0 eligible and 0 marked; the earliest expiry is 2026-12-19 11:26 UTC.
- **Manual run:** started through the existing Scheduler job at 2026-12-15 01:15 UTC. It logged `dryRun: false`, `inspected 0`, `eligible 0`, `completed 0`, `pending 0`, `skipped 0`, `failed 0`, `stoppedBy: done`.
- **After the run:**
  - All 157 Assistant documents are unchanged.
  - The other functions, Rules, indexes, TTL, Scheduler jobs, Hosting and Auth configuration are unchanged.
  - No warnings.

**Required follow-up: verify the first scheduled deletion.** The first session becomes eligible at about 2026-12-19 12:26 UTC, so the first destructive run is the scheduled one on **2026-12-20 at about 07:06 UTC**. After it:

1. Read its log: `gcloud logging read 'resource.labels.service_name="cleanupexpiredassistantsessionsv1" AND jsonPayload.message="Assistant session cleanup finished"' --project nom-nom-cp2 --limit 1`. Expect `dryRun: false`, `eligible 1`, `completed 1`, `pending 0` and `failed 0`.
2. Confirm that the session count dropped by exactly one, with its messages. No session with a future `expiresAt` may be missing.
3. If `failed`, `pending` or an error appears, pause the job (below) and investigate before the next run.

Check the following runs the same way while the next expiries fall due: 12-22, 12-23, 12-24, then from 12-29.

**Rollback:**

- **Immediate:** stop all further runs with `gcloud scheduler jobs pause firebase-schedule-cleanupExpiredAssistantSessionsV1-asia-southeast1 --location asia-southeast1 --project nom-nom-cp2`. Resume with `jobs resume`.
- **Back to dry run:**
  1. Set `ASSISTANT_SESSION_CLEANUP_MODE=dry-run` in `functions/.env.nom-nom-cp2`.
  2. Redeploy only `functions:cleanupExpiredAssistantSessionsV1`.
  3. Alternatively, route traffic back to `cleanupexpiredassistantsessionsv1-00001-mif`, which has the dry-run env. A later deploy moves traffic to the latest revision again.
- **Deleted chats cannot be restored.** By policy, only expired or user-deleted chats are eligible.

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
- **Mixed-revision deployment** carries the residual risk described under *Controlled deployment and rollback*. The fence, the drain and the optional old-revision deletion reduce it substantially, but do not eliminate it.
