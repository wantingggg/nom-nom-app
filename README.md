# Nom Nom

Nom Nom is a restaurant recommendation app for Malaysia, developed as a Final Year Project. It recommends nearby restaurants based on each user's food preferences, budget and distance, explains its suggestions where available, and helps groups choose a restaurant together. Restaurant data comes live from Google Places. Recommendations are ranked by a hybrid approach that combines content-based filtering (CBF) with AHP-weighted TOPSIS.

## Key features

- **Accounts:** sign up, email verification, login, password reset and account deletion (Firebase Authentication).
- **Dining preferences:** saved cuisines, budget per person, preferred distance, Halal requirement and location (current location or a chosen area).
- **Bite Directory:** list and Google Maps views of nearby restaurants, with search, autocomplete, cuisine and Refine filters. Recommendations show a Match percentage and a short explanation where available.
- **Restaurant details:** Google rating, estimated price, opening hours, photos with their required attribution, directions and Halal information.
- **AI Assistant:** a chat that interprets natural-language requests (food, area, budget, distance, Halal and priorities) using Gemini on Vertex AI, then ranks real places with the recommendation pipeline. Past conversations can be reopened.
- **Group Dining:** create or join a group with an invitation code, combine members' preferences, receive group recommendations, vote and confirm a restaurant.
- **Favourites and notifications:** saved restaurants and in-app notifications for group activity.

## Technologies

| Technology | Role |
|---|---|
| Flutter and Dart | Client app (`nom-nom-mobile`); iOS and Chrome were the tested targets |
| Google Maps SDK for iOS and Maps JavaScript API | Map view, called directly by the Flutter app |
| Firebase Authentication | Accounts and email verification |
| Cloud Firestore | User profiles, favourites, groups, votes, notifications and Assistant sessions |
| Cloud Functions for Firebase (TypeScript, Node.js 24) | Backend API, including the recommendation engine and scheduled cleanup, in region `asia-southeast1` |
| Firebase Hosting | Email-verification and password-reset pages |
| Vertex AI Gemini | Interprets AI Assistant messages into structured preferences; it does not rank restaurants |
| Google Places API (New) | Restaurant search, autocomplete, details and photos, called only from Cloud Functions |

## Recommendation approach

The recommendation engine runs inside Cloud Functions, in three stages.

**1. Content-based filtering (CBF) and eligibility.** Each candidate's Google place types are matched against the user's preferred cuisines. Hard requirements remove ineligible places: closed businesses, a required cuisine, a maximum distance, a minimum rating or a Halal requirement. Budget depends on its type:

| Budget | Effect |
|---|---|
| Soft (preference) | Affects only the price score in ranking; no place is excluded or labelled an Alternative |
| Flexible hard | Clearly over-budget places are excluded; places whose price cannot be confirmed are shown as Alternatives |
| Strict hard | Only places confirmed to be within budget are kept |

A place is confirmed within budget only when Google provides an estimated price range in MYR whose upper price is within the budget, and confirmed over budget only when its lower price exceeds it. Google's general price level (for example "$$") is relative, so on its own it never confirms that a place fits a specific MYR budget; such places, and those without price information, are treated as uncertain. Price information is often incomplete.

**2. AHP (Analytic Hierarchy Process).** Five criteria (cuisine match, distance, price, rating and popularity) are weighted from a pairwise comparison matrix, and the weights are checked with a consistency ratio. Priorities stated by the user, such as "distance is the most important", adjust the weights. A criterion that does not vary across the candidates is left out and its weight is redistributed.

**3. TOPSIS.** Eligible places are ranked by their relative closeness to the ideal solution. Distance and price are treated as costs and the other criteria as benefits.

The Match percentage is this closeness value, so it is relative to the current candidates, not an absolute score. It is shown with a recommendation explanation where available. When an earlier AI Assistant conversation is reopened, its recommendations keep their original order and rank labels. Only Place IDs and ranks are stored, so the original Match percentages and explanations are not shown.

Two implementations share this design:
- `standard-recommendation` serves the Bite Directory and Group Dining. It is the engine that was evaluated offline.
- `recommendation` serves the AI Assistant and adds its request interpretation and retrieval.

Each Google Places request returns at most 20 places. The Bite Directory makes one request; the AI Assistant and Group Dining make up to three. See [RESTAURANT_RETRIEVAL.md](nom-nom-api/functions/src/RESTAURANT_RETRIEVAL.md) for details.

## System architecture

```
Flutter app (iOS / web)
  ├── Google Maps SDK / Maps JavaScript API   map display
  ├── Firebase Authentication
  ├── Cloud Firestore                         reads and writes allowed by Security Rules
  └── Cloud Functions (callable, signed-in users only)
        ├── recommendation engine (CBF, AHP, TOPSIS)
        ├── Google Places API (New)           server-side key
        ├── Vertex AI Gemini                  AI Assistant interpretation
        └── Cloud Firestore                   groups, sessions and notifications
```

- The app never calls Google Places or Gemini directly. The Places key is held as a Secret Manager secret (`PLACES_API_KEY`).
- Restaurant details and photos are fetched when needed and are not stored permanently. Only Place IDs are kept, for example for favourites and past recommendations.
- Scheduled functions remove closed groups and expired Assistant sessions.

## Halal information

The app distinguishes two sources:

- **"Halal information from Google":** Google lists the place as a Halal restaurant. This is not proof of certification.
- **"Listed in Malaysia's Official Halal Directory":** a small number of places were manually checked against the official directory and recorded on the backend.

## Project structure

```
nom-nom-app/
├── nom-nom-mobile/                Flutter application
│   ├── lib/
│   │   ├── screens/               Auth, Directory, Home map, Assistant, Group Dining,
│   │   │                          Favourites, Notifications and Profile
│   │   ├── services/              Firebase, Cloud Functions, location and sharing
│   │   ├── models/, utils/        Data models and helpers
│   │   ├── widgets/, theme/       Shared UI components and styling
│   │   └── config/                Feature flags and Maps configuration
│   ├── test/                      Widget and unit tests
│   └── docs/                      Release build, location, Maps compliance and auth notes
└── nom-nom-api/
    ├── functions/
    │   ├── src/
    │   │   ├── standard-recommendation/  Evaluated CBF, AHP and TOPSIS engine
    │   │   ├── recommendation/           AI Assistant recommendation pipeline
    │   │   ├── assistant/                Gemini interpretation, sessions and history
    │   │   ├── group-dining/             Groups, voting and group recommendations
    │   │   └── notifications/            In-app notifications
    │   └── test/                  Backend unit and emulator tests
    ├── hosting/                   Email-verification and password-reset pages
    └── tools/halal-evidence/      Administrative scripts for official Halal records
```

## Setup and installation

### Requirements

- Flutter (stable; the final build used 3.44.2) with Dart 3.12.2 or later
- Node.js 24 and the Firebase CLI
- Xcode and an Apple signing team, for iOS builds
- A Firebase project with Authentication, Firestore, Cloud Functions and Hosting, and a Google Cloud project with the Places API (New), Maps SDK for iOS, Maps JavaScript API and Vertex AI enabled

### Configuration

The repository is configured for the original project. To use your own:

- Regenerate `nom-nom-mobile/lib/firebase_options.dart` and the platform Firebase files with the FlutterFire CLI.
- Replace the restricted Maps keys in `nom-nom-mobile/ios/Runner/AppDelegate.swift` and `nom-nom-mobile/web/index.html` with your own restricted keys.
- Store the Places key as a secret: `firebase functions:secrets:set PLACES_API_KEY`.
- Backend options (Assistant history and session cleanup, Group Dining options and notifications) are read from a local, untracked environment file in `nom-nom-api/functions`. Never commit this file or any keys.

### Run the app

Two features are compile-time flags. Both are **off** by default and must be set exactly to `true`, otherwise recommendations and the AI Assistant are disabled.

| Flag | Enables |
|---|---|
| `NOM_NOM_RECOMMENDATION_V1` | Personalised recommendations (Bite Directory and Group Dining) |
| `NOM_NOM_AI_ASSISTANT_V1` | AI Assistant |

> **macOS, fresh clone (Flutter 3.44.2):** `flutter pub get` fails with an `rsync` "mkdir … No such file or directory" error, because Flutter copies the iOS and macOS Swift packages into `build/` folders that do not exist yet in a new clone. Create them once, from `nom-nom-mobile`, before running `flutter pub get` (as in the commands below). The error was observed on macOS; the folders are harmless elsewhere.
>
> ```sh
> mkdir -p build/ios/SourcePackages build/macos/SourcePackages
> ```

```sh
cd nom-nom-mobile
mkdir -p build/ios/SourcePackages build/macos/SourcePackages   # macOS fresh clone only
flutter pub get

# Chrome
flutter run -d chrome \
  --dart-define=NOM_NOM_RECOMMENDATION_V1=true \
  --dart-define=NOM_NOM_AI_ASSISTANT_V1=true

# iPhone (release)
flutter build ios --release \
  --dart-define=NOM_NOM_RECOMMENDATION_V1=true \
  --dart-define=NOM_NOM_AI_ASSISTANT_V1=true
flutter install --release -d <device-id>
```

See [RELEASE_BUILD.md](nom-nom-mobile/docs/RELEASE_BUILD.md) for signing, checking the flags and common pitfalls.

### Backend

```sh
cd nom-nom-api/functions
npm install
npm run lint
npm run build
```

> **Before deploying,** run `firebase use` from `nom-nom-api` and confirm that the active project is the one you intend to change. The repository's default project is the original production project.

```sh
firebase deploy --only functions
```

## Testing and evaluation

- **Automated tests:**
  - Flutter: `flutter analyze` and `flutter test` in `nom-nom-mobile`.
  - Backend: `npm test` in `nom-nom-api/functions`. Firestore tests require the Firebase Emulator.
  - Hosting pages: `npm test` (unit) and `npm run test:emulators` in `nom-nom-api/hosting`.
- **Offline recommendation evaluation:**
  - Twenty simulated restaurants and twelve recommendation scenarios were graded for relevance by two assessors.
  - Four ranking methods were compared after the same eligibility filter: CBF, AHP-weighted sum (min–max normalisation), AHP-weighted sum (vector normalisation) and AHP-weighted TOPSIS.
  - Metrics were Precision@5 and NDCG@5, with hard-constraint compliance, and inter-assessor agreement measured by quadratic-weighted Cohen's kappa.
  - It measures ranking only, not Google retrieval.
- **Real-world evaluation:** AI Assistant scenarios (RW01–RW05) were run against live Google Places and Gemini. They checked request interpretation, hard and soft constraints, AHP priorities and the resulting rankings.
- **Usability evaluation:** participants used the app in user testing sessions and completed the System Usability Scale (SUS) questionnaire.

Methods, results and discussion for all evaluations are in the final project report.

## Evaluation reproducibility

The frozen offline evaluation was run on commit `1f78aa9` (`1f78aa9250d4cffaea0e9d6fa758e41640d4fc64`). Its package, including datasets, assessor grades and SHA-256 checksums, is archived separately from this repository.

Later commits improved search and response handling in `standard-recommendation`. The CBF, eligibility, AHP and TOPSIS files are unchanged. Because of those later commits, the full package's engine-hash check intentionally stops when run against the current code; to rerun it, build commit `1f78aa9` separately. These later improvements, and a comparison showing identical rankings, are documented in [RESTAURANT_RETRIEVAL.md](nom-nom-api/functions/src/RESTAURANT_RETRIEVAL.md#frozen-offline-evaluation).

## Known limitations

- **Google data quality:** cuisine depends on Google's place types, which are sometimes wrong. Estimated prices are often missing.
- **Halal information:** Google's Halal listing is not certification, and only a few places have official directory records.
- **Candidate limits:** the Bite Directory considers the nearest 20 places, so a saved cuisine may have no matching place.
- **Match percentage:** it is relative to the current candidates, and a high value does not by itself mean a cuisine match.
- **AI Assistant:** interpretation depends on Gemini and may misread unusual requests. Ranking itself is deterministic.
- **Test platforms:** testing focused on iOS and Chrome. Android and desktop builds were not verified.
- **Offline evaluation:** it used a small set of simulated restaurants and is not statistically representative.

Further technical notes are in `nom-nom-mobile/docs` and `nom-nom-api/functions/src`, including [FINAL_BACKEND_REVIEW.md](nom-nom-api/functions/src/FINAL_BACKEND_REVIEW.md).
