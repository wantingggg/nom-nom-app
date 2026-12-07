import {InterpretedPreferences} from "./standard-recommendation/contracts.js";

/**
 * Project the interpreted input without reloading a profile.
 * @param {InterpretedPreferences} p Effective preferences.
 * @return {object} Transient public context.
 */
export function publicExplanationContext(p: InterpretedPreferences) {
  return {
    version: 1 as const,
    soft: {
      cuisineIds: [...(p.soft.cuisineIds?.value ?? [])],
      budgetMyr: p.soft.budgetMyr?.value ?? null,
      preferredDistanceKm: p.soft.preferredDistanceKm?.value ?? null,
    },
    constraints: {
      cuisines: p.hard.cuisineRequirements.map((c) => ({
        cuisineIds: [...c.cuisineIds], matchMode: c.matchMode, source: c.source,
      })),
      budgets: p.hard.budgetRequirements.map((b) => ({...b})),
      maximumDistanceKm: p.hard.maximumDistanceKm?.value ?? null,
      minimumRating: p.hard.minimumRating?.value ?? null,
      halalRequired: p.hard.halalRequired,
      openNowRequired: p.hard.openNowRequired,
    },
    criteriaPriorities: p.ahpPriorities.map((p) => ({...p})),
  };
}
