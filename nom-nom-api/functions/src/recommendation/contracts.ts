export const cuisineIds = [
  "local_food",
  "chinese",
  "indian",
  "japanese",
  "korean",
  "thai",
  "western",
  "indonesian",
  "vietnamese",
  "italian",
  "mexican",
  "middle_eastern",
  "cafe_dessert",
] as const;

export type CuisineId = typeof cuisineIds[number];

export type SearchOriginSource = "gps" | "selected_area" | "map_position";

export interface SearchOrigin {
  source: SearchOriginSource;
  latitude: number;
  longitude: number;
  label?: string;
}

export type HalalRequirementSource = "profile" | "directory" | "chatbot";
export type PreferenceSource = HalalRequirementSource;

export interface SavedProfilePreferences {
  cuisineIds?: CuisineId[];
  budgetMyr?: number | null;
  preferredDistanceKm?: number | null;
  halalRequired?: boolean;
}

export type DirectoryBudgetSelection =
  | {kind: "any"}
  | {kind: "up_to"; amountMyr: number; mode?: "flexible" | "strict"};

export type DirectoryDistanceSelection =
  | {kind: "any"}
  | {kind: "within"; maxKm: number};

export interface DirectoryPreferences {
  cuisineIds?: CuisineId[];
  budget?: DirectoryBudgetSelection;
  distance?: DirectoryDistanceSelection;
  minimumRating?: number | null;
  halalRequired?: boolean;
  openNowRequired?: boolean;
}

export interface ChatbotSoftPreferences {
  cuisineIds?: CuisineId[];
  budgetMyr?: number | null;
  preferredDistanceKm?: number | null;
}

export interface ChatbotHardRequirements {
  cuisine?: {
    cuisineIds: CuisineId[];
    matchMode?: "any" | "all";
  };
  budget?: {
    amountMyr: number;
    mode: "flexible" | "strict";
  };
  maxDistanceKm?: number | null;
  minimumRating?: number | null;
  halalRequired?: boolean;
  openNowRequired?: boolean;
}

export type AhpCriterion =
  | "cuisine_match"
  | "distance"
  | "price"
  | "rating"
  | "popularity";

export type AhpPriorityStatement =
  | {kind: "most_important"; criteria: AhpCriterion[]}
  | {
    kind: "more_important_than";
    criterion: AhpCriterion;
    otherCriterion: AhpCriterion;
    ratio?: number;
  }
  | {
    kind: "much_more_important_than";
    criterion: AhpCriterion;
    otherCriterion: AhpCriterion;
  }
  | {
    kind: "times_as_important";
    criterion: AhpCriterion;
    otherCriterion: AhpCriterion;
    ratio: number;
  }
  | {kind: "equally_important"; criteria: AhpCriterion[]};

export interface ChatbotPreferences {
  soft?: ChatbotSoftPreferences;
  hard?: ChatbotHardRequirements;
  ahpPriorities?: AhpPriorityStatement[];
}

export interface RecommendationRequest {
  origin: SearchOrigin;
  profile?: SavedProfilePreferences;
  directory?: DirectoryPreferences;
  chatbot?: ChatbotPreferences;
  candidates: RestaurantCandidate[];
}

export interface SourcedValue<T> {
  value: T;
  sources: PreferenceSource[];
}

export interface CuisineRequirement {
  cuisineIds: CuisineId[];
  matchMode: "any" | "all";
  source: "directory" | "chatbot";
}

export interface BudgetRequirement {
  amountMyr: number;
  mode: "flexible" | "strict";
  source: "directory" | "chatbot";
}

export interface CandidateBudgetEvidence {
  requirement: BudgetRequirement;
  evidence: BudgetEvidence;
  group: BudgetResultGroup;
}

export interface InterpretedPreferences {
  origin: SearchOrigin;
  soft: {
    cuisineIds: SourcedValue<CuisineId[]> | null;
    budgetMyr: SourcedValue<number> | null;
    preferredDistanceKm: SourcedValue<number> | null;
  };
  hard: {
    cuisineRequirements: CuisineRequirement[];
    budgetRequirements: BudgetRequirement[];
    maximumDistanceKm: SourcedValue<number> | null;
    minimumRating: SourcedValue<number> | null;
    halalRequired: boolean;
    halalSources: HalalRequirementSource[];
    openNowRequired: boolean;
    openNowSources: Array<"directory" | "chatbot">;
  };
  ahpPriorities: AhpPriorityStatement[];
}

export interface GoogleMoneyEvidence {
  currencyCode?: string | null;
  units?: string | number | null;
  nanos?: number | null;
}

export interface GooglePriceRangeEvidence {
  startPrice?: GoogleMoneyEvidence | null;
  endPrice?: GoogleMoneyEvidence | null;
}

export interface GooglePhotoAttributionEvidence {
  displayName: string;
  uri: string | null;
}

export type HalalEvidenceLevel =
  | "officially_verified"
  | "google_listed_halal"
  | "halal_unknown";

export interface ActiveOfficialHalalVerification {
  googlePlaceId: string;
  authority: string | null;
  certificateReference: string | null;
  officialPremiseName: string;
  officialPremiseAddress: string;
  branchDescriptor: string;
  sourceUrl: string;
  sourceCheckedAt: string;
  certificateValidThrough: string;
  nextReviewAt: string;
}

export type GoogleBusinessStatus =
  | "OPERATIONAL"
  | "CLOSED_TEMPORARILY"
  | "CLOSED_PERMANENTLY"
  | string;

export interface RestaurantCandidate {
  placeId?: string | null;
  name?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  primaryType?: string | null;
  types?: string[] | null;
  businessStatus?: GoogleBusinessStatus | null;
  rating?: number | null;
  userRatingCount?: number | null;
  priceRange?: GooglePriceRangeEvidence | null;
  priceLevel?: string | null;
  formattedAddress?: string | null;
  photoName?: string | null;
  photoGoogleMapsUri?: string | null;
  photoAttributions?: GooglePhotoAttributionEvidence[];
  openingHours?: GoogleOpeningHoursEvidence | null;
  /** Server-validated evidence; never populated directly from Google Places. */
  officialHalalVerification?: ActiveOfficialHalalVerification | null;
  /**
   * Server-set label only: not a clear match for the food or cuisine asked for
   * in chat. Never read by eligibility, CBF, AHP or TOPSIS.
   */
  broaderSuggestion?: boolean;
}

export interface GoogleOpeningHoursEvidence {
  openNow?: boolean | null;
  nextOpenTime?: string | null;
  nextCloseTime?: string | null;
  weekdayDescriptions?: string[] | null;
}

export type CuisineEvidenceKind =
  | "structured_type"
  | "name_keyword"
  | "none";

export interface CuisineMatchEvidence {
  cuisineId: CuisineId;
  score: 0 | 8 | 10;
  kind: CuisineEvidenceKind;
  matchedValue: string | null;
}

export type BudgetEvidenceClassification =
  | "likely_within_budget"
  | "possibly_within_budget"
  | "likely_over_budget"
  | "price_level_only"
  | "price_unavailable";

export type BudgetEvidenceSource =
  | "myr_price_range"
  | "google_price_level"
  | "none";

export interface BudgetEvidence {
  classification: BudgetEvidenceClassification;
  source: BudgetEvidenceSource;
  budgetMyr: number;
  lowerMyr: number | null;
  upperMyr: number | null;
  priceLevel: string | null;
  currencyCode: string | null;
  confidence: "high" | "low" | "unknown";
  note: string;
}

export type BudgetResultGroup = "main" | "alternative" | "excluded";

export type CandidateExclusionCode =
  | "missing_place_id"
  | "missing_coordinates"
  | "unsupported_food_service_type"
  | "business_closed"
  | "cuisine_mismatch"
  | "distance_exceeded"
  | "rating_missing_or_below_minimum"
  | "halal_evidence_missing"
  | "opening_status_unknown"
  | "not_open_now"
  | "budget_not_supported";

export interface CandidateEvidence {
  placeId: string | null;
  cuisine: CuisineMatchEvidence[];
  distanceKm: number | null;
  rating: number | null;
  userRatingCount: number | null;
  halalStatus: HalalEvidenceLevel;
  halalEvidenceSource:
    | "manual_official_directory"
    | "google_places_type"
    | "none";
  openingStatus: "open_now" | "closed_now" | "unknown";
  openingEvidenceSource: "google_current_opening_hours" | "none";
  budget: CandidateBudgetEvidence[];
  missingFields: Array<
    "coordinates" | "rating" | "review_count" | "price" | "opening_hours"
  >;
}

export interface CandidateEvaluation {
  candidate: RestaurantCandidate;
  eligible: boolean;
  budgetGroup: BudgetResultGroup;
  exclusionCodes: CandidateExclusionCode[];
  evidence: CandidateEvidence;
}

export interface RecommendationFoundationResponse {
  interpretedPreferences: InterpretedPreferences;
  mainResults: CandidateEvaluation[];
  alternatives: CandidateEvaluation[];
  excluded: CandidateEvaluation[];
  counts: {
    received: number;
    main: number;
    alternatives: number;
    excluded: number;
  };
}
