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

export type GooglePlacesDiagnostic = {
  kind: "upstream_http" | "network" | "invalid_response";
  method: "places:searchNearby" | "places:searchText";
  attempt: number;
  status?: number;
  willRetry: boolean;
};

export class GooglePlacesTransportError extends Error {
  constructor(
    readonly kind: GooglePlacesDiagnostic["kind"],
    readonly method: GooglePlacesDiagnostic["method"],
    readonly status?: number,
  ) {
    super(`Google Places ${method} ${kind}`);
    this.name = "GooglePlacesTransportError";
  }
}

export interface GooglePlacesClientOptions {
  onDiagnostic?: (diagnostic: GooglePlacesDiagnostic) => void;
  retryDelayMs?: number;
}

/**
 * Minimal Places API (New) search transport with injected fetch for testing.
 */
export class GooglePlacesClient implements PlacesTransport {
  constructor(
    private readonly apiKey: string,
    private readonly fetchImpl: FetchLike = globalThis.fetch as FetchLike,
    private readonly options: GooglePlacesClientOptions = {},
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
    method: "places:searchNearby" | "places:searchText",
    body: NearbySearchBody | TextSearchBody,
    fieldMask: string,
    signal?: AbortSignal,
  ): Promise<GooglePlacesPage> {
    for (let attempt = 1; attempt <= 2; attempt += 1) {
      signal?.throwIfAborted();
      let response;
      try {
        response = await this.fetchImpl(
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
      } catch (error) {
        if (signal?.aborted === true || isAbortError(error)) throw error;
        const willRetry = attempt === 1;
        this.options.onDiagnostic?.({
          kind: "network",
          method,
          attempt,
          willRetry,
        });
        if (!willRetry) {
          throw new GooglePlacesTransportError("network", method);
        }
        await retryDelay(this.options.retryDelayMs ?? 100, signal);
        continue;
      }

      let responseText: string;
      try {
        responseText = await response.text();
      } catch (error) {
        if (signal?.aborted === true || isAbortError(error)) throw error;
        const willRetry = attempt === 1;
        this.options.onDiagnostic?.({
          kind: "network",
          method,
          attempt,
          willRetry,
        });
        if (!willRetry) {
          throw new GooglePlacesTransportError("network", method);
        }
        await retryDelay(this.options.retryDelayMs ?? 100, signal);
        continue;
      }
      if (!response.ok) {
        const willRetry = attempt === 1 && response.status >= 500;
        this.options.onDiagnostic?.({
          kind: "upstream_http",
          method,
          attempt,
          status: response.status,
          willRetry,
        });
        if (willRetry) {
          await retryDelay(this.options.retryDelayMs ?? 100, signal);
          continue;
        }
        throw new GooglePlacesTransportError(
          "upstream_http",
          method,
          response.status,
        );
      }

      if (responseText.length === 0) return {};
      try {
        return JSON.parse(responseText) as GooglePlacesPage;
      } catch (_) {
        this.options.onDiagnostic?.({
          kind: "invalid_response",
          method,
          attempt,
          status: response.status,
          willRetry: false,
        });
        throw new GooglePlacesTransportError(
          "invalid_response",
          method,
          response.status,
        );
      }
    }
    throw new GooglePlacesTransportError("network", method);
  }
}

function isAbortError(error: unknown): boolean {
  return error instanceof Error && error.name === "AbortError";
}

async function retryDelay(
  milliseconds: number,
  signal?: AbortSignal,
): Promise<void> {
  if (milliseconds <= 0) return;
  await new Promise<void>((resolve, reject) => {
    const onAbort = () => {
      clearTimeout(timer);
      reject(signal?.reason ?? new Error("Aborted"));
    };
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, milliseconds);
    signal?.addEventListener("abort", onAbort, {once: true});
  });
}
