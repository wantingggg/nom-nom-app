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

Each read card with current details also carries `currentFit` (Phase 4
Group Match tooltip): `{basis: "current_details", cuisine, budget, distance}`
with the codes `matched|likely|unconfirmed|none`, `within|possible|over|unknown`
and `within|beyond|unknown`. It is computed on every read from the fresh details
and the group's combined preferences, using the pipeline's own cuisine
(`matchCuisineEvidence`), budget (`classifyBudgetEvidence`) and straight-line
distance rules. The preferences are read in the same transaction that confirms
the result's `groupVersion` equals the group's version (every preference,
readiness or membership change bumps it), and the codes are attached only after
the end-of-read version check. Host and members receive the same codes. No
amounts, preference values or member data are returned, and nothing is stored.
`currentFit` is null without current details or consistent preferences. It
describes current details, not the reasons for the original score, and it is
not derived from `matchPercent`.

Unauthenticated callers receive `unauthenticated`; non-members receive
`permission-denied`. Generation is host-only and requires every member ready.
Concurrent generation returns `resource-exhausted`; a group or generation
change during work returns `aborted`. Reads with stale or missing results return
`failed-precondition`. Places failures produce unavailable cards rather than
substituting a different restaurant. Direct client writes are denied by the
existing rules, and the existing recursive cleanup removes result documents.
