import {HttpsError} from "firebase-functions/v2/https";

/**
 * Callable error for a failed Places Details (New) response. Only a confirmed
 * HTTP 404 whose body reports status NOT_FOUND means the Place ID no longer
 * resolves; every other failure (quota, network, 5xx, malformed or invalid
 * request) stays retryable as "internal".
 * @param {number} status HTTP status of the Places response.
 * @param {unknown} body Parsed response body, or null when unreadable.
 * @return {HttpsError} The error to throw to the client.
 */
export function placeDetailsFailure(status: number, body: unknown): HttpsError {
  const error = typeof body === "object" && body !== null ?
    (body as {error?: unknown}).error : undefined;
  const reason = typeof error === "object" && error !== null ?
    (error as {status?: unknown}).status : undefined;
  if (status === 404 && reason === "NOT_FOUND") {
    return new HttpsError(
      "not-found",
      "This restaurant is no longer available on Google Maps.",
    );
  }
  return new HttpsError(
    "internal",
    "Restaurant details could not be loaded. Please try again.",
  );
}

/** Fields every Restaurant Details response must carry from Google. */
export interface EssentialPlaceFields {
  id: string;
  name: string;
  latitude: number;
  longitude: number;
}

/**
 * The essential fields of a successful Places Details body, or null when the
 * body is malformed. Nothing is substituted: a missing ID, name or location
 * makes the whole response unusable (a retryable failure, never not-found).
 * Optional fields such as address, rating or photos are not checked here.
 * @param {unknown} body Parsed response body.
 * @return {EssentialPlaceFields | null} The validated fields, or null.
 */
export function essentialPlaceFields(
  body: unknown,
): EssentialPlaceFields | null {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    return null;
  }
  const place = body as {
    id?: unknown;
    displayName?: unknown;
    location?: unknown;
  };
  const id = place.id;
  if (typeof id !== "string" || !/^[A-Za-z0-9_-]{5,300}$/.test(id)) {
    return null;
  }
  const displayName = place.displayName;
  const name = typeof displayName === "object" && displayName !== null ?
    (displayName as {text?: unknown}).text : undefined;
  if (typeof name !== "string" || name.trim() === "") return null;
  const location = place.location;
  if (typeof location !== "object" || location === null) return null;
  const {latitude, longitude} =
    location as {latitude?: unknown; longitude?: unknown};
  if (typeof latitude !== "number" || !Number.isFinite(latitude) ||
      Math.abs(latitude) > 90 ||
      typeof longitude !== "number" || !Number.isFinite(longitude) ||
      Math.abs(longitude) > 180) {
    return null;
  }
  return {id, name, latitude, longitude};
}

/**
 * Retryable failure for a successful but malformed Places response.
 * @return {HttpsError} The error to throw to the client.
 */
export function malformedPlaceDetails(): HttpsError {
  return new HttpsError(
    "internal",
    "Restaurant details could not be loaded. Please try again.",
  );
}
