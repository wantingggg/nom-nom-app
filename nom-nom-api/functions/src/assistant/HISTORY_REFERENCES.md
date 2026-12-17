# Assistant historical recommendation references (Phase 3F.1)

## What is stored

When `ASSISTANT_HISTORY_REFERENCES_ENABLED` is exactly `"true"`, the commit transaction that creates a new recommendation generation also writes the following field on that generation's own assistant message (`users/{uid}/assistantSessions/{sid}/assistantMessages/{messageId}`):

```
recommendationPlaces: {
  version: 1,
  generationId,          // equals the message's recommendationGenerationId
  mainPlaceIds: [...],   // original order
  alternativePlaceIds: [...]
}
```

- **Source.** The values are copied from the server-created, validated `RecommendationReference` in the same transaction. Client-supplied IDs are never used. The document ID is the generation's `messageId`.
- **Bounds.** The field uses the same bounds as the existing reference: valid ID characters, at most 100 IDs in total, and no ID repeated.
- **Not stored:** names, addresses, ratings, coordinates, photos, opening hours, Match percentages, TOPSIS scores, ranks or explanation text.
- **When nothing is written:**
  - the flag is off
  - the turn keeps, clears or does not create a reference
  - the response kind is not `recommendation` or `no_results`
  - the commit fails: stale or concurrent revision, expired or marked session

## How it is read

- **Field.** When the same flag is on, `load_messages_page` adds `historicalRecommendation` to recommendation messages only. It is `{status: "available", mainPlaceIds, alternativePlaceIds}` or `{status: "unavailable"}`.
- **When it is available.** Only when the stored field is well-formed *and* its `generationId` equals the message's own `recommendationGenerationId`.
  - Legacy, pre-3F and malformed records are `unavailable`.
  - Nothing is reconstructed from the session's or another message's reference.
- **"Current".** This is still `currentRecommendation`: the exact session `messageId` plus `generationId`. Matching Place IDs never makes a message current.
- **No extra requests.** Paging fetches no restaurant details or photos, and makes no Places or Gemini requests.
- **Older clients.** `resume_chat` and the other response fields are unchanged. The stored field never appears in any response.

## Flutter display (Phase 3F.2)

- **Live recommendations are unchanged.** They keep Match percentages, explanations and Select for Group, including new recommendations sent after a conversation is resumed.
- **Restored recommendation messages:**
  - **Same restaurants as live.** The live response shows at most `assistantRecommendationDisplayLimit` (5) cards: main results, then alternatives. A restored message shows exactly those, with the same order and rank positions. The backend still stores every main and alternative Place ID, and the cap is applied only on display, so stored references are unchanged.
  - **Lazy loading.** They show a compact "View N earlier recommendations" button, where N is the same capped number. Details are fetched only when the user taps it, at most 5 Place IDs per batch. Results are kept in memory only, for as long as the message is shown.
  - **Batch and in-flight limits.** The batch size is also each section's limit on details requests in flight: "Show more" is disabled until the current requests settle (so batches never overlap), and Retry is disabled while 5 requests are in flight. There is no cross-section scheduler; each section enforces its own limit. While the display limit equals the batch size, "Show more" does not appear. It is kept, and tested at loader level, for a future larger limit.
  - **Selection authorization is unchanged.** The server still accepts any stored Place ID of the message (latest or historical). The app offers only the displayed five.
  - **Photos.** Cards show the first photo from fresh details whose Google source link passes `safePhotoSourceUri`, through the same thumbnail, photo-URL loader and author attribution as live cards (`historicalRestaurantFromDetails`). Without a valid photo they keep the placeholder.
  - **Current distance.** Cards show the straight-line distance from the device's current GPS fix to the freshly loaded coordinates, in the live format (`⭐ 4.7  ·  2.3 km`).
    - The fix is the screen's own `LocationService` GPS position, never a named search area.
    - It is requested once at startup, the existing request whose permission prompt is unchanged, and refreshed once each time the Assistant becomes active again. A refresh never prompts and does not change the live request origin.
    - Distance is omitted when there is no fix, when its accuracy is unknown or worse than 1 km, or when it is older than 15 minutes. A stale fix is dropped on reactivation.
    - A late fix updates the cards. Account changes discard the fix.
    - Neither distances nor coordinates are stored. A fix that goes stale while the screen stays in the foreground remains shown until the next rebuild or activation.
  - **Caption.** "Earlier recommendations · ranks show Nom Nom's original recommendation order; restaurant details and distances are current."

- **Rank labels:**
  - Main results are labelled `Rank #n` and alternatives `Alternative rank #n`, numbered within each group from the stored array order.
  - The backend orders each group by TOPSIS rank, but places all main results before alternatives. The stored order therefore does not establish a single global ranking across the two groups, so none is shown.
  - No Match percentage, score, explanation or Halal evidence is shown for an earlier recommendation.
- **Unavailable vs. failed:**
  - "Unavailable" is shown only when the details callable returns `not-found`, or returns another place. Since Phase 3F.2B, `restaurantDetails` returns `not-found` only for a confirmed Places HTTP 404 whose body reports `NOT_FOUND` (`src/place-details-errors.ts`).
  - Every other error (quota, network, 5xx, malformed responses and `invalid-argument`) is temporary and offers Retry. Every position keeps its original label.
  - A successful Places response must carry a valid `id`, a non-empty `displayName.text` and a finite in-range `location` (`essentialPlaceFields`). Otherwise `restaurantDetails` logs `places_details_malformed` and returns a retryable `internal` error; it never substitutes the requested Place ID, a generic name or zero coordinates. Optional fields (address, rating, photos, hours, reviews and so on) may be missing.
- **Select for Group** on restored cards: see Phase 3F.2B below.

## Group Dining selection from earlier responses (Phase 3F.2B)

Behind the same flag, Group Dining may select a restaurant from any valid earlier "recommendation" message, not only the latest one.

- **One resolver.** `resolveAssistantProvenance` (`src/group-dining/assistant-provenance.ts`) runs inside the existing selection transactions (`readAssistantSelectionContextInTransaction`, used by `assistantContext` and twice by `selectAssistant`). It reads `users/{uid}/assistantSessions/{sessionId}` under the authenticated uid and, when needed, `assistantMessages/{messageId}`.
- **Accepted only when:**
  - the session exists, has no deletion marker and has not expired at transaction time (`transactionTime`, as in Phase 3D); and either
  - **current:** the message is the session's `lastRecommendation` with exactly the requested generation (the pre-3F path, unchanged and flag-independent); or
  - **historical (flag on only):** the stored message has role `assistant`, `responseKind: "recommendation"`, `recommendationGenerationId` equal to the requested generation, and a valid, bounded `recommendationPlaces` with that same generation whose lists contain the Place ID.
- **Rejected:** a mismatched client generation (never replaced by the server's), a place from another message, `no_results`, clarification, explanation and user messages, malformed or inconsistent references, other users' and other conversations' messages, marked, expired or purged sessions.
- **Everything after provenance is unchanged:** host and membership checks, Halal validation against fresh details, dietary, membership and generation revisions, replacement (`expectedSelectionId`), confirmation, voting and the `requestId` fingerprint (which includes `messageId` and `generationId`).
- **Requests.**
  - `assistantContext` accepts `messageId` and `generationId` together; they replace the `sessionRevision` fence. One without the other is `invalid-argument`. Requests with only `sessionRevision` (older clients) behave exactly as before.
  - `recommendation` turn responses carry `recommendationReference: {messageId, generationId}`, and available `historicalRecommendation` values carry `generationId`, only with the flag on.
- **Configuration.** `groupVotingV1` and `assistantTurnV1` read the same module-level `ASSISTANT_HISTORY_REFERENCES_ENABLED`. With it off, only the current reference is selectable, by either request shape.
- **Existing selections** live in `groups/{id}/voting/current`, which stores no Assistant session data, so later recommendations, navigation or deleting the conversation do not change a selection already made.
- **Feature state.** `groupVotingV1` action `assistantFeature` returns only `{enabled: boolean}`, read in a read-only transaction from `systemConfig/groupAssistantSelection` through the same `assistantFeatureEpoch` check every selection uses (and `false` when the server switch is off). It is for display only: selection still re-checks the feature inside its own transaction.
- **Flutter.**
  - The latest live card keeps the original eager eligibility check; with AI Group Selection off its context request fails, so it shows no menu.
  - Earlier live cards and restored cards show the menu only while the screen-level `AssistantHostEligibility` reports an eligible host: a resolved active group, AI Group Selection on, and fresh group and selection snapshots (open, hosted by the user, at least two members, not confirmed). It makes one `activeGroup()` lookup and, with a group, one `assistantFeature` request per activation or refresh, for all cards; it reuses the shared group and selection watches. While a lookup is unresolved, after an error, or after an account or group change, the menu is hidden.
  - Tapping the menu checks the exact message and place with the server, then re-checks before the confirmation dialog. An `unavailable` answer triggers one shared re-check of the feature state.
  - Cards without provenance (older servers, flag off, `no_results`) offer no action, as before.
  - Live cards keep Match percentages; restored cards keep Rank labels.

## Follow-ups and more options (deployed 2026-12-16)

Comparisons, details and "more options" for restaurants already shown. First released in revision `assistantturnv1-00020-wus`. Later changes are listed under "Wording and retry refinements".

- **Interpretation.** Gemini returns only an intent (`converse`, `compare`, `details`, `more`) and what the user pointed at: positions, ranges, batches, or a name the user typed. It receives counts, the user's previous message and any pending question (`conversationContext`). It never receives restaurant names from Google, Place IDs or generation ids; `interpreterState` removes `shownList` and `pending` from the state first. Common greetings are answered from fixed text without Gemini.
- **One cumulative list.** `lastRecommendation` always keeps the complete reference. `state.shownList` stores the positions in it that were shown and the size of each batch, so positions, comparisons and the next batch use only shown restaurants. Hidden candidates are never compared. A reset clears the reference and tells the app (`conversationReset`) to drop its lists.
- **Live lists.** The app sends `client.generationId` while it still holds the details. When it matches the stored reference, the server returns `followup` and the app answers from memory, with no Places call. Nothing about the answer is stored.
- **Batches.** `more_results` returns the next Place IDs not shown yet, in the original order: the number the user asked for, at most 5, or 5 when they do not say. Each batch is saved as its own `recommendation` message with `recommendationPlaces` (the batch) and `recommendationRanks` (original places, for rank labels). The commit checks the batch against the stored reference in the transaction. Group Dining selects from it like any historical message.
- **Direct questions.** A search such as "the highest-rated ramen near me" is answered from every match. An answer from below the first five takes one of the five places (`display`), so five cards are shown in total and it never returns in a later batch. The message then also stores `recommendationShown`, the ranks shown first, so history shows the same cards.
- **One further search.** When every candidate has been shown, one more search runs with the same preferences, area and filters, excluding every Place ID already shown (at most 3 Places calls). It uses Text Search pages, because Nearby Search has none. `shownList.extraSearchUsed` prevents a second one, and `shownList.previous` points to the earlier reference messages so the list stays cumulative. The area grows only after the user agrees, and never when they set a maximum distance.
- **Reopened chats.** The app no longer holds the details, so the server compares current Google details for at most 5 restaurants, states what was covered, and answers "best match" from the saved order. Match scores and original reasons are never restored.
- **Stored text.** Only fixed sentences: the greeting replies, "Earlier recommendations were reviewed." and "More restaurant recommendations are ready."

**Compliance.** The only new stored values are list positions, batch sizes, a flag, and Nom Nom's own message and generation ids. Batches repeat Place IDs already stored under the rules above. Names, ratings, prices, distances, Match scores and reasons stay transient. The open question about stored order and grouping also covers `shown`, `recommendationRanks` and `recommendationShown`: after a direct question, the shown positions can indicate which restaurant answered it, although no Google value is stored.

**Deployment order.** Deploy `assistantTurnV1` first, with `ASSISTANT_HISTORY_REFERENCES_ENABLED` unchanged, then release the app. Apps from before this change keep working: they never send `client`, so they receive only existing statuses (comparisons arrive as `explanation` from current details, and "more" as a short message). `groupVotingV1` needs no change.

**Rollback.** Rolling the backend back is safe for stored data: the older code ignores `shownList`, `pending`, `recommendationRanks` and `recommendationShown`. Until each chat's next turn, it can include the positions and Nom Nom ids of `shownList` in the conversation state sent to Gemini; these contain no Place ID or Google content. The new app detects an older server from its `invalid-argument` reply, resends the turn once without `client`, and continues without follow-up support. That reply is sent before any interpretation, search or write, and both attempts carry the same `expectedRevision`, so one message cannot be saved twice. Timeouts and other errors are never resent. In history, the new fixed sentences show as "Earlier assistant message unavailable." and batch rank labels restart at 1 until the backend is updated again.

## Wording and retry refinements (backend deployed 2026-12-16)

Live in revision `assistantturnv1-00021-nur` (commit `56760d9`), with no environment, secret or rules change. Try again, bold text, short names and the live comparison layout are in the app, so they reach users with the next app build.

- **Friendlier fixed replies.** `conversationReplies` has one or two sentences per topic, chosen by the session revision, so a retried turn gets the same one and no extra Gemini request is made. History shows only whitelisted sentences (`storedConversationReplies`). Never remove a released sentence from that list, or saved chats lose it.
- **"Rating" or "reviews".** When Nom Nom has just asked which one the user means, the session keeps `pendingTarget` (scope and positions only) beside `pending` for one turn. A message that is only that answer is resolved without Gemini, for the same restaurants. Longer messages, and questions that used a restaurant name, are interpreted as usual.
- **App answers.** Bold text is a list of parts built by the app, never markup read from text, so names and messages cannot change how an answer is shown. Short names are used only in the app's conversational text and only while they identify one restaurant shown; cards keep the full Google name. A suggestion appears only for 2 to 5 restaurants from one ranking with a clear highest Match and comparable details.
- **Try again.** Retryable errors offer a button in the error bubble. It resends the same text with the original `expectedRevision`, only when tapped. If the server answers `aborted`, the app loads the saved chat: it either finds the message already saved, or shows the newer chat without sending anything.

**Compatibility.** `pendingTarget` is optional and holds no Google content. It is removed before anything is sent to Gemini. The refinements do not depend on each other: older apps work with the new backend (compared restaurants in a reopened chat show one detail per line), and the new app works with revision 00020.

**Rollback.** Revision 00020 ignores `pendingTarget` and drops it on the next turn. It shows the new fixed replies in saved chats as "Earlier assistant message unavailable." until the backend is updated again.

## Earlier answers in history (backend deployed 2026-12-17)

Live in revision `assistantturnv1-00022-juq` (commit `d4ed300`), with no environment, secret or rules change.

Comparison and details answers are not stored, because they contain Google restaurant data. The stored message stays the fixed sentence "Earlier recommendations were reviewed."

- **Friendlier text when loaded.** `earlierAnswerText` replaces that sentence, and the two explanation placeholders, only in the response. Existing chats improve without any write or migration, and the app needs no update for it. One text covers comparisons and single restaurants, because the saved message does not record which it was. It offers a new look at the latest information and never promises the original answer.
- **Attribution.** Comparison and restaurant answers shown as an explanation card now end with the Google Maps logo, using the same widget as restaurant cards. General explanations have none. This part needs an app build.

**Policy finding (checked 2026-12-17; an interpretation, not legal advice or Google approval).** The Terms of Service allow caching only where the Service Specific Terms permit it (§3.2.3(b)), and those permit Place IDs (§A.3) and 30-day coordinates (§15.3) for the Places API. Putting a name, rating or price into a sentence does not change that. The chat-history exceptions cover "Grounded Output" of Maps Experience Agent Tools (§10.2.2) and Grounding with Google Maps (Google Cloud terms §20(m)). Nom Nom uses neither product, so it does not rely on them.

**Possible future enhancement: "View Comparison".** A new comparison message could store the source message id, the compared positions and the metric, but no Google attributes and no winner. A button would then load current details on request, with the existing limit of 5 lookups. Not implemented. Earlier comparisons could not use it, the current answer may differ from the original, and the open question about stored order and grouping would also cover these positions.

## Known limitations

- **Attribution** uses the 12 dp logo everywhere, as decided by the project owner; the logo test still expects 16 dp. An answer that also mentions the official Halal directory names that source in its own text, above the same logo.
- **Name matching in a reopened chat** works for lists of up to 5 restaurants; longer lists need positions.
- **Priority-conflict turns** do not store message references, so only their latest version (through the session's current reference) can be selected for a group.
- **Feature-state changes** reach earlier and restored cards only on the next activation or refresh, or when a tap is refused with `unavailable`; there is no listener on `systemConfig`, which clients cannot read.
- **Deployment.** Earlier and restored cards need the `assistantFeature` action: against an older backend the feature state is unknown and they show no menu. `groupVotingV1`, `assistantTurnV1` and `restaurantDetails` were deployed together for this phase. `restaurantDetails` provides the Phase 3F.2B details error handling. Only `assistantTurnV1` (which writes references) and `groupVotingV1` (which authorizes selection from them) use `ASSISTANT_HISTORY_REFERENCES_ENABLED`, and those two must always carry the same value. Every function loads the shared env file, but `restaurantDetails` and the others never read this flag, so their value has no effect. Follow the controlled cutover in `RETENTION_CLEANUP.md`: pinned Firebase CLI 15.23.0, the IAM fence verified after the deploy, and optional deletion of the old revisions before public access returns. Leave the current AI Group Selection switch (`systemConfig/groupAssistantSelection`) unchanged during the cutover; toggling it issues a new `activationId`, which makes confirmed Assistant selections stale.

## Security

- Assistant subcollections are server-only. Both `firestore.group-phase1.rules` and `firestore.rules.candidate` match only `users/{userId}` itself, so clients cannot read, create, change or delete `assistantSessions` or `assistantMessages` (tested in `assistant-group-provenance-emulator.test.ts`). This must stay true: a client-writable `recommendationPlaces` would let a client authorize any Place ID.
- Message documents are created once in the commit transaction and never updated, so a message's references cannot change after commit.

## Retention

The field lives on message documents. It is therefore removed by:

- manual deletion (`purgeMarkedSession`)
- scheduled cleanup (`cleanupExpiredAssistantSessionsV1`)
- account deletion (`recursiveDelete` of `users/{uid}`)

No Firestore TTL is used on `assistantMessages`, so active conversations keep their older messages. The documented account-deletion race is unchanged.

## Google Maps Platform policy status (not a compliance approval)

- **Explicitly permitted.** Place IDs may be cached and stored: Service Specific Terms §3, and the Places API policies ("store place ID values indefinitely").
- **Explicitly prohibited, and therefore not stored here:**
  - caching other Places content
  - copying names, addresses or reviews

  See ToS §3.2.3(a) and (b).
- **Genuine uncertainty:**
  - ToS §3.2.3(g) says: "Customer will not modify any of the Google Maps Core Services' search results." Read broadly, this would concern Nom Nom's existing re-ranking and filtering, independently of this feature. Read by its heading ("Search Results Integrity") together with the Places policy guidance on disclosing ranking factors and on "Google's unmodified ranking", it targets altering results or presenting a changed list as Google's own.
  - Whether stored membership, order and grouping of Place IDs count as "content based on Google Maps Content" (§3.2.3(c)) is not addressed by the published text.
- **Interim position.** Lists are presented as Nom Nom's recommendations. Google data is shown fresh and unaltered, with attribution. No scores, ranks or Google content are persisted.
- **Phase 3F.2B.** Selecting from an earlier response also relies on these stored Place IDs. It stores nothing new (no restaurant snapshots, scores or explanations) and validates fresh details before any selection, but it is covered by the same open questions.
- **Assessment (2026-12-12).** The committed implementation was checked against the Terms of Service (last modified 26 Aug 2026), the Service Specific Terms (9 Dec 2026), the Places API policies (9 Dec 2026) and the Place IDs guide (19 Nov 2026). This is an interpretation of the published terms, not legal advice or Google approval.
  - **Explicitly permitted:**
    - storing Place IDs (Service Specific Terms §A.3; Places policies: "store place ID values indefinitely")
    - fetching fresh details when the user interacts, which the Places policies recommend: "Store exempt identifiers such as the place ID to fetch fresh details when a user interacts with a place"
    - showing Places content without a map, with attribution (§15.1)
    - treating `NOT_FOUND` as a possibly obsolete ID (Place IDs guide). The 30-day session retention keeps IDs far below the guide's 12-month refresh recommendation.
  - **Explicit restrictions, and how they are met:**
    - No other Google Maps content is stored: no names, addresses, ratings, coordinates, photos, Match percentages, scores, snapshots or explanations (§3.2.3(b)).
    - No coordinates are stored at all (§15.3).
    - Attribution stays on every historical card.
    - A Group Dining selection stores only the chosen `placeId`, after fresh validation.
  - **Remaining interpretive uncertainty:**
    - Whether the stored membership, order and main/alternative grouping count as "content based on Google Maps Content" (§3.2.3(c)). Google's examples all concern deriving geographic data, and the order is Nom Nom's own ranking rather than Google's search order.
    - Whether historical Rank labels engage §3.2.3(g). They show positions in Nom Nom's own earlier list, and the caption now reads "ranks show Nom Nom's original recommendation order; restaurant details and distances are current". Both questions are judged low risk but are not settled by the text.
  - **Concerns that already existed:** these are app-wide and predate Phase 3F. They are not introduced by it:
    - re-ranking and filtering Google results under §3.2.3(g)
    - the recommended disclosure of ranking factors
    - public Terms of Use and a Privacy Policy that incorporate Google's
    - attribution across all screens
    - §3.2.3(c)(vii), which bars using Google Maps Content to train, test or validate AI models
  - Google support states that it cannot give legal advice or grant exceptions, so formal confirmation would need legal counsel or Google Sales.
- **Decision.** The project owner accepted this assessment for the narrow design above and decided to activate the feature, in three steps:
  1. Deploy with `ASSISTANT_HISTORY_REFERENCES_ENABLED` unset, following the controlled cutover in `RETENTION_CLEANUP.md`.
  2. Complete the baseline smoke tests.
  3. As a separate step, set the flag to `true` on both `assistantTurnV1` and `groupVotingV1` together.

  The design must stay ID-only (ordered Place IDs, main/alternative grouping, fresh on-demand details, unchanged Group Dining authorization). Any change that stores more Google content needs a new assessment. Turning the flag off on both functions again stops storing new references, and stops stored references from authorizing group selection.
