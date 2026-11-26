/* eslint-disable valid-jsdoc */
import {
  BudgetEvidenceClassification,
  BudgetResultGroup,
  CandidateEvaluation,
  CandidateExclusionCode,
  InterpretedPreferences,
  RecommendationRequest,
} from "./contracts.js";
import {evaluateCandidate} from "./eligibility.js";
import {interpretPreferences} from "./preferences.js";
import {RecommendationRetrievalResult}
  from "./retrieval/contracts.js";

export interface CbfDiagnosticCounts {
  received: number;
  eligible: number;
  main: number;
  alternatives: number;
  excluded: number;
  exclusions: Partial<Record<CandidateExclusionCode, number>>;
  budgetGroups: Record<BudgetResultGroup, number>;
  budgetClassifications:
    Partial<Record<BudgetEvidenceClassification, number>>;
}

export interface CbfEligibilityResult {
  interpretedPreferences: InterpretedPreferences;
  mainResults: CandidateEvaluation[];
  alternatives: CandidateEvaluation[];
  excluded: CandidateEvaluation[];
  counts: CbfDiagnosticCounts;
  retrieval: RecommendationRetrievalResult;
}

/** Increments an auditable diagnostic counter. */
function increment<T extends string>(
  record: Partial<Record<T, number>>,
  key: T,
): void {
  record[key] = (record[key] ?? 0) + 1;
}

/** Ensures CBF and retrieval use the same explicit origin. */
function validateMatchingOrigin(
  preferences: InterpretedPreferences,
  retrieval: RecommendationRetrievalResult,
): void {
  const expected = preferences.origin;
  const actual = retrieval.origin;
  if (
    expected.source !== actual.source ||
    expected.latitude !== actual.latitude ||
    expected.longitude !== actual.longitude
  ) {
    throw new Error(
      "CBF preferences and retrieved candidates must use the same origin.",
    );
  }
}

/** Connects interpreted preferences to normalized retrieved candidates. */
export function integrateCbfEligibility(
  request: Omit<RecommendationRequest, "candidates">,
  retrieval: RecommendationRetrievalResult,
): CbfEligibilityResult {
  const interpretedPreferences = interpretPreferences({
    ...request,
    candidates: [],
  });
  validateMatchingOrigin(interpretedPreferences, retrieval);
  const evaluations = retrieval.candidates.map(
    (candidate) => evaluateCandidate(candidate, interpretedPreferences),
  );
  const mainResults = evaluations.filter(
    (item) => item.eligible && item.budgetGroup === "main",
  );
  const alternatives = evaluations.filter(
    (item) => item.eligible && item.budgetGroup === "alternative",
  );
  const excluded = evaluations.filter((item) => !item.eligible);
  const exclusions: CbfDiagnosticCounts["exclusions"] = {};
  const budgetClassifications:
    CbfDiagnosticCounts["budgetClassifications"] = {};
  const budgetGroups: Record<BudgetResultGroup, number> = {
    main: 0,
    alternative: 0,
    excluded: 0,
  };

  for (const evaluation of evaluations) {
    budgetGroups[evaluation.budgetGroup] += 1;
    for (const code of evaluation.exclusionCodes) increment(exclusions, code);
    for (const item of evaluation.evidence.budget) {
      increment(budgetClassifications, item.evidence.classification);
    }
  }

  return {
    interpretedPreferences,
    mainResults,
    alternatives,
    excluded,
    counts: {
      received: evaluations.length,
      eligible: mainResults.length + alternatives.length,
      main: mainResults.length,
      alternatives: alternatives.length,
      excluded: excluded.length,
      exclusions,
      budgetGroups,
      budgetClassifications,
    },
    retrieval,
  };
}
