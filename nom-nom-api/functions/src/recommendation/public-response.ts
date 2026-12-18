import {publicExplanationContext} from "../explanation-context.js";
/* eslint-disable valid-jsdoc, require-jsdoc */
import {
  BudgetEvidence,
  BudgetResultGroup,
  CandidateExclusionCode,
  CuisineMatchEvidence,
  GoogleBusinessStatus,
  GoogleOpeningHoursEvidence,
  GooglePhotoAttributionEvidence,
  GooglePriceRangeEvidence,
  SearchOrigin,
} from "./contracts.js";
import {
  ExplanationCode,
  RecommendationExplanation,
  RecommendationOrchestrationResponse,
  RecommendationResultItem,
} from "./orchestrator.js";
import {RetrievalLimitation} from "./retrieval/contracts.js";

export type PublicRecommendationStatus =
  | "ranked"
  | "unranked"
  | "no_eligible_candidates"
  | "priority_conflict"
  | "ahp_solver_failure"
  | "ahp_validation_failure";

export type MissingDataCaveat =
  | "rating_unavailable"
  | "review_count_unavailable"
  | "price_unavailable"
  | "opening_hours_unavailable"
  | "halal_status_unavailable";

export interface PublicPriceAssessment {
  classification: BudgetEvidence["classification"];
  source: BudgetEvidence["source"];
  budgetMyr: number;
  lowerMyr: number | null;
  upperMyr: number | null;
  currencyCode: string | null;
  confidence: BudgetEvidence["confidence"];
  note: string;
}

export interface PublicRestaurantDisplay {
  placeId: string;
  name: string | null;
  formattedAddress: string | null;
  latitude: number;
  longitude: number;
  primaryType: string | null;
  types: string[] | null;
  businessStatus: GoogleBusinessStatus | null;
  rating: number | null;
  userRatingCount: number | null;
  priceRange: GooglePriceRangeEvidence | null;
  priceLevel: string | null;
  photoName: string | null;
  photoGoogleMapsUri: string | null;
  photoAttributions: GooglePhotoAttributionEvidence[];
  openingHours: GoogleOpeningHoursEvidence | null;
}

export interface PublicRecommendationItem {
  restaurant: PublicRestaurantDisplay;
  cuisineEvidence: CuisineMatchEvidence[];
  priceAssessments: PublicPriceAssessment[];
  distanceKm: number | null;
  halalStatus:
    | "officially_verified"
    | "google_listed_halal"
    | "halal_unknown";
  budgetGroup: Exclude<BudgetResultGroup, "excluded">;
  topsisRank: number | null;
  displayPosition: number;
  relativeCloseness: number | null;
  explanations: Array<{
    code: ExplanationCode;
    text: string;
    evidenceSource: string;
  }>;
  caveats: MissingDataCaveat[];
  /** Present only for places that do not clearly match the chat request. */
  broaderSuggestion?: true;
}

export interface PublicResultCounts {
  received: number;
  eligible: number;
  main: number;
  alternatives: number;
  excluded: number;
}

export interface PublicRecommendationError {
  code: "priority_conflict" | "solver_failure" | "validation_failure";
  message: string;
}

export interface PublicRecommendationResponse {
  explanationContext?: ReturnType<typeof publicExplanationContext>;
  status: PublicRecommendationStatus;
  origin: SearchOrigin;
  mainResults: PublicRecommendationItem[];
  alternatives: PublicRecommendationItem[];
  counts: PublicResultCounts;
  exclusionReasons: Partial<Record<CandidateExclusionCode, number>>;
  retrievalWarnings: RetrievalLimitation[];
  error: PublicRecommendationError | null;
}

function caveats(item: RecommendationResultItem): MissingDataCaveat[] {
  const missing = item.evaluation.evidence.missingFields;
  const values: MissingDataCaveat[] = [];
  if (missing.includes("rating")) values.push("rating_unavailable");
  if (missing.includes("review_count")) {
    values.push("review_count_unavailable");
  }
  if (missing.includes("price")) values.push("price_unavailable");
  if (missing.includes("opening_hours")) {
    values.push("opening_hours_unavailable");
  }
  if (item.evaluation.evidence.halalStatus === "halal_unknown") {
    values.push("halal_status_unavailable");
  }
  return values;
}

function publicExplanation(
  explanation: RecommendationExplanation,
): PublicRecommendationItem["explanations"][number] {
  return {
    code: explanation.code,
    text: explanation.text,
    evidenceSource: explanation.evidenceSource,
  };
}

function publicResult(
  item: RecommendationResultItem,
): PublicRecommendationItem {
  const candidate = item.evaluation.candidate;
  const evidence = item.evaluation.evidence;
  return {
    restaurant: {
      placeId: evidence.placeId as string,
      name: candidate.name ?? null,
      formattedAddress: candidate.formattedAddress ?? null,
      latitude: candidate.latitude as number,
      longitude: candidate.longitude as number,
      primaryType: candidate.primaryType ?? null,
      types: candidate.types ?? null,
      businessStatus: candidate.businessStatus ?? null,
      rating: evidence.rating,
      userRatingCount: evidence.userRatingCount,
      priceRange: candidate.priceRange ?? null,
      priceLevel: candidate.priceLevel ?? null,
      photoName: candidate.photoName ?? null,
      photoGoogleMapsUri: candidate.photoGoogleMapsUri ?? null,
      photoAttributions: (candidate.photoAttributions ?? []).map(
        (value) => ({...value}),
      ),
      openingHours: candidate.openingHours ?? null,
    },
    cuisineEvidence: evidence.cuisine.map((value) => ({...value})),
    priceAssessments: evidence.budget.map((value) => ({
      classification: value.evidence.classification,
      source: value.evidence.source,
      budgetMyr: value.evidence.budgetMyr,
      lowerMyr: value.evidence.lowerMyr,
      upperMyr: value.evidence.upperMyr,
      currencyCode: value.evidence.currencyCode,
      confidence: value.evidence.confidence,
      note: value.evidence.note,
    })),
    distanceKm: evidence.distanceKm,
    halalStatus: evidence.halalStatus,
    budgetGroup: item.evaluation.budgetGroup as Exclude<
      BudgetResultGroup, "excluded"
    >,
    topsisRank: item.topsisRank,
    displayPosition: item.displayPosition,
    relativeCloseness: item.topsisCloseness,
    explanations: item.explanations.map(publicExplanation),
    caveats: caveats(item),
    ...(candidate.broaderSuggestion === true ?
      {broaderSuggestion: true as const} : {}),
  };
}

/** Converts the auditable internal result into the callable's public DTO. */
export function toPublicRecommendationResponse(
  internal: RecommendationOrchestrationResponse,
  includeExplanationContext = false,
): PublicRecommendationResponse {
  if (!("diagnostics" in internal)) {
    return {
      status: internal.status,
      origin: internal.origin,
      mainResults: [],
      alternatives: [],
      counts: {
        received: internal.cbf.received,
        eligible: internal.cbf.eligible,
        main: internal.cbf.main,
        alternatives: internal.cbf.alternatives,
        excluded: internal.cbf.excluded,
      },
      exclusionReasons: {...internal.cbf.exclusions},
      retrievalWarnings: [...internal.retrieval.limitations],
      error: {...internal.error},
    };
  }
  return {
    status: internal.status,
    origin: internal.origin,
    ...(includeExplanationContext && internal.explanationContext ?
      {explanationContext: internal.explanationContext} : {}),
    mainResults: internal.mainResults.map(publicResult),
    alternatives: internal.alternatives.map(publicResult),
    counts: {
      received: internal.diagnostics.cbf.received,
      eligible: internal.diagnostics.cbf.eligible,
      main: internal.diagnostics.cbf.main,
      alternatives: internal.diagnostics.cbf.alternatives,
      excluded: internal.diagnostics.cbf.excluded,
    },
    exclusionReasons: {...internal.diagnostics.cbf.exclusions},
    retrievalWarnings: [
      ...internal.diagnostics.retrieval.limitations,
    ],
    error: null,
  };
}
