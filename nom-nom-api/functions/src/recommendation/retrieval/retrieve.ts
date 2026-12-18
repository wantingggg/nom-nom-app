/* eslint-disable valid-jsdoc */
import {RestaurantCandidate} from "../contracts.js";
import {matchCuisineEvidence} from "../cuisine.js";
import {evaluateCandidate} from "../eligibility.js";
import {
  GooglePlacesPage,
  PlacesTransport,
  RecommendationRetrievalRequest,
  RecommendationRetrievalResult,
  RetrievalConfig,
  RetrievalStrategy,
} from "./contracts.js";
import {
  recommendationPlacesFieldMask,
  recommendationTextPlacesFieldMask,
} from "./field-mask.js";
import {normalizeGooglePlace} from "./normalize.js";
import {
  conversationalCuisineIds,
  defaultRetrievalConfig,
  discoveryRadiusDecision,
  googleNearbyRadiusCapMeters,
  planRetrieval,
  specificFoodQuery,
} from "./planner.js";

/** One full set of Assistant cards; fewer triggers the wider searches. */
export const enoughFoodMatches = 5;

interface PendingTextPage {
  strategy: RetrievalStrategy;
  token: string;
  page: number;
}

/** Inserts candidates only when Google supplied a stable Place ID. */
function addUnique(
  values: unknown[],
  candidates: Map<string, RestaurantCandidate>,
  strategy: RetrievalStrategy,
  origin: {latitude: number; longitude: number},
  excluded: ReadonlySet<string>,
): number {
  const before = candidates.size;
  for (const value of values) {
    const candidate = normalizeGooglePlace(value);
    if (
      strategy.localRadiusMeters !== undefined &&
      !isWithinRadius(candidate, origin, strategy.localRadiusMeters)
    ) continue;
    const placeId = candidate.placeId;
    if (placeId != null && !excluded.has(placeId) &&
      !candidates.has(placeId)) {
      candidates.set(placeId, strategy.broader === true ?
        {...candidate, broaderSuggestion: true} : candidate);
    }
  }
  return candidates.size - before;
}

/** Enforces the intended circle inside Text Search's rectangle. */
function isWithinRadius(
  candidate: RestaurantCandidate,
  origin: {latitude: number; longitude: number},
  radiusMeters: number,
): boolean {
  if (candidate.latitude == null || candidate.longitude == null) return false;
  const radians = (degrees: number) => degrees * Math.PI / 180;
  const latitudeDelta = radians(candidate.latitude - origin.latitude);
  const longitudeDelta = radians(candidate.longitude - origin.longitude);
  const startLatitude = radians(origin.latitude);
  const endLatitude = radians(candidate.latitude);
  const haversine = Math.sin(latitudeDelta / 2) ** 2 +
    Math.cos(startLatitude) * Math.cos(endLatitude) *
    Math.sin(longitudeDelta / 2) ** 2;
  const distance = 2 * 6371000 * Math.asin(Math.sqrt(haversine));
  return distance <= radiusMeters;
}

/** Executes one Nearby or Text Search HTTP call. */
async function executeCall(
  strategy: RetrievalStrategy,
  transport: PlacesTransport,
  pageToken?: string,
  signal?: AbortSignal,
): Promise<GooglePlacesPage> {
  signal?.throwIfAborted();
  if (strategy.kind === "nearby") {
    if (strategy.nearbyBody === undefined) {
      throw new Error(`Strategy ${strategy.id} has no Nearby Search body.`);
    }
    return transport.searchNearby(
      strategy.nearbyBody,
      recommendationPlacesFieldMask,
      signal,
    );
  }

  if (strategy.textBody === undefined) {
    throw new Error(`Strategy ${strategy.id} has no Text Search body.`);
  }
  return transport.searchText({
    ...strategy.textBody,
    ...(pageToken === undefined ? {} : {pageToken}),
  }, recommendationTextPlacesFieldMask, signal);
}

/** Records response evidence and returns a possible next Text Search page. */
function recordPage(
  strategy: RetrievalStrategy,
  page: number,
  response: GooglePlacesPage,
  candidates: Map<string, RestaurantCandidate>,
  calls: RecommendationRetrievalResult["calls"],
  origin: {latitude: number; longitude: number},
  excluded: ReadonlySet<string>,
): PendingTextPage | null {
  const places = response.places ?? [];
  const uniqueAdded = addUnique(
    places, candidates, strategy, origin, excluded,
  );
  calls.push({
    strategyId: strategy.id,
    kind: strategy.kind,
    page,
    received: places.length,
    uniqueAdded,
  });
  return strategy.kind === "text" && response.nextPageToken !== undefined ? {
    strategy,
    token: response.nextPageToken,
    page: page + 1,
  } : null;
}

/**
 * Labels places that do not clearly match a cuisine named in chat. A specific
 * food request was already labelled by the search that found each place.
 */
function labelBroaderCuisines(
  candidates: RestaurantCandidate[],
  request: RecommendationRetrievalRequest,
): RestaurantCandidate[] {
  const cuisines = conversationalCuisineIds(request.preferences);
  if (
    request.mode !== "ai" || cuisines.length === 0 ||
    specificFoodQuery(request) !== null
  ) return candidates;
  return candidates.map((candidate) => cuisines.some(
    (id) => matchCuisineEvidence(candidate, id).score > 0,
  ) ? candidate : {...candidate, broaderSuggestion: true});
}

/** Retrieves and deduplicates candidates without applying CBF or ranking. */
export async function retrieveRecommendationCandidates(
  request: RecommendationRetrievalRequest,
  transport: PlacesTransport,
  config: RetrievalConfig = defaultRetrievalConfig,
  signal?: AbortSignal,
): Promise<RecommendationRetrievalResult> {
  const maximumCalls = request.mode === "directory" ?
    config.directoryMaximumCalls : config.aiMaximumCalls;
  const strategies = planRetrieval(request, config);
  const candidates = new Map<string, RestaurantCandidate>();
  const excluded = new Set(request.excludePlaceIds ?? []);
  const calls: RecommendationRetrievalResult["calls"] = [];
  const pendingPages: PendingTextPage[] = [];
  let callsUsed = 0;
  const radius = discoveryRadiusDecision(request.preferences, config);

  const specificFood = request.mode === "ai" &&
    specificFoodQuery(request) !== null;
  const enoughFound = () => [...candidates.values()].filter((candidate) =>
    evaluateCandidate(candidate, request.preferences).eligible,
  ).length >= enoughFoodMatches;

  /** Reads one further page of an earlier Text Search. */
  const readNextPage = async (): Promise<void> => {
    const pending = pendingPages.shift();
    if (pending === undefined) return;
    const response = await executeCall(
      pending.strategy,
      transport,
      pending.token,
      signal,
    );
    callsUsed += 1;
    const nextPage = recordPage(
      pending.strategy,
      pending.page,
      response,
      candidates,
      calls,
      request.preferences.origin,
      excluded,
    );
    if (nextPage !== null) pendingPages.push(nextPage);
  };

  // Give each strategy one request before spending calls on pagination.
  for (const strategy of strategies) {
    signal?.throwIfAborted();
    if (callsUsed >= maximumCalls) break;
    if (strategy.onlyIfTooFew === true && enoughFound()) continue;
    const response = await executeCall(strategy, transport, undefined, signal);
    callsUsed += 1;
    const nextPage = recordPage(
      strategy,
      1,
      response,
      candidates,
      calls,
      request.preferences.origin,
      excluded,
    );
    if (nextPage !== null && strategy.broader !== true) {
      pendingPages.push(nextPage);
    }
    // More of the requested food is better than a wider search, but the last
    // request is kept in case the next page is still not enough.
    while (
      specificFood && pendingPages.length > 0 && !enoughFound() &&
      callsUsed < maximumCalls - 1
    ) await readNextPage();
  }

  while (
    pendingPages.length > 0 &&
    callsUsed < maximumCalls &&
    candidates.size < config.targetUniqueCandidates
  ) {
    signal?.throwIfAborted();
    await readNextPage();
  }

  return {
    origin: {...request.preferences.origin},
    radiusMeters: radius.appliedRadiusMeters,
    candidates: labelBroaderCuisines([...candidates.values()], request),
    callsUsed,
    maximumCalls,
    targetReached: candidates.size >= config.targetUniqueCandidates,
    calls,
    coverage: {
      requestedRadiusMeters: radius.requestedRadiusMeters,
      appliedRadiusMeters: radius.appliedRadiusMeters,
      googleNearbyRadiusCapMeters,
      radiusWasCapped: radius.radiusWasCapped,
    },
    limitations: [
      ...(radius.requestedRadiusMeters > googleNearbyRadiusCapMeters ?
        ["google_nearby_radius_capped" as const] : []),
      ...(request.preferences.hard.halalRequired ? [
        "google_listed_halal_not_jakim_certification" as const,
        "halal_type_discovery_not_exhaustive" as const,
      ] : []),
    ],
  };
}
