# Group Dining invitations

New rooms receive a cryptographically random six-digit code, including leading
zeroes, when the server-only environment variable
`GROUP_INVITATION_SIX_DIGIT_ENABLED=true` is set. This is the production setting
on `groupDiningV1`. Without it, the server falls back to the original
32-character hexadecimal code. Creation reserves the code transactionally and
retries collisions. The mapping is removed when the host closes the room. The
server still accepts previously issued 32-character codes while their rooms are
open.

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

The current mobile client accepts only six-digit codes (`^[0-9]{6}$` in
`group_dining_screen.dart`). It cannot join a room that still has a legacy
32-character code. On 2026-12-15 the only open room used a six-digit code.
Keep the variable enabled: turning it off would give new rooms codes that the
current app cannot enter.
