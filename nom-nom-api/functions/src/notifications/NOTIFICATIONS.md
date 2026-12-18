# In-app notifications (Phase 5)

In-app only. No push notifications, FCM or APNs, no Google Places or Gemini requests. The in-app banner needs one read-only Firestore rule (see Rules).

## Flag

`IN_APP_NOTIFICATIONS_ENABLED` must be exactly `true` to write notifications. Unset or any other value means nothing is written; reading through `notificationsV1` still works and returns an empty list. Add it to the git-excluded `functions/.env.nom-nom-cp2` only once activation is approved.

## Events and recipients

The person who acted is never notified. Notifications are written inside the transaction of the action itself (`prepareGroupNotifications` reads, then `commitGroupNotifications` writes), so they commit only if the group change commits.

| Type | Action | Recipients | ID key |
|---|---|---|---|
| `member_joined` | `groupDiningV1` join | Host | new group version |
| `member_left` | non-host leave | Host | new group version |
| `all_ready` | preferences, or a leave, that makes every member ready (at least 2) | Host, unless the host made that change | new group version |
| `recommendations_ready` | final generation transaction | Every member except the host | generation ID |
| `restaurant_selected` | `select` (`source: group_recommendation`) or `selectAssistant` (`source: assistant`); `replaced` when a selection already existed | Every member except the host | selection ID |
| `all_voted` | the vote that completes a round (later changes, and rounds reopened with the votes already complete, do not count) | Host, unless the host cast that vote | selection ID and voting round |
| `restaurant_confirmed` | `confirm` | Every member except the host | selection ID and voting round |
| `group_closed` | host leaves | Every member except the host | new group version |

Not notified: individual votes, preference edits, unready, and voting reopened.

## Storage

`users/{uid}/notifications/{groupId}_{type}_{key}`:

`type`, `groupId`, optional `source` and `replaced`, `createdAt`, `expiresAt` (`createdAt` + 30 days), `read`, `readAt`.

Nothing else is stored: no group or member names, user IDs, Place IDs or other Google Places content, scores, Match %, preferences, votes, or AI conversation content. The group name is shown only at read time, and only while the reader is still a member of that group.

The deterministic ID makes every event idempotent. Before writing, the transaction reads each recipient's document and creates only missing ones, so retries neither duplicate a notification nor reset its read status. Recipients come from the member documents read in the same transaction.

## Reading: `notificationsV1`

Callable, `asia-southeast1`, signed-in users only, and only on `users/{auth.uid}/notifications`.

| Action | Behaviour |
|---|---|
| `summary` | Unread count, at most 100 (the app shows `9+` above 9) |
| `list` | `filter` `all` or `unread`, 20 per page, newest first, `cursor` `"{createdAtMillis}:{id}"`; adds `groupName` and `groupAvailable` (open and still a member) |
| `markRead` | Up to 50 IDs; skips missing or already read ones |
| `markAllRead` | Up to 5 transactions of 100 per call; returns `hasMore`, and the app repeats the call (at most 20 times) |

Every query filters `createdAt > now - 30 days`, so expired notifications are hidden before TTL deletes them.

## Required production configuration (separate approval)

**Composite index** (created 2026-12-14, `READY`): project `nom-nom-cp2`, database `(default)`, collection `notifications`, query scope Collection, index ID `CICAgJiUpoMK`.

| Field | Order |
|---|---|
| `read` | Ascending |
| `createdAt` | Descending |
| `__name__` | Descending (added by Firestore) |

```
gcloud firestore indexes composite create --project=nom-nom-cp2 --database='(default)' \
  --collection-group=notifications --query-scope=COLLECTION \
  --field-config=field-path=read,order=ascending \
  --field-config=field-path=createdAt,order=descending
```

Equivalent `firestore.indexes.json` entry (Firestore is not configured in `firebase.json`; deploy only with `--only firestore:indexes`, never rules):

```json
{"indexes": [{"collectionGroup": "notifications", "queryScope": "COLLECTION", "fields": [
  {"fieldPath": "read", "order": "ASCENDING"},
  {"fieldPath": "createdAt", "order": "DESCENDING"}]}]}
```

This one index serves every unread query: the Unread list, the `summary` count and each `markAllRead` page. They all filter `read == false` and `createdAt > now - 30 days` and order by `createdAt` and document ID, both descending. Keep that explicit order (`visible()` in `operations.ts`). Without it, Firestore orders the `createdAt` inequality ascending and asks for a second index (`read`, `createdAt` ascending); production confirmed this. The All list (`createdAt > cutoff`, newest first) uses the automatic single-field index.

Verified 2026-12-14 against production, on an unused path with no documents: all four query shapes run, and the count returns 0. Before the index existed, the three unread queries failed with "The query requires an index". Existing indexes are unchanged: there were no other composite indexes, and the field overrides (`__default__` and `assistantSessions.expiresAt`) are identical before and after.

If the index is ever missing, `summary`, the Unread list and `markAllRead` fail with `FAILED_PRECONDITION`. The app then shows no badge and an error state, and nothing is written.

**TTL policy** on `notifications.expiresAt`:

```
gcloud firestore fields ttls update expiresAt --collection-group=notifications \
  --enable-ttl --project=nom-nom-cp2
```

Unlike Assistant sessions, notifications have no subcollections, so TTL leaves nothing orphaned.

- **Retention.** The writer sets `expiresAt` to `createdAt + 30 days` (`notificationRetentionMs`); TTL only enforces it. Changing retention means changing the writer; the policy has no period of its own.
- **Deletion delay.** Firestore usually deletes an expired document within 24 hours of `expiresAt`, but does not guarantee when. Every `notificationsV1` query filters `createdAt > now - 30 days`, so an expired item is never shown, counted or marked read while it waits. A TTL deletion is a normal delete and does not trigger anything here.
- **Scope.** The policy applies to every collection named `notifications`, at any path. The only one is `users/{uid}/notifications`.

**Production verification, 2026-12-14** (with `IN_APP_NOTIFICATIONS_ENABLED` unset on every function):

- **Before:**
  - There were no TTL policies in `(default)`.
  - Field overrides were `__default__/fields/*` and `assistantSessions/fields/expiresAt`, the latter with indexing only and no TTL.
  - A collection-group count over `notifications` returned 0 documents, so enabling the policy affected no existing data.
- **Result:** after the command above, `ttlConfig.state` is `ACTIVE`, and it is the only TTL policy.
- **Indexing unchanged:**
  - The new `notifications/fields/expiresAt` field config inherits the default indexing (`usesAncestorConfig: true`).
  - The `__default__` and `assistantSessions/expiresAt` field configs and the composite index `CICAgJiUpoMK` (READY) are byte-identical to before.
- **Assistant cleanup unchanged:** Assistant sessions still have no TTL. `cleanupExpiredAssistantSessionsV1` (`00001-mif`) remains in `dry-run`, and both scheduler jobs are unchanged.

## Rules

**Deployed 2026-12-18** (Malaysia time; ruleset `1c9c4e90-eb76-4721-b1d0-2a2e8d6d82e3`). `firestore.group-phase1.rules` has `match /notifications/{notificationId}` under `match /users/{userId}`: the owner may `get`, and `list` with a limit of at most 20; every client write stays denied. The app's in-app banner uses it for one listener (`orderBy createdAt desc, limit 5`), which needs no new index. The bell, the Notification Centre and marking as read still use only `notificationsV1`. To roll back, release ruleset `e228d567-d344-42e7-8217-0e70535a300f` again: the banner stops and nothing else changes. Emulator tests cover the owner, another user, signed-out access, unbounded lists, collection-group queries and all writes.

**Before that**, clients could neither read nor write `users/{uid}/notifications`.

Verified read-only on 2026-12-14: `nom-nom-cp2` has one Firestore release, `cloud.firestore`, using ruleset `e228d567-d344-42e7-8217-0e70535a300f` (created 2026-12-09). Its single file is byte-identical to `firestore.group-phase1.rules`. It has no recursive wildcard (`{document=**}` or `{path=**}`), no `notifications` match, and no unconditional `allow`. Emulator tests against both local rule files deny client `get`, `list`, `create`, `update`, `delete` and collection-group queries on `notifications`; the same probe against an allow-all rule is not denied. Recheck before any future rules deployment, because a broad rule added later would expose this path.

## Account deletion

See also [ACCOUNT_DELETION.md](../ACCOUNT_DELETION.md) for the deployment record, rollback and limitations.

`deleteAccountV1` first leaves the user's active group, using the same transaction as the "leave" action (`leaveActiveGroupForAccountDeletion`). Then it runs `recursiveDelete(users/{uid})`, which removes the user's notifications, and finally deletes the Auth account.

- A deleted host closes the group. Remaining members get `group_closed` once. The host's member record, private preferences and name on the group are removed.
- A deleted member leaves as usual. The host gets `member_left`, and `all_ready` if that member was the only one not ready. Their entries in the current votes are removed.
- After the leave, the account is not a member of any group, so no new group notification targets it.
- If the active group cannot be resolved, for example because of a legacy conflict or the 200-open-group limit, nothing is deleted and the user can retry.
- A retry after a later failure finds no active group, so it repeats no leave and sends no notification.

Remaining risk: the user's ID token stays valid for up to an hour. A request made with it after the leave, such as joining a group again, is not blocked. The app signs out right after deletion.

## Deployment order

1. Create the composite index; wait until it is ready. *Done 2026-12-14.*
2. Deploy `notificationsV1`. *Done 2026-12-14 (`notificationsv1-00001-bub`).*
3. Deploy `groupDiningV1`, `groupRecommendationsV1` and `groupVotingV1` with the flag still unset (nothing is written). *Done 2026-12-14 (`groupdiningv1-00013-gah`, `grouprecommendationsv1-00010-quw`, `groupvotingv1-00010-tic`).*
   - The env file must also carry the live values `ASSISTANT_HISTORY_REFERENCES_ENABLED=true` and `ASSISTANT_SESSION_CLEANUP_MODE=dry-run`.
   - A Firebase deploy replaces a function's env vars with the file's contents. Without these two values, `groupVotingV1` would lose its history-reference flag.
4. Enable TTL. *Done 2026-12-14 (ACTIVE).*
5. The owner sets `IN_APP_NOTIFICATIONS_ENABLED=true` in the env file; redeploy only those three writer functions. *Done 2026-12-14 (`groupdiningv1-00014-jof`, `grouprecommendationsv1-00011-juh`, `groupvotingv1-00011-sul`; only the flag changed). Rollback: remove the flag from the env file and redeploy the same three functions. Existing notifications stay readable and expire through TTL.*
