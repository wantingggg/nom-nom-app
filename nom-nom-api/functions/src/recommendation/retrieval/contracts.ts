import {
  InterpretedPreferences,
  RestaurantCandidate,
  SearchOrigin,
} from "../contracts.js";

export type RetrievalMode = "directory" | "ai";
export type PlacesSearchKind = "nearby" | "text";
export type NearbyRankPreference = "DISTANCE" | "POPULARITY";

export interface RecommendationRetrievalRequest {
  mode: RetrievalMode;
  preferences: InterpretedPreferences;
  searchQuery?: string | null;
  languageCode?: string;
  regionCode?: string;
  /** Places already shown for this search; never returned as candidates. */
  excludePlaceIds?: readonly string[];
  /** Looks deeper for the same request; never repeats the first search. */
  additional?: boolean;
}

export interface RetrievalConfig {
  defaultDiscoveryRadiusMeters: number;
  maximumDiscoveryRadiusMeters: number;
  directoryMaximumCalls: number;
  aiMaximumCalls: number;
  targetUniqueCandidates: number;
  resultsPerCall: number;
}

export interface NearbySearchBody {
  includedTypes: string[];
  maxResultCount: number;
  locationRestriction: {
    circle: {
      center: {latitude: number; longitude: number};
      radius: number;
    };
  };
  rankPreference: NearbyRankPreference;
  languageCode?: string;
  regionCode?: string;
}

export interface TextSearchBody {
  textQuery: string;
  pageSize: number;
  locationRestriction?: {
    rectangle: {
      low: {latitude: number; longitude: number};
      high: {latitude: number; longitude: number};
    };
  };
  locationBias?: {
    circle: {
      center: {latitude: number; longitude: number};
      radius: number;
    };
  };
  includedType?: string;
  strictTypeFiltering?: boolean;
  pageToken?: string;
  languageCode?: string;
  regionCode?: string;
}

export interface RetrievalStrategy {
  id: string;
  kind: PlacesSearchKind;
  nearbyBody?: NearbySearchBody;
  textBody?: TextSearchBody;
  /** Optional local circle applied after a rectangular Text Search response. */
  localRadiusMeters?: number;
  /** Runs only while too few eligible places have been found. */
  onlyIfTooFew?: boolean;
  /** Looks beyond the requested food, so its places are labelled as broader. */
  broader?: boolean;
}

export interface GooglePlacesPage {
  places?: unknown[];
  nextPageToken?: string;
}

export interface PlacesTransport {
  searchNearby(body: NearbySearchBody, fieldMask: string, signal?: AbortSignal):
    Promise<GooglePlacesPage>;
  searchText(body: TextSearchBody, fieldMask: string, signal?: AbortSignal):
    Promise<GooglePlacesPage>;
}

export interface RetrievalCallRecord {
  strategyId: string;
  kind: PlacesSearchKind;
  page: number;
  received: number;
  uniqueAdded: number;
}

export interface RecommendationRetrievalResult {
  origin: SearchOrigin;
  radiusMeters: number;
  candidates: RestaurantCandidate[];
  callsUsed: number;
  maximumCalls: number;
  targetReached: boolean;
  calls: RetrievalCallRecord[];
  coverage: {
    requestedRadiusMeters: number;
    appliedRadiusMeters: number;
    googleNearbyRadiusCapMeters: number;
    radiusWasCapped: boolean;
  };
  limitations: RetrievalLimitation[];
}

export type RetrievalLimitation =
  | "google_nearby_radius_capped"
  | "google_listed_halal_not_jakim_certification"
  | "halal_type_discovery_not_exhaustive"
  | "halal_verification_unavailable";
