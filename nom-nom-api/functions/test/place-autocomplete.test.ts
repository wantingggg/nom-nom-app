import assert from "node:assert/strict";
import test from "node:test";
import {
  handleRestaurantAutocomplete,
  normalizeRestaurantPlaceSuggestions,
} from
  "../src/place-autocomplete.js";

test("normalizes complete Google restaurant predictions", () => {
  const result = normalizeRestaurantPlaceSuggestions({
    suggestions: [{
      placePrediction: {
        placeId: "village-park",
        text: {text: "Village Park Restaurant, Petaling Jaya, Malaysia"},
        structuredFormat: {
          mainText: {text: "Village Park Restaurant"},
          secondaryText: {text: "Petaling Jaya, Selangor"},
        },
      },
    }],
  });
  assert.deepEqual(result, [{
    placeId: "village-park",
    displayText: "Village Park Restaurant, Petaling Jaya, Malaysia",
    mainText: "Village Park Restaurant",
    secondaryText: "Petaling Jaya, Selangor",
  }]);
});

test("drops malformed predictions without inventing fields", () => {
  assert.deepEqual(normalizeRestaurantPlaceSuggestions({
    suggestions: [{placePrediction: {text: {text: "Missing ID"}}}, {}],
  }), []);
});

test("allows Malaysia cuisine-subtype predictions", async () => {
  let requestBodyText = "";
  const result = await handleRestaurantAutocomplete({
    authenticated: true,
    query: "Village Park",
  }, {
    apiKey: "server-key",
    fetchImpl: async (_url, init) => {
      requestBodyText = String(init?.body);
      return new Response(JSON.stringify({suggestions: [{
        placePrediction: {
          placeId: "malaysian-branch",
          text: {text: "Village Park Restaurant, Petaling Jaya"},
          structuredFormat: {
            mainText: {text: "Village Park Restaurant"},
            secondaryText: {text: "Petaling Jaya, Selangor"},
          },
        },
      }]}), {status: 200});
    },
  });

  const requestBody = JSON.parse(requestBodyText) as Record<string, unknown>;
  assert.deepEqual(requestBody.includedRegionCodes, ["my"]);
  assert.equal("includedPrimaryTypes" in requestBody, false);
  assert.equal(result.suggestions[0]?.placeId, "malaysian-branch");
});

test("rejects unauthenticated and invalid autocomplete requests", async () => {
  await assert.rejects(
    handleRestaurantAutocomplete({authenticated: false, query: "Village"}, {
      apiKey: "server-key",
    }),
    (error: {code?: string}) => error.code === "unauthenticated",
  );
  await assert.rejects(
    handleRestaurantAutocomplete({authenticated: true, query: "x"}, {
      apiKey: "server-key",
    }),
    (error: {code?: string}) => error.code === "invalid-argument",
  );
});

test("maps Google failures to a controlled unavailable error", async () => {
  await assert.rejects(
    handleRestaurantAutocomplete({authenticated: true, query: "Village"}, {
      apiKey: "server-key",
      fetchImpl: async () => new Response("failure", {status: 503}),
    }),
    (error: {code?: string; message?: string}) =>
      error.code === "unavailable" && !error.message?.includes("failure"),
  );
});

test("aborts a slow Google autocomplete request", async () => {
  let aborted = false;
  await assert.rejects(
    handleRestaurantAutocomplete({authenticated: true, query: "Village"}, {
      apiKey: "server-key",
      timeoutMs: 5,
      fetchImpl: (_url, init) => new Promise((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => {
          aborted = true;
          reject(new DOMException("aborted", "AbortError"));
        });
      }),
    }),
    (error: {code?: string}) => error.code === "deadline-exceeded",
  );
  assert.equal(aborted, true);
});
