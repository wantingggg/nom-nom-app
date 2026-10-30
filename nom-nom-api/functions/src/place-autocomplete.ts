export interface RestaurantPlaceSuggestion {
  placeId: string;
  displayText: string;
  mainText: string;
  secondaryText: string | null;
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
