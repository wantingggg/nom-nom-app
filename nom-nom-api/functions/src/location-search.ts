/* eslint-disable require-jsdoc */
import {HttpsError} from "firebase-functions/v2/https";
import {
  LocationResolutionDiagnostic,
  NamedLocationOption,
  searchNamedLocations,
} from "./assistant/location-resolver.js";
import {PlacesTransport} from "./recommendation/retrieval/contracts.js";
import {
  GooglePlacesTransportError,
} from "./recommendation/retrieval/google-places-client.js";

interface LocationSearchRequest {
  authenticated: boolean;
  data: unknown;
}

interface LocationSearchDependencies {
  /** Created only for a valid request from a signed-in user. */
  transport: () => PlacesTransport;
  onOutcome?: (diagnostic: LocationResolutionDiagnostic) => void;
  timeoutMs?: number;
}

function validQuery(data: unknown): string {
  const query = typeof data === "object" && data !== null ?
    (data as {query?: unknown}).query : undefined;
  if (typeof query !== "string") {
    throw new HttpsError("invalid-argument", "Search query must be text.");
  }
  const trimmed = query.replace(/\s+/g, " ").trim();
  if (trimmed.length < 2 || trimmed.length > 100 ||
      !/[\p{L}\p{N}]/u.test(trimmed)) {
    throw new HttpsError(
      "invalid-argument",
      "Search query must contain between 2 and 100 characters.",
    );
  }
  return trimmed;
}

/**
 * Finds Malaysian places for Bite Directory's location picker. Nothing is
 * stored, and the query is never logged.
 * @param {LocationSearchRequest} request Sanitized callable context.
 * @param {LocationSearchDependencies} dependencies External services.
 * @return {Promise<{locations: NamedLocationOption[]}>} Places to choose from.
 */
export async function handleLocationSearch(
  request: LocationSearchRequest,
  dependencies: LocationSearchDependencies,
): Promise<{locations: NamedLocationOption[]}> {
  if (!request.authenticated) {
    throw new HttpsError(
      "unauthenticated",
      "You must be signed in to search for a location.",
    );
  }
  const query = validQuery(request.data);
  const controller = new AbortController();
  const timeout = setTimeout(
    () => controller.abort(),
    dependencies.timeoutMs ?? 8000,
  );
  try {
    return {
      locations: await searchNamedLocations(
        query,
        dependencies.transport(),
        controller.signal,
        dependencies.onOutcome,
      ),
    };
  } catch (error) {
    if (controller.signal.aborted) {
      throw new HttpsError(
        "deadline-exceeded",
        "Location search took too long. Please try again.",
      );
    }
    const busy = error instanceof GooglePlacesTransportError &&
      error.status === 429;
    throw new HttpsError(
      busy ? "resource-exhausted" : "unavailable",
      "Location search is temporarily unavailable. Please try again.",
    );
  } finally {
    clearTimeout(timeout);
  }
}
