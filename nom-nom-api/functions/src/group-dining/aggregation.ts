/* eslint-disable max-len, require-jsdoc, valid-jsdoc */
import {GroupAggregationContract, GroupPreferences, validateGroupPreferences} from "./contract.js";
import {cuisineIds} from "../standard-recommendation/contracts.js";

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle] :
    (sorted[middle - 1] + sorted[middle]) / 2;
}

/** Aggregate one validated preference record per current group member. */
export function aggregateGroupPreferences(
  location: GroupAggregationContract["sharedLocation"],
  inputs: readonly unknown[],
): GroupAggregationContract {
  if (inputs.length === 0 || inputs.length > 20 ||
      !Number.isFinite(location.latitude) || Math.abs(location.latitude) > 90 ||
      !Number.isFinite(location.longitude) || Math.abs(location.longitude) > 180) {
    throw new Error("Invalid group aggregation input.");
  }
  const preferences: GroupPreferences[] = inputs.map(validateGroupPreferences);
  const selected = new Set(preferences.flatMap((value) => value.cuisineIds));
  const budgetMedianMyr = median(preferences.map((value) => value.budgetPerPerson));
  const preferredDistanceMedianKm = median(preferences.map((value) => value.preferredDistanceKm));
  if (!Number.isFinite(budgetMedianMyr) || budgetMedianMyr > 10000 ||
      !Number.isFinite(preferredDistanceMedianKm) || preferredDistanceMedianKm > 500) {
    throw new Error("Group preferences exceed recommendation limits.");
  }
  return {
    sharedLocation: {...location},
    cuisineIds: cuisineIds.filter((id) => selected.has(id)),
    budgetMedianMyr,
    preferredDistanceMedianKm,
    halalRequired: preferences.some((value) => value.halalRequired),
    participantWeight: "equal",
  };
}
