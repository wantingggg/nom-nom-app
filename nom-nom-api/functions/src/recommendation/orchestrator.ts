import {publicExplanationContext} from "../explanation-context.js";
/* eslint-disable valid-jsdoc, require-jsdoc */
import {
  AhpCriterion,
  AhpPriorityStatement,
  ChatbotPreferences,
  CuisineId,
  DirectoryPreferences,
  RecommendationRequest,
  SavedProfilePreferences,
  SearchOrigin,
  cuisineIds,
} from "./contracts.js";
import {interpretPreferences} from "./preferences.js";
import {integrateCbfEligibility} from "./cbf-integration.js";
import {
  RankedRecommendation,
  RankingSuccess,
  rankEligibleRecommendations,
} from "./topsis.js";
import {
  PlacesTransport,
  RecommendationRetrievalResult,
  RetrievalMode,
} from "./retrieval/contracts.js";
import {retrieveRecommendationCandidates} from "./retrieval/retrieve.js";
import {GooglePlacesTransportError}
  from "./retrieval/google-places-client.js";
import {cuisineDisplayNames} from "./cuisine.js";
import {
  attachOfficialHalalVerifications,
  HalalVerificationRepository,
} from "./halal-verification.js";

type JsonObject = Record<string, unknown>;

export interface RecommendationCallableRequest {
  mode: RetrievalMode;
  origin: SearchOrigin;
  directory?: DirectoryPreferences;
  chatbot?: ChatbotPreferences;
  searchQuery?: string | null;
}

export interface RecommendationProfileLoadResult {
  exists: boolean;
  data: unknown;
}

export interface RecommendationOrchestratorDependencies {
  loadProfile(userId: string): Promise<RecommendationProfileLoadResult>;
  placesTransport: PlacesTransport;
  retrievalTimeoutMs?: number;
  /** Set by the Assistant only, when the user asks for more options. */
  continuation?: {excludePlaceIds: readonly string[]; additional: boolean};
  halalVerificationRepository?: HalalVerificationRepository;
  halalVerificationTimeoutMs?: number;
  now?: () => Date;
}

export type ExplanationCode =
  | "cuisine_structured_match"
  | "cuisine_name_inference"
  | "cuisine_not_supported"
  | "distance_approximate"
  | "budget_likely_within"
  | "budget_possible"
  | "budget_price_level_only"
  | "budget_unavailable"
  | "budget_likely_over"
  | "google_rating"
  | "google_rating_unavailable"
  | "google_popularity"
  | "google_popularity_unavailable"
  | "officially_verified_halal"
  | "google_listed_halal"
  | "halal_status_unavailable";

export interface RecommendationExplanation {
  code: ExplanationCode;
  text: string;
  evidenceSource: string;
}

export interface RecommendationResultItem extends RankedRecommendation {
  explanations: RecommendationExplanation[];
}

export interface RecommendationOperationalDiagnostics {
  retrieval: {
    callsUsed: number;
    maximumCalls: number;
    uniqueCandidates: number;
    targetReached: boolean;
    coverage: RecommendationRetrievalResult["coverage"];
    limitations: RecommendationRetrievalResult["limitations"];
  };
  cbf: {
    received: number;
    eligible: number;
    main: number;
    alternatives: number;
    excluded: number;
    exclusions: Record<string, number>;
    budgetGroups: Record<string, number>;
    budgetClassifications: Record<string, number>;
  };
  ranking: RankingSuccess["diagnostics"];
}

export interface RecommendationOrchestrationSuccess {
  explanationContext?: ReturnType<typeof publicExplanationContext>;
  status: "ranked" | "unranked" | "no_eligible_candidates";
  origin: SearchOrigin;
  mainResults: RecommendationResultItem[];
  alternatives: RecommendationResultItem[];
  excluded: RankingSuccess["excluded"];
  ahp: RankingSuccess["ahp"];
  originalAhpWeights: RankingSuccess["originalAhpWeights"];
  effectiveTopsisWeights: RankingSuccess["effectiveTopsisWeights"];
  topsisCalculation: RankingSuccess["topsisCalculation"];
  diagnostics: RecommendationOperationalDiagnostics;
}

export interface RecommendationOrchestrationAhpFailure {
  status: "priority_conflict" | "ahp_solver_failure" |
    "ahp_validation_failure";
  origin: SearchOrigin;
  error: {
    code: "priority_conflict" | "solver_failure" | "validation_failure";
    message: string;
  };
  retrieval: RecommendationOperationalDiagnostics["retrieval"];
  cbf: RecommendationOperationalDiagnostics["cbf"];
}

export type RecommendationOrchestrationResponse =
  | RecommendationOrchestrationSuccess
  | RecommendationOrchestrationAhpFailure;

export class RecommendationValidationError extends Error {}
export class RecommendationProfileError extends Error {}

export class RecommendationRetrievalError extends Error {
  constructor(
    readonly kind: "rate_limited" | "timeout" | "failed",
    message: string,
  ) {
    super(message);
  }
}

const cuisineIdSet = new Set<string>(cuisineIds);
const criterionSet = new Set<AhpCriterion>([
  "cuisine_match", "distance", "price", "rating", "popularity",
]);

function object(value: unknown, field: string): JsonObject {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new RecommendationValidationError(`${field} must be an object.`);
  }
  return value as JsonObject;
}

function optionalObject(value: unknown, field: string): JsonObject | null {
  return value === undefined ? null : object(value, field);
}

function number(
  value: unknown,
  field: string,
  minimum: number,
  maximum: number,
): number {
  if (typeof value !== "number" || !Number.isFinite(value) ||
    value < minimum || value > maximum) {
    throw new RecommendationValidationError(
      `${field} must be between ${minimum} and ${maximum}.`,
    );
  }
  return value;
}

function optionalPositiveNumber(
  value: unknown,
  field: string,
  maximum: number,
): number | null | undefined {
  if (value === undefined || value === null) return value;
  return number(value, field, Number.EPSILON, maximum);
}

function optionalBoolean(value: unknown, field: string): boolean | undefined {
  if (value === undefined) return undefined;
  if (typeof value !== "boolean") {
    throw new RecommendationValidationError(`${field} must be a boolean.`);
  }
  return value;
}

function enumValue<T extends string>(
  value: unknown,
  field: string,
  supported: readonly T[],
): T {
  if (typeof value !== "string" || !supported.includes(value as T)) {
    throw new RecommendationValidationError(
      `${field} has an unsupported value.`,
    );
  }
  return value as T;
}

function cuisineList(value: unknown, field: string): CuisineId[] {
  if (!Array.isArray(value) || value.length > cuisineIds.length ||
    value.some((item) => typeof item !== "string" ||
      !cuisineIdSet.has(item))) {
    throw new RecommendationValidationError(
      `${field} must contain only supported cuisine ids.`,
    );
  }
  return [...new Set(value as CuisineId[])];
}

function optionalCuisineList(
  value: unknown,
  field: string,
): CuisineId[] | undefined {
  return value === undefined ? undefined : cuisineList(value, field);
}

function searchOrigin(value: unknown): SearchOrigin {
  const raw = object(value, "origin");
  const source = enumValue(
    raw.source,
    "origin.source",
    ["gps", "selected_area", "map_position"] as const,
  );
  const label = raw.label;
  if (label !== undefined &&
    (typeof label !== "string" || label.trim().length === 0 ||
      label.length > 120)) {
    throw new RecommendationValidationError(
      "origin.label must be a non-empty string up to 120 characters.",
    );
  }
  return {
    source,
    latitude: number(raw.latitude, "origin.latitude", -90, 90),
    longitude: number(raw.longitude, "origin.longitude", -180, 180),
    ...(typeof label === "string" ? {label: label.trim()} : {}),
  };
}

function directoryPreferences(
  value: unknown,
): DirectoryPreferences | undefined {
  const raw = optionalObject(value, "directory");
  if (raw === null) return undefined;
  const budgetRaw = optionalObject(raw.budget, "directory.budget");
  const distanceRaw = optionalObject(raw.distance, "directory.distance");
  let budget: DirectoryPreferences["budget"];
  if (budgetRaw !== null) {
    const kind = enumValue(
      budgetRaw.kind,
      "directory.budget.kind",
      ["any", "up_to"] as const,
    );
    budget = kind === "any" ? {kind} : {
      kind,
      amountMyr: number(
        budgetRaw.amountMyr,
        "directory.budget.amountMyr",
        Number.EPSILON,
        10000,
      ),
      mode: budgetRaw.mode === undefined ? "flexible" : enumValue(
        budgetRaw.mode,
        "directory.budget.mode",
        ["flexible", "strict"] as const,
      ),
    };
  }
  let distance: DirectoryPreferences["distance"];
  if (distanceRaw !== null) {
    const kind = enumValue(
      distanceRaw.kind,
      "directory.distance.kind",
      ["any", "within"] as const,
    );
    distance = kind === "any" ? {kind} : {
      kind,
      maxKm: number(
        distanceRaw.maxKm,
        "directory.distance.maxKm",
        Number.EPSILON,
        500,
      ),
    };
  }
  const minimumRating = raw.minimumRating === undefined ||
    raw.minimumRating === null ? raw.minimumRating : number(
      raw.minimumRating,
      "directory.minimumRating",
      0,
      5,
    );
  return {
    cuisineIds: optionalCuisineList(raw.cuisineIds, "directory.cuisineIds"),
    ...(budget === undefined ? {} : {budget}),
    ...(distance === undefined ? {} : {distance}),
    ...(minimumRating === undefined ? {} : {minimumRating}),
    halalRequired: optionalBoolean(
      raw.halalRequired,
      "directory.halalRequired",
    ),
    openNowRequired: optionalBoolean(
      raw.openNowRequired,
      "directory.openNowRequired",
    ),
  };
}

function criterion(value: unknown, field: string): AhpCriterion {
  if (typeof value !== "string" || !criterionSet.has(value as AhpCriterion)) {
    throw new RecommendationValidationError(
      `${field} must be a supported AHP criterion.`,
    );
  }
  return value as AhpCriterion;
}

function criterionList(
  value: unknown,
  field: string,
  minimumLength: number,
): AhpCriterion[] {
  if (!Array.isArray(value)) {
    throw new RecommendationValidationError(`${field} must be an array.`);
  }
  const values = [...new Set(value.map(
    (item, index) => criterion(item, `${field}[${index}]`),
  ))];
  if (values.length < minimumLength) {
    throw new RecommendationValidationError(
      `${field} must contain at least ${minimumLength} criteria.`,
    );
  }
  return values;
}

function priorityStatement(
  value: unknown,
  index: number,
): AhpPriorityStatement {
  const field = `chatbot.ahpPriorities[${index}]`;
  const raw = object(value, field);
  const kind = enumValue(
    raw.kind,
    `${field}.kind`,
    [
      "most_important",
      "more_important_than",
      "much_more_important_than",
      "times_as_important",
      "equally_important",
    ] as const,
  );
  if (kind === "most_important" || kind === "equally_important") {
    return {
      kind,
      criteria: criterionList(
        raw.criteria,
        `${field}.criteria`,
        kind === "equally_important" ? 2 : 1,
      ),
    };
  }
  const base = {
    kind,
    criterion: criterion(raw.criterion, `${field}.criterion`),
    otherCriterion: criterion(
      raw.otherCriterion,
      `${field}.otherCriterion`,
    ),
  };
  if (base.criterion === base.otherCriterion) {
    throw new RecommendationValidationError(
      `${field} cannot compare a criterion with itself.`,
    );
  }
  if (kind === "times_as_important") {
    return {
      ...base,
      kind,
      ratio: number(raw.ratio, `${field}.ratio`, 1, 9),
    };
  }
  if (kind === "more_important_than") {
    return {
      ...base,
      kind,
      ...(raw.ratio === undefined ? {} : {
        ratio: number(raw.ratio, `${field}.ratio`, 1, 9),
      }),
    };
  }
  return {...base, kind};
}

function chatbotPreferences(value: unknown): ChatbotPreferences | undefined {
  const raw = optionalObject(value, "chatbot");
  if (raw === null) return undefined;
  const soft = optionalObject(raw.soft, "chatbot.soft");
  const hard = optionalObject(raw.hard, "chatbot.hard");
  let parsedSoft: ChatbotPreferences["soft"];
  if (soft !== null) {
    parsedSoft = {
      cuisineIds: optionalCuisineList(
        soft.cuisineIds,
        "chatbot.soft.cuisineIds",
      ),
      budgetMyr: optionalPositiveNumber(
        soft.budgetMyr,
        "chatbot.soft.budgetMyr",
        10000,
      ),
      preferredDistanceKm: optionalPositiveNumber(
        soft.preferredDistanceKm,
        "chatbot.soft.preferredDistanceKm",
        500,
      ),
    };
  }
  let parsedHard: ChatbotPreferences["hard"];
  if (hard !== null) {
    const cuisine = optionalObject(hard.cuisine, "chatbot.hard.cuisine");
    const budget = optionalObject(hard.budget, "chatbot.hard.budget");
    parsedHard = {
      ...(cuisine === null ? {} : {cuisine: {
        cuisineIds: cuisineList(
          cuisine.cuisineIds,
          "chatbot.hard.cuisine.cuisineIds",
        ),
        matchMode: cuisine.matchMode === undefined ? "any" : enumValue(
          cuisine.matchMode,
          "chatbot.hard.cuisine.matchMode",
          ["any", "all"] as const,
        ),
      }}),
      ...(budget === null ? {} : {budget: {
        amountMyr: number(
          budget.amountMyr,
          "chatbot.hard.budget.amountMyr",
          Number.EPSILON,
          10000,
        ),
        mode: enumValue(
          budget.mode,
          "chatbot.hard.budget.mode",
          ["flexible", "strict"] as const,
        ),
      }}),
      maxDistanceKm: optionalPositiveNumber(
        hard.maxDistanceKm,
        "chatbot.hard.maxDistanceKm",
        500,
      ),
      minimumRating: hard.minimumRating === undefined ||
        hard.minimumRating === null ? hard.minimumRating : number(
          hard.minimumRating,
          "chatbot.hard.minimumRating",
          0,
          5,
        ),
      halalRequired: optionalBoolean(
        hard.halalRequired,
        "chatbot.hard.halalRequired",
      ),
      openNowRequired: optionalBoolean(
        hard.openNowRequired,
        "chatbot.hard.openNowRequired",
      ),
    };
  }
  let priorities: AhpPriorityStatement[] | undefined;
  if (raw.ahpPriorities !== undefined) {
    if (!Array.isArray(raw.ahpPriorities) ||
      raw.ahpPriorities.length > 20) {
      throw new RecommendationValidationError(
        "chatbot.ahpPriorities must be an array of up to 20 statements.",
      );
    }
    priorities = raw.ahpPriorities.map(priorityStatement);
  }
  return {
    ...(parsedSoft === undefined ? {} : {soft: parsedSoft}),
    ...(parsedHard === undefined ? {} : {hard: parsedHard}),
    ...(priorities === undefined ? {} : {ahpPriorities: priorities}),
  };
}

/** Validates an untrusted callable payload without accepting profile values. */
export function validateRecommendationCallableRequest(
  value: unknown,
): RecommendationCallableRequest {
  const raw = object(value, "request");
  if (raw.profile !== undefined || raw.candidates !== undefined) {
    throw new RecommendationValidationError(
      "Profile preferences and candidates cannot be supplied by the client.",
    );
  }
  const mode = enumValue(raw.mode, "mode", ["directory", "ai"] as const);
  const searchQuery = raw.searchQuery;
  if (searchQuery !== undefined && searchQuery !== null &&
    (typeof searchQuery !== "string" ||
      searchQuery.trim().length === 0 || searchQuery.length > 120)) {
    throw new RecommendationValidationError(
      "searchQuery must be a non-empty string up to 120 characters.",
    );
  }
  return {
    mode,
    origin: searchOrigin(raw.origin),
    directory: directoryPreferences(raw.directory),
    chatbot: chatbotPreferences(raw.chatbot),
    ...(typeof searchQuery === "string" ? {
      searchQuery: searchQuery.trim(),
    } : {}),
  };
}

function profileCuisineIds(value: unknown): CuisineId[] | undefined {
  if (value === undefined || value === null) return undefined;
  try {
    return cuisineList(value, "profile.cuisinePreferences");
  } catch (error) {
    throw new RecommendationProfileError(
      error instanceof Error ? error.message : "Invalid saved cuisines.",
    );
  }
}

/** Reads only the saved fields used by the recommendation methodology. */
export function parseSavedProfilePreferences(
  loaded: RecommendationProfileLoadResult,
): SavedProfilePreferences {
  if (!loaded.exists) return {};
  if (typeof loaded.data !== "object" || loaded.data === null ||
    Array.isArray(loaded.data)) {
    throw new RecommendationProfileError(
      "Saved recommendation preferences are malformed.",
    );
  }
  const raw = loaded.data as JsonObject;
  const cuisinePreferences = profileCuisineIds(raw.cuisinePreferences);
  const numeric = (
    value: unknown,
    field: string,
    maximum: number,
  ): number | null | undefined => {
    if (value === undefined || value === null) return value;
    if (typeof value !== "number" || !Number.isFinite(value) ||
      value <= 0 || value > maximum) {
      throw new RecommendationProfileError(
        `${field} contains an invalid saved value.`,
      );
    }
    return value;
  };
  if (raw.halalRequired !== undefined &&
    typeof raw.halalRequired !== "boolean") {
    throw new RecommendationProfileError(
      "profile.halalRequired contains an invalid saved value.",
    );
  }
  return {
    ...(cuisinePreferences === undefined ? {} : {
      cuisineIds: cuisinePreferences,
    }),
    budgetMyr: numeric(
      raw.budgetPerPerson,
      "profile.budgetPerPerson",
      10000,
    ),
    preferredDistanceKm: numeric(
      raw.preferredDistanceKm,
      "profile.preferredDistanceKm",
      500,
    ),
    halalRequired: raw.halalRequired as boolean | undefined,
  };
}

function retrievalError(error: unknown): RecommendationRetrievalError {
  if (error instanceof RecommendationRetrievalError) return error;
  if (error instanceof GooglePlacesTransportError && error.status === 429) {
    return new RecommendationRetrievalError(
      "rate_limited",
      "Google Places is temporarily rate limited.",
    );
  }
  const message = error instanceof Error ? error.message : "";
  if (/\(429\)|RESOURCE_EXHAUSTED|rate.?limit/i.test(message)) {
    return new RecommendationRetrievalError(
      "rate_limited",
      "Google Places is temporarily rate limited.",
    );
  }
  return new RecommendationRetrievalError(
    "failed",
    "Restaurant candidates could not be retrieved.",
  );
}

async function withRetrievalDeadline<T>(
  operation: (signal: AbortSignal) => Promise<T>,
  milliseconds: number,
): Promise<T> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  let timedOut = false;
  try {
    return await Promise.race([
      operation(controller.signal),
      new Promise<T>((_, reject) => {
        timer = setTimeout(() => {
          timedOut = true;
          controller.abort();
          reject(new RecommendationRetrievalError(
            "timeout",
            "Restaurant candidate retrieval timed out.",
          ));
        }, milliseconds);
      }),
    ]);
  } catch (error) {
    if (timedOut) {
      throw new RecommendationRetrievalError(
        "timeout",
        "Restaurant candidate retrieval timed out.",
      );
    }
    throw error;
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

function budgetExplanation(item: RankedRecommendation):
  RecommendationExplanation | null {
  const evidence = item.evaluation.evidence.budget[0]?.evidence;
  if (evidence === undefined) return null;
  switch (evidence.classification) {
  case "likely_within_budget":
    return {
      code: "budget_likely_within",
      text: "Google's approximate MYR price evidence is within the budget.",
      evidenceSource: evidence.source,
    };
  case "possibly_within_budget":
    return {
      code: "budget_possible",
      text: "Google's approximate MYR price range overlaps the budget.",
      evidenceSource: evidence.source,
    };
  case "price_level_only":
    return {
      code: "budget_price_level_only",
      text: "Only Google's general price level is available; budget " +
        "suitability is uncertain.",
      evidenceSource: evidence.source,
    };
  case "likely_over_budget":
    return {
      code: "budget_likely_over",
      text: "Google's approximate MYR price evidence is above the budget.",
      evidenceSource: evidence.source,
    };
  default:
    return {
      code: "budget_unavailable",
      text: "Google price information is unavailable.",
      evidenceSource: "none",
    };
  }
}

/** Builds factual user-facing explanation facts without using imputed data. */
export function explainRecommendation(
  item: RankedRecommendation,
): RecommendationExplanation[] {
  const explanations: RecommendationExplanation[] = [];
  const cuisine = item.evaluation.evidence.cuisine
    .filter((value) => value.score > 0)
    .sort((left, right) => right.score - left.score)[0];
  if (cuisine !== undefined) {
    const cuisineName = cuisineDisplayNames[cuisine.cuisineId];
    const matchedCategory = cuisine.matchedValue?.replace(/_/g, " ");
    explanations.push(cuisine.kind === "structured_type" ? {
      code: "cuisine_structured_match",
      text: `Google lists the category "${matchedCategory}", which supports ` +
        `the ${cuisineName} preference.`,
      evidenceSource: "google_places_type",
    } : {
      code: "cuisine_name_inference",
      text: `The restaurant name contains the approved ${cuisineName} ` +
        `keyword "${cuisine.matchedValue}".`,
      evidenceSource: "curated_name_keyword",
    });
  }
  const distance = item.evaluation.evidence.distanceKm;
  if (distance !== null) {
    explanations.push({
      code: "distance_approximate",
      text: `${distance.toFixed(1)} km away by approximate straight-line ` +
        "distance.",
      evidenceSource: "calculated_haversine",
    });
  }
  const budget = budgetExplanation(item);
  if (budget !== null) explanations.push(budget);
  const rating = item.evaluation.evidence.rating;
  explanations.push(rating === null ? {
    code: "google_rating_unavailable",
    text: "No Google rating is available.",
    evidenceSource: "none",
  } : {
    code: "google_rating",
    text: `Google rating: ${rating.toFixed(1)} out of 5.`,
    evidenceSource: "google_places_rating",
  });
  const count = item.evaluation.evidence.userRatingCount;
  explanations.push(count === null ? {
    code: "google_popularity_unavailable",
    text: "Google review count is unavailable.",
    evidenceSource: "none",
  } : {
    code: "google_popularity",
    text: `${count} Google rating${count === 1 ? "" : "s"}.`,
    evidenceSource: "google_places_user_rating_count",
  });
  const official = item.evaluation.candidate.officialHalalVerification;
  if (
    item.evaluation.evidence.halalStatus === "officially_verified" &&
    official != null
  ) {
    explanations.push({
      code: "officially_verified_halal",
      text: "Listed in Malaysia's Official Halal Directory; " +
        "status may have changed since verification.",
      evidenceSource: "manual_official_directory",
    });
  } else if (
    item.evaluation.evidence.halalStatus === "google_listed_halal"
  ) {
    explanations.push({
      code: "google_listed_halal",
      text: "Google-listed Halal; this is not JAKIM certification.",
      evidenceSource: item.evaluation.evidence.halalEvidenceSource,
    });
  } else {
    explanations.push({
      code: "halal_status_unavailable",
      text: "Halal status is unavailable from Google Places.",
      evidenceSource: "none",
    });
  }
  return explanations;
}

function operationalRetrieval(
  value: RecommendationRetrievalResult,
): RecommendationOperationalDiagnostics["retrieval"] {
  return {
    callsUsed: value.callsUsed,
    maximumCalls: value.maximumCalls,
    uniqueCandidates: value.candidates.length,
    targetReached: value.targetReached,
    coverage: value.coverage,
    limitations: value.limitations,
  };
}

/** Runs Profile -> retrieval -> CBF -> AHP -> TOPSIS as one workflow. */
export async function orchestrateRecommendation(
  userId: string,
  rawRequest: unknown,
  dependencies: RecommendationOrchestratorDependencies,
): Promise<RecommendationOrchestrationResponse> {
  const input = validateRecommendationCallableRequest(rawRequest);
  const profile = parseSavedProfilePreferences(
    await dependencies.loadProfile(userId),
  );
  const request: Omit<RecommendationRequest, "candidates"> = {
    origin: input.origin,
    profile,
    directory: input.directory,
    chatbot: input.chatbot,
  };
  const preferences = interpretPreferences({...request, candidates: []});
  let retrieval: RecommendationRetrievalResult;
  try {
    retrieval = await withRetrievalDeadline((signal) =>
      retrieveRecommendationCandidates({
        mode: input.mode,
        preferences,
        searchQuery: input.searchQuery,
        ...dependencies.continuation,
        languageCode: "en",
        regionCode: "MY",
      }, dependencies.placesTransport, undefined, signal),
    dependencies.retrievalTimeoutMs ?? 12000);
  } catch (error) {
    throw retrievalError(error);
  }
  if (dependencies.halalVerificationRepository !== undefined) {
    let timer: NodeJS.Timeout | undefined;
    try {
      const candidates = await Promise.race([
        attachOfficialHalalVerifications(
          retrieval.candidates,
          dependencies.halalVerificationRepository,
          dependencies.now?.() ?? new Date(),
        ),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error("Verification timeout.")),
            dependencies.halalVerificationTimeoutMs ?? 2000);
        }),
      ]);
      retrieval = {...retrieval, candidates};
    } catch (_) {
      retrieval = {
        ...retrieval,
        candidates: retrieval.candidates.map((candidate) => {
          const clean = {...candidate};
          delete clean.officialHalalVerification;
          return clean;
        }),
        limitations: [
          ...retrieval.limitations,
          "halal_verification_unavailable",
        ],
      };
    } finally {
      if (timer !== undefined) clearTimeout(timer);
    }
  }
  const cbf = integrateCbfEligibility(request, retrieval);
  const ranking = rankEligibleRecommendations(cbf);
  const retrievalDiagnostics = operationalRetrieval(retrieval);
  const cbfDiagnostics: RecommendationOperationalDiagnostics["cbf"] = {
    received: cbf.counts.received,
    eligible: cbf.counts.eligible,
    main: cbf.counts.main,
    alternatives: cbf.counts.alternatives,
    excluded: cbf.counts.excluded,
    exclusions: {...cbf.counts.exclusions},
    budgetGroups: {...cbf.counts.budgetGroups},
    budgetClassifications: {...cbf.counts.budgetClassifications},
  };
  if (ranking.status === "ahp_failure") {
    const statuses = {
      priority_conflict: "priority_conflict",
      solver_failure: "ahp_solver_failure",
      validation_failure: "ahp_validation_failure",
    } as const;
    return {
      status: statuses[ranking.ahp.status],
      origin: input.origin,
      error: {
        code: ranking.ahp.status,
        message: ranking.ahp.message,
      },
      retrieval: retrievalDiagnostics,
      cbf: cbfDiagnostics,
    };
  }
  const withExplanations = (item: RankedRecommendation):
    RecommendationResultItem => ({
    ...item,
    explanations: explainRecommendation(item),
  });
  const mainResults = ranking.displayOrder
    .filter((item) => item.evaluation.budgetGroup === "main")
    .map(withExplanations);
  const alternatives = ranking.displayOrder
    .filter((item) => item.evaluation.budgetGroup === "alternative")
    .map(withExplanations);
  return {
    status: ranking.status === "empty" ? "no_eligible_candidates" :
      ranking.status,
    origin: input.origin,
    explanationContext: publicExplanationContext(preferences),
    mainResults,
    alternatives,
    excluded: ranking.excluded,
    ahp: ranking.ahp,
    originalAhpWeights: ranking.originalAhpWeights,
    effectiveTopsisWeights: ranking.effectiveTopsisWeights,
    topsisCalculation: ranking.topsisCalculation,
    diagnostics: {
      retrieval: retrievalDiagnostics,
      cbf: cbfDiagnostics,
      ranking: ranking.diagnostics,
    },
  };
}
