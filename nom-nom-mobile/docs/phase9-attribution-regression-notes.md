# Phase 9: Google attribution regression review

The following existing Flutter tests failed during Phase 3F and are deferred to Phase 9. Keep the tests and assertions intact until the implementation and applicable Google Maps Platform attribution requirements have been reviewed.

- `test/widgets/google_maps_attribution_test.dart` — `Google Maps attribution is visible and readable`: the test expects a 16-pixel logo height; the current widget uses 12 pixels.
- `test/widgets/google_photo_attribution_test.dart` — `shows available Google photo attribution`: the expected author text differs from the current rendered text, which includes trailing whitespace.
- `test/widgets/google_photo_attribution_test.dart` — `renders nothing when attribution is missing`: the current widget still builds an empty, keyed padding container.

Before final release, investigate the UI and test expectations against current Google Maps Platform attribution requirements, make any justified corrections, and rerun the complete Flutter suite. These failures are not resolved or waived by the Group Dining development/testing deployment decision.
