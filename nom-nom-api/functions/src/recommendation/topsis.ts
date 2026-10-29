/* eslint-disable valid-jsdoc */
import {
  AhpCriterion,
  CandidateEvaluation,
  CuisineId,
  GoogleMoneyEvidence,
} from "./contracts.js";
import {classifyBudgetEvidence} from "./budget.js";
import {CbfEligibilityResult} from "./cbf-integration.js";
import {AhpFailure, AhpResult, AhpSuccess, calculateAhp, ahpCriteria}
  from "./ahp.js";

export type CriterionDirection = "benefit" | "cost";

export const criterionDirections: Record<AhpCriterion, CriterionDirection> = {
  cuisine_match: "benefit",
  distance: "cost",
  price: "cost",
  rating: "benefit",
  popularity: "benefit",
};

export interface RankingCriterionEvidence {
  originalValue: number | null;
  rankingValue: number | null;
  imputed: boolean;
  source: string;
  missing: boolean;
}

export interface RankedRecommendation {
  evaluation: CandidateEvaluation;
  criteria: Record<AhpCriterion, RankingCriterionEvidence>;
  topsisCloseness: number | null;
  topsisRank: number | null;
  displayPosition: number;
}

export interface RankingDiagnostics {
  eligibleCount: number;
  excludedCount: number;
  activeCriteria: AhpCriterion[];
  inactiveCriteria: AhpCriterion[];
  missingRatingsImputed: number;
  missingReviewCountsImputed: number;
  missingPricesImputed: number;
  noActiveCriteria: boolean;
}

export interface RankingSuccess {
  status: "ranked" | "unranked" | "empty";
  ahp: AhpSuccess;
  originalAhpWeights: Record<AhpCriterion, number>;
  effectiveTopsisWeights: Partial<Record<AhpCriterion, number>>;
  topsisCalculation: TopsisCalculation | null;
  globalOrder: RankedRecommendation[];
  displayOrder: RankedRecommendation[];
  excluded: CandidateEvaluation[];
  diagnostics: RankingDiagnostics;
}

export interface RankingFailure {
  status: "ahp_failure";
  ahp: AhpFailure;
  excluded: CandidateEvaluation[];
}

export type RecommendationRankingResult = RankingSuccess | RankingFailure;

export interface TopsisCalculation {
  normalizedMatrix: number[][];
  weightedMatrix: number[][];
  idealBest: number[];
  idealWorst: number[];
  distanceToBest: number[];
  distanceToWorst: number[];
  closeness: Array<number | null>;
}

/** Calculates a median without modifying its source values. */
function median(values: number[]): number {
  const sorted = [...values].sort((left, right) => left - right);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ?
    (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle];
}

/** Parses a Google Money value only when it is a valid MYR amount. */
function myrAmount(
  value: GoogleMoneyEvidence | null | undefined,
): number | null {
  if (value?.currencyCode?.toUpperCase() !== "MYR") return null;
  const units = typeof value.units === "number" ? value.units :
    Number(value.units);
  const nanos = value.nanos ?? 0;
  return Number.isFinite(units) && Number.isFinite(nanos) ?
    units + nanos / 1_000_000_000 : null;
}

const priceLevelValues: Record<string, number> = {
  PRICE_LEVEL_FREE: 0,
  PRICE_LEVEL_INEXPENSIVE: 1,
  PRICE_LEVEL_MODERATE: 2,
  PRICE_LEVEL_EXPENSIVE: 3,
  PRICE_LEVEL_VERY_EXPENSIVE: 4,
};

/** Returns the ranking penalty for budget evidence. */
function budgetPenalty(
  classification: ReturnType<typeof classifyBudgetEvidence>["classification"],
): number {
  if (classification === "likely_within_budget") return 0;
  if (classification === "likely_over_budget") return 1;
  return 0.5;
}

/** Builds cuisine ranking evidence while preserving OR and AND semantics. */
function cuisineEvidence(
  evaluation: CandidateEvaluation,
  cbf: CbfEligibilityResult,
): RankingCriterionEvidence {
  const preferences = cbf.interpretedPreferences;
  const groups: Array<{ids: string[]; mode: "any" | "all"; source: string}> =
    preferences.hard.cuisineRequirements.map((requirement) => ({
      ids: requirement.cuisineIds,
      mode: requirement.matchMode,
      source: requirement.source,
    }));
  if (preferences.soft.cuisineIds !== null) {
    groups.push({
      ids: preferences.soft.cuisineIds.value,
      mode: "any",
      source: preferences.soft.cuisineIds.sources.join("+"),
    });
  }
  if (groups.length === 0) {
    return {
      originalValue: null,
      rankingValue: null,
      imputed: false,
      source: "inactive_no_cuisine_preference",
      missing: false,
    };
  }
  const scores = new Map(
    evaluation.evidence.cuisine.map((item) => [item.cuisineId, item.score]),
  );
  const groupScores = groups.map((group) => {
    const values = group.ids.map((id) => scores.get(id as CuisineId) ?? 0);
    return group.mode === "all" ? Math.min(...values) : Math.max(...values);
  });
  const score = groupScores.reduce((sum, value) => sum + value, 0) /
    groupScores.length;
  return {
    originalValue: score,
    rankingValue: score,
    imputed: false,
    source: groups.map((group) => `${group.source}:${group.mode}`).join(","),
    missing: false,
  };
}

/** Prepares price values using active budgets or comparable Google evidence. */
function priceEvidence(
  evaluations: CandidateEvaluation[],
  cbf: CbfEligibilityResult,
): RankingCriterionEvidence[] {
  const preferences = cbf.interpretedPreferences;
  const budgets = [
    ...preferences.hard.budgetRequirements.map((item) => ({
      amount: item.amountMyr,
      source: item.source,
    })),
    ...(preferences.soft.budgetMyr === null ? [] : [{
      amount: preferences.soft.budgetMyr.value,
      source: preferences.soft.budgetMyr.sources.join("+"),
    }]),
  ];
  if (budgets.length > 0) {
    return evaluations.map((evaluation) => {
      const classifications = budgets.map((budget) =>
        classifyBudgetEvidence(evaluation.candidate, budget.amount));
      const value = Math.max(...classifications.map((item) =>
        budgetPenalty(item.classification)));
      const missing = classifications.every((item) =>
        item.classification === "price_unavailable");
      return {
        originalValue: missing ? null : value,
        rankingValue: value,
        imputed: false,
        source: classifications.map((item, index) =>
          `${budgets[index].source}:${item.classification}`).join(","),
        missing,
      };
    });
  }

  const upperBounds = evaluations.map((item) =>
    myrAmount(item.candidate.priceRange?.endPrice));
  const knownUpperBounds = upperBounds.filter(
    (value): value is number => value !== null,
  );
  if (knownUpperBounds.length >= 2 &&
    Math.max(...knownUpperBounds) > Math.min(...knownUpperBounds)) {
    const replacement = median(knownUpperBounds);
    const minimum = Math.min(...knownUpperBounds);
    const range = Math.max(...knownUpperBounds) - minimum;
    return upperBounds.map((value) => ({
      originalValue: value,
      rankingValue: ((value ?? replacement) - minimum) / range,
      imputed: value === null,
      source: value === null ? "median_myr_upper_bound" : "myr_upper_bound",
      missing: value === null,
    }));
  }

  const levels = evaluations.map((item) => {
    const level = item.candidate.priceLevel;
    return level === null || level === undefined ? null :
      priceLevelValues[level] ?? null;
  });
  const knownLevels = levels.filter((value): value is number => value !== null);
  if (knownLevels.length >= 2 &&
    Math.max(...knownLevels) > Math.min(...knownLevels)) {
    const replacement = median(knownLevels);
    return levels.map((value) => ({
      originalValue: value,
      rankingValue: value ?? replacement,
      imputed: value === null,
      source: value === null ? "median_google_price_level" :
        "google_price_level",
      missing: value === null,
    }));
  }
  return evaluations.map((evaluation) => ({
    originalValue: upperBounds[evaluations.indexOf(evaluation)] ??
      (evaluation.candidate.priceLevel == null ? null :
        priceLevelValues[evaluation.candidate.priceLevel] ?? null),
    rankingValue: null,
    imputed: false,
    source: "inactive_insufficient_comparable_price_evidence",
    missing: evaluation.candidate.priceRange == null &&
      evaluation.candidate.priceLevel == null,
  }));
}

/** Prepares all five criterion values and ranking-only imputations. */
function prepareCriteria(
  evaluations: CandidateEvaluation[],
  cbf: CbfEligibilityResult,
): Array<Record<AhpCriterion, RankingCriterionEvidence>> {
  const knownRatings = evaluations.map((item) => item.evidence.rating)
    .filter((value): value is number => value !== null);
  const ratingMedian = knownRatings.length === 0 ? null : median(knownRatings);
  const knownCounts = evaluations.map((item) => item.evidence.userRatingCount)
    .filter((value): value is number => value !== null);
  const countMedian = knownCounts.length === 0 ? null : median(knownCounts);
  const prices = priceEvidence(evaluations, cbf);
  const preferredDistance = cbf.interpretedPreferences.soft
    .preferredDistanceKm?.value;

  return evaluations.map((evaluation, index) => {
    const distance = evaluation.evidence.distanceKm;
    const distanceCost = distance === null ? null : preferredDistance ===
      undefined ? distance : distance + Math.max(0, distance -
        preferredDistance);
    const rating = evaluation.evidence.rating;
    const count = evaluation.evidence.userRatingCount;
    return {
      cuisine_match: cuisineEvidence(evaluation, cbf),
      distance: {
        originalValue: distance,
        rankingValue: distanceCost,
        imputed: false,
        source: preferredDistance === undefined ? "haversine_km" :
          "haversine_soft_excess_cost",
        missing: distance === null,
      },
      price: prices[index],
      rating: {
        originalValue: rating,
        rankingValue: rating ?? ratingMedian,
        imputed: rating === null && ratingMedian !== null,
        source: rating === null ? "median_known_rating" : "google_rating",
        missing: rating === null,
      },
      popularity: {
        originalValue: count,
        rankingValue: count === null && countMedian === null ? null :
          Math.log1p(count ?? countMedian as number),
        imputed: count === null && countMedian !== null,
        source: count === null ? "median_known_review_count_log1p" :
          "google_review_count_log1p",
        missing: count === null,
      },
    };
  });
}

/** Applies standard vector-normalized TOPSIS to an active decision matrix. */
export function calculateTopsis(
  matrix: number[][],
  directions: CriterionDirection[],
  weights: number[],
): TopsisCalculation {
  const columnCount = weights.length;
  const denominators = Array.from({length: columnCount}, (_, column) =>
    Math.sqrt(matrix.reduce((sum, row) => sum + row[column] ** 2, 0)));
  const normalizedMatrix = matrix.map((row) => row.map(
    (value, column) => denominators[column] === 0 ? 0 :
      value / denominators[column],
  ));
  const weightedMatrix = normalizedMatrix.map((row) => row.map(
    (value, column) => value * weights[column],
  ));
  const idealBest = Array.from({length: columnCount}, (_, column) => {
    const values = weightedMatrix.map((row) => row[column]);
    return directions[column] === "benefit" ?
      Math.max(...values) : Math.min(...values);
  });
  const idealWorst = Array.from({length: columnCount}, (_, column) => {
    const values = weightedMatrix.map((row) => row[column]);
    return directions[column] === "benefit" ?
      Math.min(...values) : Math.max(...values);
  });
  const distanceToBest = weightedMatrix.map((row) => Math.sqrt(row.reduce(
    (sum, value, column) => sum + (value - idealBest[column]) ** 2,
    0,
  )));
  const distanceToWorst = weightedMatrix.map((row) => Math.sqrt(row.reduce(
    (sum, value, column) => sum + (value - idealWorst[column]) ** 2,
    0,
  )));
  const closeness = distanceToBest.map((best, index) => {
    const denominator = best + distanceToWorst[index];
    return denominator <= Number.EPSILON ? null :
      distanceToWorst[index] / denominator;
  });
  return {
    normalizedMatrix,
    weightedMatrix,
    idealBest,
    idealWorst,
    distanceToBest,
    distanceToWorst,
    closeness,
  };
}

/** Assigns stable TOPSIS ranks, sharing ranks for 1e-9 ties. */
function rankRecommendations(
  items: RankedRecommendation[],
): RankedRecommendation[] {
  const sorted = [...items].sort((left, right) => {
    const leftScore = left.topsisCloseness;
    const rightScore = right.topsisCloseness;
    if (leftScore !== null && rightScore !== null &&
      Math.abs(leftScore - rightScore) > 1e-9) return rightScore - leftScore;
    if (leftScore === null && rightScore !== null) return 1;
    if (leftScore !== null && rightScore === null) return -1;
    return (left.evaluation.evidence.placeId ?? "")
      .localeCompare(right.evaluation.evidence.placeId ?? "");
  });
  let previousScore: number | null = null;
  let previousRank: number | null = null;
  return sorted.map((item, index) => {
    let rank: number | null = null;
    if (item.topsisCloseness !== null) {
      rank = previousScore !== null &&
        Math.abs(item.topsisCloseness - previousScore) <= 1e-9 ?
        previousRank : index + 1;
      previousScore = item.topsisCloseness;
      previousRank = rank;
    }
    return {...item, topsisRank: rank};
  });
}

/** Ranks only CBF-eligible candidates, preserving final presentation groups. */
export function rankEligibleRecommendations(
  cbf: CbfEligibilityResult,
  ahpResult: AhpResult = calculateAhp(
    cbf.interpretedPreferences.ahpPriorities,
  ),
): RecommendationRankingResult {
  if ("message" in ahpResult) {
    return {status: "ahp_failure", ahp: ahpResult, excluded: cbf.excluded};
  }
  const eligible = [...cbf.mainResults, ...cbf.alternatives];
  const prepared = prepareCriteria(eligible, cbf);
  const activeCriteria = ahpCriteria.filter((criterion) => {
    const values = prepared.map((row) => row[criterion].rankingValue);
    if (values.some((value) => value === null)) return false;
    const numbers = values as number[];
    return numbers.length >= 2 &&
      Math.max(...numbers) - Math.min(...numbers) > 1e-12;
  });
  const inactiveCriteria = ahpCriteria.filter(
    (criterion) => !activeCriteria.includes(criterion),
  );
  const activeWeightTotal = activeCriteria.reduce(
    (sum, criterion) => sum + ahpResult.weights[criterion],
    0,
  );
  const effectiveTopsisWeights = Object.fromEntries(activeCriteria.map(
    (criterion) => [criterion, ahpResult.weights[criterion] /
      activeWeightTotal],
  )) as Partial<Record<AhpCriterion, number>>;
  const topsisCalculation = activeCriteria.length === 0 ? null :
    calculateTopsis(
      prepared.map((row) => activeCriteria.map(
        (criterion) => row[criterion].rankingValue as number,
      )),
      activeCriteria.map((criterion) => criterionDirections[criterion]),
      activeCriteria.map((criterion) =>
        effectiveTopsisWeights[criterion] as number),
    );
  const closeness = topsisCalculation?.closeness ?? eligible.map(() => null);
  const initial = eligible.map((evaluation, index): RankedRecommendation => ({
    evaluation,
    criteria: prepared[index],
    topsisCloseness: eligible.length === 1 ? null : closeness[index],
    topsisRank: null,
    displayPosition: 0,
  }));
  const globalOrder = eligible.length === 1 ? [{
    ...initial[0],
    topsisRank: 1,
  }] : rankRecommendations(initial);
  const displayOrder = [...globalOrder].sort((left, right) => {
    const groupDifference = left.evaluation.budgetGroup ===
      right.evaluation.budgetGroup ? 0 :
      left.evaluation.budgetGroup === "main" ? -1 : 1;
    if (groupDifference !== 0) return groupDifference;
    const leftRank = left.topsisRank ?? Number.MAX_SAFE_INTEGER;
    const rightRank = right.topsisRank ?? Number.MAX_SAFE_INTEGER;
    if (leftRank !== rightRank) return leftRank - rightRank;
    return (left.evaluation.evidence.placeId ?? "")
      .localeCompare(right.evaluation.evidence.placeId ?? "");
  }).map((item, index) => ({...item, displayPosition: index + 1}));
  const positionById = new Map(displayOrder.map((item) => [
    item.evaluation.evidence.placeId,
    item.displayPosition,
  ]));
  const globalWithPositions = globalOrder.map((item) => ({
    ...item,
    displayPosition: positionById.get(item.evaluation.evidence.placeId) ?? 0,
  }));
  return {
    status: eligible.length === 0 ? "empty" :
      activeCriteria.length === 0 ? "unranked" : "ranked",
    ahp: ahpResult,
    originalAhpWeights: {...ahpResult.weights},
    effectiveTopsisWeights,
    topsisCalculation,
    globalOrder: globalWithPositions,
    displayOrder,
    excluded: cbf.excluded,
    diagnostics: {
      eligibleCount: eligible.length,
      excludedCount: cbf.excluded.length,
      activeCriteria,
      inactiveCriteria,
      missingRatingsImputed: prepared.filter(
        (row) => row.rating.imputed,
      ).length,
      missingReviewCountsImputed: prepared.filter(
        (row) => row.popularity.imputed,
      ).length,
      missingPricesImputed: prepared.filter(
        (row) => row.price.imputed,
      ).length,
      noActiveCriteria: activeCriteria.length === 0,
    },
  };
}
