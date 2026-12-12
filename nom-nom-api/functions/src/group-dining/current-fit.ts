/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {classifyBudgetEvidence} from "../standard-recommendation/budget.js";
import {matchCuisineEvidence} from "../standard-recommendation/cuisine.js";
import {GroupAggregationContract} from "./contract.js";
import {CurrentGroupPlace} from "./current-places.js";

/**
 * How a restaurant's current Google details fit the group's combined
 * preferences (Phase 4 Group Match tooltip). Coarse codes only: no amounts,
 * distances, preference values or Google content. Computed on read from the
 * same evidence rules the recommendation pipeline uses, and never stored.
 * It describes current details, not the reasons behind the original score.
 */
export interface GroupMatchCurrentFit {
  basis: "current_details";
  cuisine: "matched" | "likely" | "unconfirmed" | "none";
  budget: "within" | "possible" | "over" | "unknown";
  distance: "within" | "beyond" | "unknown";
}

function distanceKm(from: {latitude: number; longitude: number}, place: CurrentGroupPlace): number | null {
  const valid = (lat: unknown, lng: unknown) => typeof lat === "number" && Number.isFinite(lat) && Math.abs(lat) <= 90 &&
    typeof lng === "number" && Number.isFinite(lng) && Math.abs(lng) <= 180;
  if (!valid(from.latitude, from.longitude) || !valid(place.latitude, place.longitude)) return null;
  // Same haversine as the pipeline's eligibility distance.
  const toRadians = (degrees: number) => degrees * Math.PI / 180;
  const latitudeDelta = toRadians(place.latitude - from.latitude);
  const longitudeDelta = toRadians(place.longitude - from.longitude);
  const a = Math.sin(latitudeDelta / 2) ** 2 +
    Math.cos(toRadians(from.latitude)) * Math.cos(toRadians(place.latitude)) *
    Math.sin(longitudeDelta / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

export function assessCurrentGroupFit(
  place: CurrentGroupPlace, preferences: GroupAggregationContract,
): GroupMatchCurrentFit {
  const candidate = {name: place.name, types: place.types, priceRange: place.priceRange ?? null,
    priceLevel: place.priceLevel ?? null, latitude: place.latitude, longitude: place.longitude};

  let cuisine: GroupMatchCurrentFit["cuisine"] = "none";
  if (preferences.cuisineIds.length > 0) {
    const evidence = preferences.cuisineIds.map((id) => matchCuisineEvidence(candidate, id));
    cuisine = evidence.some((item) => item.kind === "structured_type") ? "matched" :
      evidence.some((item) => item.kind === "name_keyword") ? "likely" : "unconfirmed";
  }

  let budget: GroupMatchCurrentFit["budget"] = "unknown";
  try {
    const classification = classifyBudgetEvidence(candidate, preferences.budgetMedianMyr).classification;
    budget = classification === "likely_within_budget" ? "within" :
      classification === "possibly_within_budget" ? "possible" :
        classification === "likely_over_budget" ? "over" : "unknown";
  } catch (_) {
    budget = "unknown";
  }

  const km = distanceKm(preferences.sharedLocation, place);
  const preferred = preferences.preferredDistanceMedianKm;
  const distance: GroupMatchCurrentFit["distance"] = km === null || !Number.isFinite(preferred) || preferred <= 0 ?
    "unknown" : km <= preferred ? "within" : "beyond";

  return {basis: "current_details", cuisine, budget, distance};
}
