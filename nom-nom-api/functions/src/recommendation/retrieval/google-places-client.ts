/* eslint-disable require-jsdoc */
import {
  GooglePlacesPage,
  NearbySearchBody,
  PlacesTransport,
  TextSearchBody,
} from "./contracts.js";

type FetchLike = (
  input: string,
  init: {
    method: string;
    headers: Record<string, string>;
    body: string;
    signal?: AbortSignal;
  },
) => Promise<{ok: boolean; status: number; text(): Promise<string>}>;

/**
 * Minimal Places API (New) search transport with injected fetch for testing.
 */
export class GooglePlacesClient implements PlacesTransport {
  constructor(
    private readonly apiKey: string,
    private readonly fetchImpl: FetchLike = globalThis.fetch as FetchLike,
  ) {
    if (apiKey.trim().length === 0) {
      throw new Error("A Google Places API key is required.");
    }
  }

  searchNearby(
    body: NearbySearchBody,
    fieldMask: string,
    signal?: AbortSignal,
  ): Promise<GooglePlacesPage> {
    return this.post("places:searchNearby", body, fieldMask, signal);
  }

  searchText(
    body: TextSearchBody,
    fieldMask: string,
    signal?: AbortSignal,
  ): Promise<GooglePlacesPage> {
    return this.post("places:searchText", body, fieldMask, signal);
  }

  private async post(
    method: string,
    body: NearbySearchBody | TextSearchBody,
    fieldMask: string,
    signal?: AbortSignal,
  ): Promise<GooglePlacesPage> {
    const response = await this.fetchImpl(
      `https://places.googleapis.com/v1/${method}`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-Goog-Api-Key": this.apiKey,
          "X-Goog-FieldMask": fieldMask,
        },
        body: JSON.stringify(body),
        signal,
      },
    );
    const responseText = await response.text();
    if (!response.ok) {
      throw new Error(
        `Google Places ${method} failed (${response.status}): ${responseText}`,
      );
    }
    return responseText.length === 0 ? {} :
      JSON.parse(responseText) as GooglePlacesPage;
  }
}
