/* eslint-disable valid-jsdoc */
import {
  BudgetEvidence,
  BudgetResultGroup,
  GoogleMoneyEvidence,
  RestaurantCandidate,
} from "./contracts.js";

interface MoneyAmount {
  amount: number;
  currencyCode: string;
}

/** Parses a Google Money value without converting its currency. */
function moneyAmount(money?: GoogleMoneyEvidence | null): MoneyAmount | null {
  if (money == null) return null;
  const units = typeof money.units === "number" ?
    money.units : Number(money.units);
  const nanos = money.nanos ?? 0;
  const currencyCode = money.currencyCode?.toUpperCase();
  if (
    !Number.isFinite(units) ||
    !Number.isFinite(nanos) ||
    currencyCode == null ||
    currencyCode.length === 0
  ) {
    return null;
  }
  return {amount: units + nanos / 1_000_000_000, currencyCode};
}

/** Classifies Google price evidence against an approximate MYR budget. */
export function classifyBudgetEvidence(
  candidate: RestaurantCandidate,
  budgetMyr: number,
): BudgetEvidence {
  if (!Number.isFinite(budgetMyr) || budgetMyr <= 0) {
    throw new Error("Budget must be a positive MYR amount.");
  }

  const start = moneyAmount(candidate.priceRange?.startPrice);
  const end = moneyAmount(candidate.priceRange?.endPrice);
  const currencies = [...new Set(
    [start?.currencyCode, end?.currencyCode].filter(
      (value): value is string => value != null,
    ),
  )];
  const isMyrRange = currencies.length === 1 && currencies[0] === "MYR";

  if (isMyrRange) {
    const lowerMyr = start?.amount ?? null;
    const upperMyr = end?.amount ?? null;

    if (upperMyr !== null && upperMyr <= budgetMyr) {
      return {
        classification: "likely_within_budget",
        source: "myr_price_range",
        budgetMyr,
        lowerMyr,
        upperMyr,
        priceLevel: candidate.priceLevel ?? null,
        currencyCode: "MYR",
        confidence: "high",
        note: "Google's approximate MYR upper price is within the budget.",
      };
    }
    if (lowerMyr !== null && lowerMyr > budgetMyr) {
      return {
        classification: "likely_over_budget",
        source: "myr_price_range",
        budgetMyr,
        lowerMyr,
        upperMyr,
        priceLevel: candidate.priceLevel ?? null,
        currencyCode: "MYR",
        confidence: "high",
        note: "Google's approximate MYR lower price exceeds the budget.",
      };
    }

    return {
      classification: "possibly_within_budget",
      source: "myr_price_range",
      budgetMyr,
      lowerMyr,
      upperMyr,
      priceLevel: candidate.priceLevel ?? null,
      currencyCode: "MYR",
      confidence: "high",
      note: "Google's approximate MYR evidence overlaps or only partly " +
        "covers the budget.",
    };
  }

  if (candidate.priceLevel != null) {
    return {
      classification: "price_level_only",
      source: "google_price_level",
      budgetMyr,
      lowerMyr: null,
      upperMyr: null,
      priceLevel: candidate.priceLevel,
      currencyCode: currencies[0] ?? null,
      confidence: "low",
      note: "Google price level is relative and does not prove an MYR " +
        "budget match.",
    };
  }

  return {
    classification: "price_unavailable",
    source: "none",
    budgetMyr,
    lowerMyr: null,
    upperMyr: null,
    priceLevel: null,
    currencyCode: currencies[0] ?? null,
    confidence: "unknown",
    note: currencies.length > 0 ?
      "The available price range is not a usable MYR range." :
      "No usable Google price evidence is available.",
  };
}

/** Maps budget evidence to a flexible or strict presentation group. */
export function budgetResultGroup(
  evidence: BudgetEvidence,
  mode: "flexible" | "strict",
): BudgetResultGroup {
  if (evidence.classification === "likely_within_budget") return "main";
  if (mode === "strict") return "excluded";
  if (evidence.classification === "likely_over_budget") return "excluded";
  return "alternative";
}
