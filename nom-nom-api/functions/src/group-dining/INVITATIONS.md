# Group Dining invitations

By default new rooms receive the existing 32-character hexadecimal code. The
server-only environment variable `GROUP_INVITATION_SIX_DIGIT_ENABLED=true`
enables cryptographically random six-digit codes, including leading zeroes.
Creation reserves the code transactionally and retries collisions. The mapping
is removed when the host closes the room. Previously issued 32-character
hexadecimal codes remain accepted while their rooms are open.

Every join attempt consumes a Firestore-backed budget before code validation:
five attempts per authenticated user and 100 attempts across the project in
each fixed 15-minute window. These limits apply to successful joins too. The
shared budget makes distributed guessing harder but can also temporarily block
legitimate users if exhausted. Authentication and generic invalid-code errors
are still required. The limit is not a guarantee against account abuse or
indefinite guessing, and it is not a substitute for operational monitoring.
Throttles emit the structured `group_join_throttled` log event without user IDs
or invitation codes. Alert on sustained throttling and review the global limit
before broader rollout. Limiter records expire 24 hours after their window and
the daily cleanup removes up to 200 expired records per run; backlogs can delay
deletion and should be monitored.

For private FYP testing, the million-code space still permits long-term
guessing despite the limits. Production security alerts are not currently
configured. Future work could add adaptive rate limiting, abuse monitoring and
optional invitation-code rotation.

The currently released mobile client accepts only legacy codes. Release a
compatible client before enabling the environment variable, or old clients will
be unable to join newly created rooms. A backend configuration deployment is
needed to enable the switch; do not enable it until compatible clients are ready.
