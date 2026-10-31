import {HttpsError} from "firebase-functions/v2/https";

export interface RestaurantPlaceSuggestion {
  placeId: string;
  displayText: string;
  mainText: string;
  secondaryText: string | null;
}

export interface RestaurantAutocompleteDependencies {
  apiKey: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
}

interface RestaurantAutocompleteRequest {
  authenticated: boolean;
  query: unknown;
}

const autocompleteUrl =
  "https://places.googleapis.com/v1/places:autocomplete";

/**
 * Calls Google Places Autocomplete with a Malaysia-only result boundary.
 * Food eligibility is checked from Place Details after explicit selection.
 * @param {RestaurantAutocompleteRequest} request Sanitized callable context.
 * @param {RestaurantAutocompleteDependencies} dependencies External services.
 * @return {Promise<{suggestions: RestaurantPlaceSuggestion[]}>} Predictions.
 */
export async function handleRestaurantAutocomplete(
  request: RestaurantAutocompleteRequest,
  dependencies: RestaurantAutocompleteDependencies,
): Promise<{suggestions: RestaurantPlaceSuggestion[]}> {
  if (!request.authenticated) {
    throw new HttpsError(
      "unauthenticated",
      "You must be signed in to search for a restaurant.",
    );
  }
  if (typeof request.query !== "string") {
    throw new HttpsError("invalid-argument", "Search query must be text.");
  }
  const query = request.query.trim();
  if (query.length < 2 || query.length > 100) {
    throw new HttpsError(
      "invalid-argument",
      "Search query must contain between 2 and 100 characters.",
    );
  }

  const controller = new AbortController();
  const timeout = setTimeout(
    () => controller.abort(),
    dependencies.timeoutMs ?? 8000,
  );
  try {
    const response = await (dependencies.fetchImpl ?? fetch)(autocompleteUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": dependencies.apiKey,
        "X-Goog-FieldMask": [
          "suggestions.placePrediction.placeId",
          "suggestions.placePrediction.text.text",
          "suggestions.placePrediction.structuredFormat.mainText.text",
          "suggestions.placePrediction.structuredFormat.secondaryText.text",
        ].join(","),
      },
      signal: controller.signal,
      body: JSON.stringify({
        input: query,
        includedRegionCodes: ["my"],
        languageCode: "en",
        regionCode: "MY",
      }),
    });
    if (!response.ok) {
      throw new HttpsError(
        "unavailable",
        "Restaurant suggestions are temporarily unavailable.",
      );
    }
    let body: unknown;
    try {
      body = await response.json();
    } catch (_) {
      throw new HttpsError(
        "unavailable",
        "Restaurant suggestions are temporarily unavailable.",
      );
    }
    return {suggestions: normalizeRestaurantPlaceSuggestions(body)};
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    if (controller.signal.aborted) {
      throw new HttpsError(
        "deadline-exceeded",
        "Restaurant search took too long. Please try again.",
      );
    }
    throw new HttpsError(
      "unavailable",
      "Restaurant suggestions are temporarily unavailable.",
    );
  } finally {
    clearTimeout(timeout);
  }
}

/**
 * Keeps only complete Google place predictions in a compact public shape.
 * @param {unknown} value Raw Google Places Autocomplete response.
 * @return {RestaurantPlaceSuggestion[]} Safe public suggestions.
 */
export function normalizeRestaurantPlaceSuggestions(
  value: unknown,
): RestaurantPlaceSuggestion[] {
  if (value == null || typeof value !== "object") return [];
  const suggestions = (value as {suggestions?: unknown}).suggestions;
  if (!Array.isArray(suggestions)) return [];

  return suggestions.flatMap((entry) => {
    if (entry == null || typeof entry !== "object") return [];
    const prediction = (entry as {placePrediction?: unknown}).placePrediction;
    if (prediction == null || typeof prediction !== "object") return [];
    const raw = prediction as {
      placeId?: unknown;
      text?: {text?: unknown};
      structuredFormat?: {
        mainText?: {text?: unknown};
        secondaryText?: {text?: unknown};
      };
    };
    const placeId = typeof raw.placeId === "string" ? raw.placeId.trim() : "";
    const displayText = typeof raw.text?.text === "string" ?
      raw.text.text.trim() : "";
    const mainText = typeof raw.structuredFormat?.mainText?.text === "string" ?
      raw.structuredFormat.mainText.text.trim() : displayText;
    const secondary = raw.structuredFormat?.secondaryText?.text;
    if (placeId.length === 0 || displayText.length === 0) return [];
    return [{
      placeId,
      displayText,
      mainText: mainText.length === 0 ? displayText : mainText,
      secondaryText: typeof secondary === "string" && secondary.trim() !== "" ?
        secondary.trim() : null,
    }];
  });
}
