# iOS release build

Two core features are compile-time flags in `lib/config/feature_flags.dart`, and both default to **off**:

| Flag | Enables |
|---|---|
| `NOM_NOM_RECOMMENDATION_V1` | Personalised recommendations (Home, Directory) |
| `NOM_NOM_AI_ASSISTANT_V1` | AI Assistant |

Every build must pass both as `--dart-define=…=true`. The value must be exactly `true`: `TRUE` or `1` leaves the feature off. A build without them still runs, but recommendations and the Assistant are silently disabled. `.vscode/launch.json` passes them for debug runs only.

## Prerequisites

- An iPhone connected by USB, unlocked, with Developer Mode on.
- Xcode signed in with the Personal Team (`G2W35K3LMS`). Bundle ID: `com.example.nomNomMobile`.
- Several GB of free disk space. Check with `df -h /`.

## Build and install

Run these from `nom-nom-mobile`:

```sh
FLUTTER=/Users/angelleong/Desktop/flutter/bin/flutter   # Flutter 3.44.2 stable

$FLUTTER devices                       # note the iPhone's device ID
$FLUTTER pub get

$FLUTTER build ios --release \
  --dart-define=NOM_NOM_RECOMMENDATION_V1=true \
  --dart-define=NOM_NOM_AI_ASSISTANT_V1=true

$FLUTTER install --release -d <device-id>
```

Alternatively, build and install in one step:

```sh
$FLUTTER run --release -d <device-id> \
  --dart-define=NOM_NOM_RECOMMENDATION_V1=true \
  --dart-define=NOM_NOM_AI_ASSISTANT_V1=true
```

On first install, trust the developer certificate on the iPhone: **Settings → General → VPN & Device Management**.

## Verify the flags were applied

Each `flutter build` or `flutter run` records its defines, base64-encoded, in `ios/Flutter/Generated.xcconfig`. The file is git-ignored. To decode them:

```sh
for x in $(sed -n 's/^DART_DEFINES=//p' ios/Flutter/Generated.xcconfig | tr ',' ' '); do echo "$x" | base64 -d; echo; done
```

The output must include both `NOM_NOM_RECOMMENDATION_V1=true` and `NOM_NOM_AI_ASSISTANT_V1=true`. In the app, check that Home shows recommendations and that the Assistant opens a chat rather than an "unavailable" message.

## Pitfalls

- **Xcode builds:** building or archiving from Xcode reuses whatever defines the last Flutter command wrote to `Generated.xcconfig`. A later `flutter run` without the defines silently disables both features in the next Xcode build. Run the build command above last.
- **Profile expiry:** Personal Team provisioning profiles expire after 7 days, and the app then refuses to launch. Rebuild and reinstall within 7 days of a demo or assessment.
- **Signing errors:** if a build fails on signing, open `ios/Runner.xcworkspace` in Xcode once. Select the Personal Team under **Runner → Signing & Capabilities**, then rerun the build command.
