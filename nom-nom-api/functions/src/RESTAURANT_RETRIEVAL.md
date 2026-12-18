# Restaurant retrieval and cuisine classification

How each feature finds restaurants, what is known to be imperfect, and how this
relates to the frozen offline evaluation. Last checked 19 December 2026.

## How each feature searches

| Feature | Google requests | Cuisine in the search |
|---|---|---|
| Bite Directory, Home map, Individual Recommendation | 1 | Only a selected cuisine filter. Saved cuisines affect scoring, not the search. |
| AI Assistant | Up to 3 | Chat request first, otherwise saved cuisines |
| Group Dining | Up to 3 | All members' cuisines, plus a general nearest search |

- **AI Assistant** (`recommendation/retrieval`): a named food is searched first
  in the chosen area. If fewer than five eligible places are found, the same
  food is searched further away, then the wider cuisine. A hard distance limit
  is never exceeded. Places that do not clearly match the request are marked
  `broaderSuggestion`. This is a label only: eligibility, CBF, AHP, TOPSIS,
  Match % and order never read it. It is separate from the budget "Alternative"
  group.
- **Group Dining** (`group-dining/balanced-retrieval.ts`): adjusts the evaluated
  engine's own requests one for one, from outside the engine. Each cuisine
  search asks for 20 places. With three or more cuisines, the second search goes
  to those crowded out of the first. Cuisine remains a soft preference and the
  general search always runs, so trade-offs remain possible.
- **App labels**: Google's main type decides the cuisine label and map marker.
  Match scores and cuisine filters are decided by the backend.

## Known limitations

### Google Places classification

- Cuisine evidence comes from Google's types. Google sometimes assigns a wrong
  one, even as the main type. In a sample of one area (SS15, Subang Jaya,
  19 December 2026), a mixed-rice shop and a nasi lemak shop were both listed
  with Korean restaurant as their main type.
- Searching by main type only was compared with searching by any type, using the
  nearest 20 places. It removed about five wrong matches across Japanese, Korean
  and Cafe & Dessert, but also about five relevant or arguable ones, and did not
  remove the two above. It was not adopted.
- These are judgements from names and types in one area, not visits.

### Retrieval

- Individual Recommendation considers the nearest 20 places. A saved cuisine may
  therefore have no matching place to rank. Selecting the cuisine filter gives
  strict results.
- If no candidate matches a preferred cuisine, cuisine does not vary and is left
  out of the ranking, so Match % can be high without a cuisine match.
- Several Directory cuisine filters share one nearest-20 search.
- Directory with Halal and a cuisine filter checks the nearest 20 Google-listed
  Halal places. A direct Halal and Japanese search returned nothing in the
  sample area, so no change was made.
- Halal groups keep the engine's own searches, so a common cuisine can still
  crowd out a rarer one.
- Better group coverage does not guarantee a higher rank. Nearby places can
  still rank above a preferred cuisine.
- Cafe and dessert are one cuisine category. Specific foods rely on the
  Assistant passing the food as its search phrase.
- The Assistant recognises more Google types than the evaluated engine, so the
  same place can match a cuisine in the Assistant but not in Directory or Group
  Dining.
- The food-first search and its Gemini instruction have been tested with fake
  responses only, not yet against live services.

### App

- **Favourites classification**: Favourites keeps its earlier grouping, where
  every listed type counts equally and Local Food is checked first. A place whose
  main type is Japanese but is also tagged Malaysian is therefore "Local Food" in
  Favourites and "Japanese" elsewhere. This preserves the existing filter.
- **Reopened conversations**: only place references and ranks are stored, so
  "Broader suggestion" labels are not shown when a past chat is reopened.

## Frozen offline evaluation

- Evaluated commit: `1f78aa9250d4cffaea0e9d6fa758e41640d4fc64`.
- The evaluation ranks supplied fictional restaurants. It does not measure
  Google retrieval.

### Known engine checksum mismatch

The full evaluation package (`nomnom-cp2-evaluation`) checks 42 engine files
before running and stops if any differ. Against current code it stops, because
these files changed after the evaluation, in commits `5072af8` (7 December) and
`d0c9440` (13 December):

- `standard-recommendation/orchestrator.ts`
- `standard-recommendation/public-response.ts`
- `standard-recommendation/retrieval/contracts.ts`
- `standard-recommendation/retrieval/planner.ts`
- `standard-recommendation/retrieval/retrieve.ts`

Four of their compiled files differ too. The changes cover search and response
handling. The CBF, eligibility, AHP and TOPSIS files are unchanged, and the
smaller package (`offline-recommendation-evaluation`), which checks only scoring
files, still passes.

On 19 December 2026, the evaluated commit and current code gave identical
eligibility, weights, rankings and closeness values for all 12 scenarios
(210 restaurant and scenario pairs).

The check is working as intended. Do not edit the scripts, hashes or results to
bypass it. To run the full package again, build the evaluated commit separately
and point `NOMNOM_ENGINE_LIB` to its `lib/standard-recommendation` folder.

## Future work

These were considered and not implemented:

- A direct Halal and cuisine search in Directory.
- Searching by Google's main type only.
- A second Directory request for saved cuisines.
- Scoring a main type above a secondary one, or adding types to the evaluated
  engine. Both change scoring and need a new evaluation.
