# Google Maps attribution and compliance review

**Review date:** 2026-12-15. Read-only. No code, assets, tests or configuration were changed.

**Sources** (none shows a "last updated" date; read on 2026-12-15):
- [Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies). The Android and iOS SDK policy pages state the same logo rules.
- The official logo kit, `Google_Maps_Attribution_Assets.zip`, linked from that page.

## Unresolved compliance issue: Google Maps logo height

**Status:** open. It must be resolved before public release. The project owner has reviewed this discrepancy and decided to keep the 12 dp logo (reconfirmed 2026-12-15).

| Requirement (Places API policies, "Logo size specification") | Current implementation (`GoogleMapsAttribution`, `lib/widgets/google_photo_attribution.dart`) | Result |
|---|---|---|
| "Minimum logo height: 16dp" / "Maximum logo height: 19dp" | `height: 12` (about 65 dp wide) | **Below the minimum** |
| "Minimum logo clear space: 10dp on left, right and top, 5dp on the bottom" | `EdgeInsets.fromLTRB(10, 10, 10, 5)` | Compliant |
| "Don't modify the logo in any way." "Maintain the aspect ratio" | `GoogleMaps_Logo_DarkGray_2x.png` is byte-identical to the official kit file (196×36 px). Only the height is set. | Compliant |
| Non-outlined logo on plain backgrounds | Dark gray, non-outlined, on plain card backgrounds | Compliant |
| Accessibility label "Google Maps" | `semanticLabel: 'Google Maps'` | Compliant |

- **Where it applies:** the same widget is used on Home, Directory, Favourites, Assistant (including earlier recommendations), Group matching, the selected-restaurant card and the restaurant details header.
- **Known test failure:** `test/widgets/google_maps_attribution_test.dart` expects a 16 dp height, which matches the official minimum. It fails until this issue is resolved. The test is intentionally left unchanged.
- **Smallest fix, when approved:** set the widget's height to 16 dp. Nothing else changes: same asset, padding, spacing and position, and the logo becomes about 87 dp wide. Then rerun the full Flutter suite.

## Compliant

- **Logo placement:** inside the same card as the Google content on every screen listed above.
- **Photo author credit:** "Photo by ‹author›" with a link to the author's profile, and "View photo on Google Maps" as the source link. The policy requires the author credit and access to the source photo. It sets no minimum size for author credits.
- **Reviews:** author avatar, name with profile link, relative time, a link to the review on Google Maps, and the notice "Reviews are provided in the order returned by Google Maps."
- **Storage:**
  - **Favourites:** stores Place IDs only, with details fetched fresh. Place IDs may be stored indefinitely.
  - **Group Dining:**
    - `recommendations/current` and `voting/current` store Place IDs.
    - The optional score snapshot stores only Nom Nom's own rank and score per Place ID, and is deleted with the group.
  - **Assistant:**
    - The session reference is ID-only. Production on 2026-12-15 had 28 ID-only references and 7 empty ones, and no full responses.
    - Earlier-recommendation references are ID-only.
    - Saved assistant replies are fixed status sentences.
    - Follow-up answers and "more options" (2026-12-16) add only list positions, batch sizes and Nom Nom's own ids. After a direct question ("the highest-rated ramen near me"), the shown positions can indicate which restaurant answered it; this falls under the same open question as stored order. Restaurant names and details from Google are not sent to Gemini.
    - Retention is 30 days.
  - **Halal records:** the Google Place ID plus the certifying authority's own data. That data is not Google content.
  - **Notifications:** no Places content.
  - **Coordinates:** none from Google. Profile locations come from device GPS and the platform geocoder, and the group location from the app's own list of Malaysian areas. The 30-day coordinate rule therefore does not apply.
- **Ranking disclosure (recommended):** "How Nom Nom ranks restaurants" and the explanation of the Match value.

## Uncertain interpretations (no action taken)

1. **Details screen containers.** The logo is in the header card only. The separate "Ratings & Reviews" and contact cards show Google content without their own logo. The policy asks for attribution "within the same visual container". This complies if the screen counts as one place-details view, but not if each card counts as a separate container.
2. **Author credit text size.** Credits are 8 pt. The policy sets no minimum for author credits, only that attribution is "visible and legible".
3. **Previously accepted questions** (see `nom-nom-api/functions/src/assistant/HISTORY_REFERENCES.md`). This review found no new evidence on either:
   - re-ranking Google results, under §3.2.3(g)
   - whether stored Place-ID order or Nom Nom scores count as "content based on Google Maps Content", under §3.2.3(c)

## Optional improvements (not required)

- Show the photo author's avatar. The policy asks for avatar, name and link "when space allows".

## Text attribution on Select Location (2026-12-19)

Places found by searching on Select Location are credited with the text "Google Maps" instead of the logo. The policy prefers the logo and allows text where space is limited. Treating this list as limited space is the project owner's decision.

| Requirement | Implementation (`_GoogleMapsText`, `lib/screens/home/location_picker_screen.dart`) |
|---|---|
| Exact text "Google Maps", not translated or wrapped | Fixed text on one line |
| Roboto, or a sans-serif body font | Roboto on the web, San Francisco on iOS |
| Normal weight, style and letter spacing | 400, normal, 0 |
| 12–16 sp | 12 |
| White, #1F1F1F or #5E5E5E, with at least 4.5:1 contrast | #5E5E5E on white (6.5:1) |
| In the same visual container, near its top or bottom | Last row of the results card |
| Google content is distinct from other content | Listed areas have their own card, without the text |

The logo on every other screen, and the open issue about its height, are unchanged.

The app writes area codes in capitals ("Ss 15" is shown as "SS 15"). Only the letter case of the name changes.

## Resolved after the review

Photo credits (2026-12-15): the trailing space in "Photo by …" was removed, and nothing is drawn when there is no credit. Author names, links and the source link are unchanged.
