/* eslint-disable valid-jsdoc */
import {
  RecommendationFoundationResponse,
  RecommendationRequest,
} from "./contracts.js";
import {evaluateCandidate} from "./eligibility.js";
import {interpretPreferences} from "./preferences.js";

/** Builds Phase 1 interpreted preferences and grouped candidate evidence. */
export function buildRecommendationFoundation(
  request: RecommendationRequest,
): RecommendationFoundationResponse {
  const interpretedPreferences = interpretPreferences(request);
  const evaluations = request.candidates.map(
    (candidate) => evaluateCandidate(candidate, interpretedPreferences),
  );
  const mainResults = evaluations.filter(
    (evaluation) => evaluation.eligible && evaluation.budgetGroup === "main",
  );
  const alternatives = evaluations.filter(
    (evaluation) => evaluation.eligible &&
      evaluation.budgetGroup === "alternative",
  );
  const excluded = evaluations.filter((evaluation) => !evaluation.eligible);

  return {
    interpretedPreferences,
    mainResults,
    alternatives,
    excluded,
    counts: {
      received: evaluations.length,
      main: mainResults.length,
      alternatives: alternatives.length,
      excluded: excluded.length,
    },
  };
}
