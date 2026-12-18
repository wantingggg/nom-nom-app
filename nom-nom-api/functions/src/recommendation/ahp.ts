/* eslint-disable valid-jsdoc */
import {AhpCriterion, AhpPriorityStatement} from "./contracts.js";

export const ahpCriteria: readonly AhpCriterion[] = [
  "cuisine_match",
  "distance",
  "price",
  "rating",
  "popularity",
];

export const defaultAhpMatrix: readonly (readonly number[])[] = [
  [1, 3, 3, 5, 5],
  [1 / 3, 1, 3, 3, 5],
  [1 / 3, 1 / 3, 1, 3, 3],
  [1 / 5, 1 / 3, 1 / 3, 1, 3],
  [1 / 5, 1 / 5, 1 / 3, 1 / 3, 1],
];

const randomIndex = 1.12;
const tolerance = 1e-10;
// The solver may stop with log-ratios up to `tolerance` past their limits, so
// a weight ratio held at exactly 9 can finish a few 1e-10 above it. This allows
// only that rounding; the solver still enforces the 1-to-9 limit itself.
const maximumRatio = 9 * Math.exp(2 * tolerance);
const maximumIterations = 10000;

export type AhpStatus =
  | "default"
  | "dynamic"
  | "priority_conflict"
  | "solver_failure"
  | "validation_failure";

export interface AhpSuccess {
  status: "default" | "dynamic";
  criteria: readonly AhpCriterion[];
  matrix: number[][];
  weights: Record<AhpCriterion, number>;
  weightVector: number[];
  consistencyRatio: number;
  iterations: number;
  priorities: AhpPriorityStatement[];
}

export interface AhpFailure {
  status: Exclude<AhpStatus, "default" | "dynamic">;
  message: string;
  priorities: AhpPriorityStatement[];
}

export type AhpResult = AhpSuccess | AhpFailure;

interface DifferenceConstraint {
  left: number;
  right: number;
  upper: number;
}

/** Converts a criterion name into its fixed AHP index. */
function criterionIndex(criterion: AhpCriterion): number {
  return ahpCriteria.indexOf(criterion);
}

/** Calculates weights using Chapter 3 column normalization and row averages. */
export function columnNormalizedWeights(
  matrix: readonly (readonly number[])[],
): number[] {
  const totals = ahpCriteria.map((_, column) =>
    matrix.reduce((sum, row) => sum + row[column], 0));
  return matrix.map((row) => row.reduce(
    (sum, value, column) => sum + value / totals[column],
    0,
  ) / row.length);
}

/** Calculates Saaty's consistency ratio for a five-criterion matrix. */
export function consistencyRatio(
  matrix: readonly (readonly number[])[],
  weights: readonly number[],
): number {
  const lambdaValues = matrix.map((row, index) =>
    row.reduce((sum, value, column) =>
      sum + value * weights[column], 0) / weights[index]);
  const lambdaMaximum = lambdaValues.reduce((a, b) => a + b, 0) /
    lambdaValues.length;
  const consistencyIndex = (lambdaMaximum - matrix.length) /
    (matrix.length - 1);
  return Math.max(0, consistencyIndex / randomIndex);
}

/** Maps a vector to a criterion-keyed record. */
function weightRecord(values: number[]): Record<AhpCriterion, number> {
  return Object.fromEntries(ahpCriteria.map(
    (criterion, index) => [criterion, values[index]],
  )) as Record<AhpCriterion, number>;
}

/** Checks dimensions, finite values, Saaty bounds, and reciprocity. */
function validMatrix(matrix: number[][]): boolean {
  if (matrix.length !== ahpCriteria.length) return false;
  for (let row = 0; row < matrix.length; row += 1) {
    if (matrix[row].length !== matrix.length) return false;
    for (let column = 0; column < matrix.length; column += 1) {
      const value = matrix[row][column];
      if (!Number.isFinite(value) || value < 1 / maximumRatio ||
        value > maximumRatio) return false;
      if (Math.abs(value * matrix[column][row] - 1) > tolerance) return false;
    }
  }
  return true;
}

/** Adds x_left - x_right <= upper to a constraint set. */
function upperConstraint(
  constraints: DifferenceConstraint[],
  left: number,
  right: number,
  upper: number,
): void {
  constraints.push({left, right, upper});
}

/** Adds an exact log-ratio relationship. */
function exactConstraint(
  constraints: DifferenceConstraint[],
  left: number,
  right: number,
  logRatio: number,
): void {
  upperConstraint(constraints, left, right, logRatio);
  upperConstraint(constraints, right, left, -logRatio);
}

/** Builds explicit priority and universal 1-to-9 ratio constraints. */
function buildConstraints(
  priorities: AhpPriorityStatement[],
): DifferenceConstraint[] | null {
  const constraints: DifferenceConstraint[] = [];
  const logNine = Math.log(9);
  for (let left = 0; left < ahpCriteria.length; left += 1) {
    for (let right = left + 1; right < ahpCriteria.length; right += 1) {
      upperConstraint(constraints, left, right, logNine);
      upperConstraint(constraints, right, left, logNine);
    }
  }

  for (const priority of priorities) {
    if (priority.kind === "most_important") {
      const top = [...new Set(priority.criteria.map(criterionIndex))];
      if (top.some((index) => index < 0) || top.length === 0) return null;
      const nonTop = ahpCriteria.map((_, index) => index)
        .filter((index) => !top.includes(index));
      for (const topIndex of top) {
        for (const otherIndex of nonTop) {
          upperConstraint(
            constraints,
            otherIndex,
            topIndex,
            -Math.log(2),
          );
        }
      }
      continue;
    }

    if (priority.kind === "equally_important") {
      const indices = [...new Set(priority.criteria.map(criterionIndex))];
      if (indices.some((index) => index < 0) || indices.length < 2) return null;
      for (let index = 1; index < indices.length; index += 1) {
        exactConstraint(constraints, indices[0], indices[index], 0);
      }
      continue;
    }

    const left = criterionIndex(priority.criterion);
    const right = criterionIndex(priority.otherCriterion);
    if (left < 0 || right < 0 || left === right) return null;
    if (priority.kind === "times_as_important") {
      if (!Number.isFinite(priority.ratio) ||
        priority.ratio < 1 || priority.ratio > 9) return null;
      exactConstraint(constraints, left, right, Math.log(priority.ratio));
      continue;
    }
    const explicitRatio = priority.kind === "more_important_than" ?
      priority.ratio : undefined;
    const ratio = priority.kind === "much_more_important_than" ? 5 :
      explicitRatio ?? 3;
    if (!Number.isFinite(ratio) || ratio < 1 || ratio > 9) return null;
    if (explicitRatio !== undefined) {
      exactConstraint(constraints, left, right, Math.log(ratio));
    } else {
      upperConstraint(constraints, right, left, -Math.log(ratio));
    }
  }
  return constraints;
}

/** Detects infeasible difference constraints using Bellman-Ford. */
function constraintsAreFeasible(constraints: DifferenceConstraint[]): boolean {
  const distances = ahpCriteria.map(() => 0);
  for (let iteration = 0; iteration < ahpCriteria.length; iteration += 1) {
    let changed = false;
    for (const constraint of constraints) {
      const candidate = distances[constraint.right] + constraint.upper;
      if (distances[constraint.left] > candidate + tolerance) {
        distances[constraint.left] = candidate;
        changed = true;
        if (iteration === ahpCriteria.length - 1) return false;
      }
    }
    if (!changed) return true;
  }
  return true;
}

/** Projects a point onto one pairwise upper-bound half-space. */
function project(
  point: number[],
  constraint: DifferenceConstraint,
): number[] {
  const result = [...point];
  const violation = point[constraint.left] - point[constraint.right] -
    constraint.upper;
  if (violation > 0) {
    result[constraint.left] -= violation / 2;
    result[constraint.right] += violation / 2;
  }
  return result;
}

/** Solves the least-change log-weight projection using Dykstra's algorithm. */
function solveLogWeights(
  baseline: number[],
  constraints: DifferenceConstraint[],
): {values: number[]; iterations: number} | null {
  let values = baseline.map(Math.log);
  const corrections = constraints.map(() => baseline.map(() => 0));
  for (let iteration = 1; iteration <= maximumIterations; iteration += 1) {
    const previous = [...values];
    for (let index = 0; index < constraints.length; index += 1) {
      const shifted = values.map(
        (value, coordinate) => value + corrections[index][coordinate],
      );
      const projected = project(shifted, constraints[index]);
      corrections[index] = shifted.map(
        (value, coordinate) => value - projected[coordinate],
      );
      values = projected;
    }
    const maximumChange = Math.max(...values.map(
      (value, index) => Math.abs(value - previous[index]),
    ));
    const maximumViolation = Math.max(...constraints.map((constraint) =>
      Math.max(0, values[constraint.left] - values[constraint.right] -
        constraint.upper)));
    if (maximumChange <= tolerance && maximumViolation <= tolerance) {
      return {values, iterations: iteration};
    }
  }
  return null;
}

/** Calculates default or semi-dynamic AHP weights with structured failures. */
export function calculateAhp(
  priorities: AhpPriorityStatement[] = [],
): AhpResult {
  const defaultMatrix = defaultAhpMatrix.map((row) => [...row]);
  const defaultWeights = columnNormalizedWeights(defaultMatrix);
  if (priorities.length === 0) {
    const ratio = consistencyRatio(defaultMatrix, defaultWeights);
    if (!validMatrix(defaultMatrix) || ratio > 0.10 + tolerance) {
      return {
        status: "validation_failure",
        message: "The default AHP matrix failed validation.",
        priorities,
      };
    }
    return {
      status: "default",
      criteria: ahpCriteria,
      matrix: defaultMatrix,
      weights: weightRecord(defaultWeights),
      weightVector: defaultWeights,
      consistencyRatio: ratio,
      iterations: 0,
      priorities,
    };
  }

  const constraints = buildConstraints(priorities);
  if (constraints === null || !constraintsAreFeasible(constraints)) {
    return {
      status: "priority_conflict",
      message: "The explicit AHP priority statements are contradictory.",
      priorities,
    };
  }
  const solution = solveLogWeights(defaultWeights, constraints);
  if (solution === null) {
    return {
      status: "solver_failure",
      message: "The semi-dynamic AHP solver did not converge.",
      priorities,
    };
  }
  const rawWeights = solution.values.map(Math.exp);
  const total = rawWeights.reduce((sum, value) => sum + value, 0);
  const weights = rawWeights.map((value) => value / total);
  const matrix = weights.map((left) => weights.map((right) => left / right));
  const ratio = consistencyRatio(matrix, weights);
  if (!validMatrix(matrix) || ratio > 0.10 + tolerance) {
    return {
      status: "validation_failure",
      message: "The adjusted AHP matrix failed reciprocity or CR validation.",
      priorities,
    };
  }
  return {
    status: "dynamic",
    criteria: ahpCriteria,
    matrix,
    weights: weightRecord(weights),
    weightVector: weights,
    consistencyRatio: ratio,
    iterations: solution.iterations,
    priorities,
  };
}
