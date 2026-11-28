# Active membership rollout

Do not deploy this change until the existing membership data and concurrency behavior have been reviewed.

For read-only conflict discovery, an authorized operator can enumerate all `groups` whose status is `open`, read each group's `members` document IDs, and count distinct group IDs per UID. Do not read private preferences or invitation codes. Report only aggregate counts initially; handle any identifying detail privately and with the affected users' consent. Do not write, close, or delete groups as part of discovery. Accounts with more than one active membership must decide which group to leave through the normal app flow; a host leaving closes that room. Repeat the discovery immediately before cutover.

The legacy scan is limited to 200 open groups and fails closed above that limit. It performs reads proportional to the number of open groups on each active lookup, create, and join. A scalable migration/index design is required before that bound becomes a concern.

The old deployed callable does not use the per-account lock. A rolling replacement can briefly serve both revisions, so the new invariant is not guaranteed during rollout without a coordinated write freeze or another migration/cutover mechanism. Do not enable this implementation until that procedure is approved and verified.

## Read-only audit, 2026-11-29

The production audit found two open groups, two closed groups, two accounts in open groups, and one account belonging to both open groups. No membership-lock documents were present. No group or member data was changed. This is a point-in-time observation and must be repeated during cutover; it did not inspect nested data in closed groups. The affected account must choose a membership to leave using the existing application, with the host-closure consequences explained first.

The local emulator suite completed while reporting transaction lock timeouts and retries. The per-user lock, shared join-limit record and group document can all create contention; a passing retry test does not establish production latency or prove every warning harmless. Measure and investigate contention before deployment.

Until a validated migration and atomic cutover are available, retain the bounded reconciliation scan. After a consistent, complete backfill with conflict handling and a cutover that prevents old writers, a separately tested index-based lookup could remove that scan. Never roll back to a callable that allows unrestricted create/join while the invariant is required; use a tested compatible rollback or keep create/join disabled.

## Local gate and cutover limitation

The candidate callable now rejects create/join unless `GROUP_MEMBERSHIP_WRITES_ENABLED=true`. The callable passes this flag explicitly; the operation helper's default preserves direct-test compatibility. Leave, preferences, and lookup are not paused. The gate has local regression coverage. Preserve `GROUP_INVITATION_SIX_DIGIT_ENABLED=true` separately in any eventual production configuration.

A possible cutover is: deploy the lock-aware candidate with membership writes paused; prove that all old ungated executions have terminated; repeat the read-only conflict audit; test paused create/join and non-destructive permitted operations; then deploy the same candidate with the flag enabled. If anything fails before release, retain the paused candidate. After release, rollback must use a previously tested lock-enforcing revision or a paused lock-aware revision, never the old unrestricted source.

This is not yet a proven safe production procedure. Traffic moving to the new revision and waiting for an HTTP timeout do not prove that an old execution has stopped writing. The currently deployed old code does not consult this gate. An independently verifiable old-writer termination or fencing mechanism and a rehearsal are required before approving the transition. Do not treat the new flag as a retroactive fence.
