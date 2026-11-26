import {cuisineIds, CuisineId} from "../standard-recommendation/contracts.js";

export interface GroupPreferences {
  cuisineIds: CuisineId[];
  budgetPerPerson: number;
  preferredDistanceKm: number;
  halalRequired: boolean;
}

/** Validate group-only inputs without consulting the permanent user profile.
 * @param {unknown} value Submitted preferences.
 * @return {GroupPreferences} Validated preferences.
 */
export function validateGroupPreferences(value: unknown): GroupPreferences {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Invalid preferences.");
  }
  const data = value as Record<string, unknown>;
  if (Object.keys(data).some((key) => !["cuisineIds", "budgetPerPerson",
    "preferredDistanceKm", "halalRequired"].includes(key)) ||
      !Array.isArray(data.cuisineIds) || data.cuisineIds.length === 0 ||
      data.cuisineIds.length > cuisineIds.length ||
      !data.cuisineIds.every((id) => cuisineIds.includes(id)) ||
      new Set(data.cuisineIds).size !== data.cuisineIds.length ||
      typeof data.budgetPerPerson !== "number" ||
      !Number.isFinite(data.budgetPerPerson) || data.budgetPerPerson <= 0 ||
      typeof data.preferredDistanceKm !== "number" ||
      !Number.isFinite(data.preferredDistanceKm) ||
      data.preferredDistanceKm <= 0 ||
      typeof data.halalRequired !== "boolean") {
    throw new Error("Invalid preferences.");
  }
  return data as unknown as GroupPreferences;
}

export interface GroupAggregationContract {
  sharedLocation: {latitude: number; longitude: number; label?: string};
  cuisineIds: CuisineId[];
  budgetMedianMyr: number;
  preferredDistanceMedianKm: number;
  halalRequired: boolean;
  participantWeight: "equal";
}
