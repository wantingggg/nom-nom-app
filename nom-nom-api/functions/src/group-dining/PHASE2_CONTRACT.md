# Group recommendation callable

`groupRecommendationsV1` requires Firebase Authentication and a `groupId`.
The host invokes `generate`; this returns the standard recommendation response
for that request, plus the committed `generationId` and `groupVersion`. All members may invoke `status`, returning `idle`,
`generating`, `ready`, or `stale`. An authorized member invokes `read` to
retrieve the latest generation's ordered `mainResults` and `alternatives`.

Each read card contains its exact `placeId`, `detailsStatus` (`current` or
`unavailable`) and current provider `details`, or null if details are missing.
The response includes `generationId`, `groupVersion` and `detailsSource`.
Cards retain their committed order even when details are unavailable. Halal
labels describe current evidence; Google-listed Halal is not official
certification. An official label is returned only after registry validation.

Only Place IDs and generation metadata are retained. Consequently,
`matchPercent`, `historicalRank` and `historicalExplanation` are null and
`historicalRankingAvailable` is false on a later read: fresh details cannot
reconstruct the original scores or reasons. The generating caller's immediate
response is the original pipeline output, not a fresh reconstruction.

Unauthenticated callers receive `unauthenticated`; non-members receive
`permission-denied`. Generation is host-only and requires every member ready.
Concurrent generation returns `resource-exhausted`; a group or generation
change during work returns `aborted`. Reads with stale or missing results return
`failed-precondition`. Places failures produce unavailable cards rather than
substituting a different restaurant. Direct client writes are denied by the
existing rules, and the existing recursive cleanup removes result documents.
