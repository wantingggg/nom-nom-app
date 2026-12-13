/* eslint-disable valid-jsdoc */
import {RestaurantCandidate} from "../contracts.js";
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
  defaultRetrievalConfig,
  discoveryRadiusDecision,
  googleNearbyRadiusCapMeters,
  planRetrieval,
} from "./planner.js";

interface PendingTextPage {
  strategy: RetrievalStrategy;
  token: string;
  page: number;
}

/** Inserts candidates only when Google supplied a stable Place ID. */
function addUnique(
  values: unknown[],
  candidates: Map<string, RestaurantCandidate>,
): number {
  const before = candidates.size;
  for (const value of values) {
    const candidate = normalizeGooglePlace(value);
    const placeId = candidate.placeId;
    if (placeId != null && !candidates.has(placeId)) {
      candidates.set(placeId, candidate);
    }
  }
  return candidates.size - before;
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
): PendingTextPage | null {
  const places = response.places ?? [];
  const uniqueAdded = addUnique(places, candidates);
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
  const calls: RecommendationRetrievalResult["calls"] = [];
  const pendingPages: PendingTextPage[] = [];
  let callsUsed = 0;
  const radius = discoveryRadiusDecision(request.preferences, config);

  // Give each strategy one request before spending calls on pagination.
  for (const strategy of strategies) {
    signal?.throwIfAborted();
    if (callsUsed >= maximumCalls) break;
    if (
      candidates.size >= config.targetUniqueCandidates &&
      strategy.alwaysRun !== true
    ) continue;
    const response = await executeCall(strategy, transport, undefined, signal);
    callsUsed += 1;
    const nextPage = recordPage(strategy, 1, response, candidates, calls);
    if (nextPage !== null) pendingPages.push(nextPage);
  }

  while (
    pendingPages.length > 0 &&
    callsUsed < maximumCalls &&
    candidates.size < config.targetUniqueCandidates
  ) {
    signal?.throwIfAborted();
    const pending = pendingPages.shift();
    if (pending === undefined) break;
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
    );
    if (nextPage !== null) pendingPages.push(nextPage);
  }

  return {
    origin: {...request.preferences.origin},
    radiusMeters: radius.appliedRadiusMeters,
    candidates: [...candidates.values()],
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
