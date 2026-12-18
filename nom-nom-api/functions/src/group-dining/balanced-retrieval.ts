/* eslint-disable valid-jsdoc, max-len */
import {CuisineId} from "../standard-recommendation/contracts.js";
import {cuisineTypeRegistry, matchCuisineEvidence} from "../standard-recommendation/cuisine.js";
import {GooglePlacesPage, NearbySearchBody, PlacesTransport} from "../standard-recommendation/retrieval/contracts.js";
import {normalizeGooglePlace} from "../standard-recommendation/retrieval/normalize.js";

const fullSearch = 20;
const smallestGeneralSearch = 10;

/**
 * Balances which places Group Dining's existing searches look for.
 *
 * The evaluated engine still decides when to search, and its eligibility, CBF,
 * AHP and TOPSIS steps are untouched. This only adjusts the Nearby Search
 * requests passing through, one for one, so the request limit is unchanged:
 * - each cuisine search asks for a full page, which Google bills the same;
 * - with three or more cuisines, the first search covers all of them and the
 *   second goes to whichever were crowded out, decided from the actual results
 *   rather than from any particular cuisine;
 * - the general search shrinks only as far as cuisine matches were found.
 *
 * Halal groups keep the engine's own searches.
 */
export function balancedGroupTransport(
  inner: PlacesTransport,
  cuisineIds: readonly CuisineId[],
  halalRequired: boolean,
): PlacesTransport {
  if (halalRequired || cuisineIds.length === 0) return inner;
  const everyType = new Set(cuisineIds.flatMap((id) => [...cuisineTypeRegistry[id]]));
  const found = new Map<string, ReturnType<typeof normalizeGooglePlace>>();
  let cuisineSearches = 0;
  let firstWasComplete = false;

  const typesOf = (ids: readonly CuisineId[]) =>
    [...new Set(ids.flatMap((id) => [...cuisineTypeRegistry[id]]))].slice(0, 50);

  /** Cuisines below an equal share of the first search, fewest matches first. */
  const crowdedOut = (): CuisineId[] => {
    const counts = cuisineIds.map((id) => ({id, count: [...found.values()].filter(
      (candidate) => matchCuisineEvidence(candidate, id).score > 0).length}));
    const share = Math.floor(fullSearch / cuisineIds.length);
    const below = counts.filter(({count}) => count < share);
    return (below.length > 0 ? below : [...counts].sort((a, b) => a.count - b.count)
      .slice(0, Math.ceil(counts.length / 2))).map(({id}) => id);
  };

  const cuisineSearch = async (
    body: NearbySearchBody, fieldMask: string, signal?: AbortSignal,
  ): Promise<GooglePlacesPage> => {
    cuisineSearches += 1;
    let includedTypes = body.includedTypes;
    if (cuisineIds.length > 2) {
      // A short first page already held every cuisine match in the area.
      if (cuisineSearches > 1 && firstWasComplete) return {places: []};
      includedTypes = typesOf(cuisineSearches === 1 ? cuisineIds : crowdedOut());
    }
    const page = await inner.searchNearby(
      {...body, includedTypes, maxResultCount: fullSearch}, fieldMask, signal);
    const places = page.places ?? [];
    if (cuisineSearches === 1) firstWasComplete = places.length < fullSearch;
    for (const value of places) {
      const candidate = normalizeGooglePlace(value);
      if (candidate.placeId != null) found.set(candidate.placeId, candidate);
    }
    return page;
  };

  return {
    searchText: (body, fieldMask, signal) => inner.searchText(body, fieldMask, signal),
    searchNearby: (body, fieldMask, signal) => {
      if (body.includedTypes.every((type) => everyType.has(type))) {
        return cuisineSearch(body, fieldMask, signal);
      }
      // "More popular nearby" is the engine's own top-up and stays as it is.
      if (body.rankPreference !== "DISTANCE") {
        return inner.searchNearby(body, fieldMask, signal);
      }
      const maxResultCount = Math.min(body.maxResultCount,
        Math.max(smallestGeneralSearch, fullSearch + smallestGeneralSearch - found.size));
      return inner.searchNearby({...body, maxResultCount}, fieldMask, signal);
    },
  };
}
