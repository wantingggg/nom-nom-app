/* eslint-disable valid-jsdoc */
import {
  CandidateEvaluation,
  CandidateExclusionCode,
  CuisineId,
  InterpretedPreferences,
  RestaurantCandidate,
} from "./contracts.js";
import {
  hasSupportedFoodServiceType,
  matchCuisineEvidence,
  matchesCuisineRequirement,
} from "./cuisine.js";
import {budgetResultGroup, classifyBudgetEvidence} from "./budget.js";

/** Checks that candidate coordinates are finite and geographically valid. */
function validCoordinates(candidate: RestaurantCandidate): boolean {
  return typeof candidate.latitude === "number" &&
    Number.isFinite(candidate.latitude) &&
    candidate.latitude >= -90 && candidate.latitude <= 90 &&
    typeof candidate.longitude === "number" &&
    Number.isFinite(candidate.longitude) &&
    candidate.longitude >= -180 && candidate.longitude <= 180;
}

/** Calculates straight-line distance from the explicit search origin. */
function distanceKm(
  candidate: RestaurantCandidate,
  preferences: InterpretedPreferences,
): number | null {
  if (!validCoordinates(candidate)) return null;
  const toRadians = (degrees: number) => degrees * Math.PI / 180;
  const latitude = candidate.latitude as number;
  const longitude = candidate.longitude as number;
  const latitudeDelta = toRadians(latitude - preferences.origin.latitude);
  const longitudeDelta = toRadians(longitude - preferences.origin.longitude);
  const a = Math.sin(latitudeDelta / 2) ** 2 +
    Math.cos(toRadians(preferences.origin.latitude)) *
    Math.cos(toRadians(latitude)) *
    Math.sin(longitudeDelta / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

/** Collects cuisines needed for hard checks and future ranking evidence. */
function requestedCuisineIds(
  preferences: InterpretedPreferences,
): CuisineId[] {
  return [...new Set([
    ...(preferences.soft.cuisineIds?.value ?? []),
    ...preferences.hard.cuisineRequirements.flatMap(
      (requirement) => requirement.cuisineIds,
    ),
  ])];
}

/** Applies base validation and hard eligibility rules to one candidate. */
export function evaluateCandidate(
  candidate: RestaurantCandidate,
  preferences: InterpretedPreferences,
): CandidateEvaluation {
  const exclusionCodes: CandidateExclusionCode[] = [];
  const placeId = candidate.placeId?.trim() || null;
  const coordinatesAreValid = validCoordinates(candidate);

  if (placeId === null) exclusionCodes.push("missing_place_id");
  if (!coordinatesAreValid) exclusionCodes.push("missing_coordinates");
  if (!hasSupportedFoodServiceType(candidate)) {
    exclusionCodes.push("unsupported_food_service_type");
  }
  if (
    candidate.businessStatus === "CLOSED_PERMANENTLY" ||
    candidate.businessStatus === "CLOSED_TEMPORARILY"
  ) {
    exclusionCodes.push("business_closed");
  }

  for (const requirement of preferences.hard.cuisineRequirements) {
    if (!matchesCuisineRequirement(
      candidate,
      requirement.cuisineIds,
      requirement.matchMode,
    )) {
      exclusionCodes.push("cuisine_mismatch");
      break;
    }
  }

  const calculatedDistance = distanceKm(candidate, preferences);
  const maximumDistance = preferences.hard.maximumDistanceKm?.value;
  if (
    maximumDistance !== undefined &&
    (calculatedDistance === null || calculatedDistance > maximumDistance)
  ) {
    exclusionCodes.push("distance_exceeded");
  }

  const minimumRating = preferences.hard.minimumRating?.value;
  const ratingIsValid = typeof candidate.rating === "number" &&
    Number.isFinite(candidate.rating) &&
    candidate.rating >= 0 && candidate.rating <= 5;
  if (
    minimumRating !== undefined &&
    (!ratingIsValid || (candidate.rating as number) < minimumRating)
  ) {
    exclusionCodes.push("rating_missing_or_below_minimum");
  }

  const types = new Set([
    ...(candidate.primaryType == null ? [] : [candidate.primaryType]),
    ...(candidate.types ?? []),
  ]);
  const googleListedHalal = types.has("halal_restaurant");
  const officiallyVerifiedHalal =
    candidate.officialHalalVerification !== undefined &&
    candidate.officialHalalVerification !== null;
  if (
    preferences.hard.halalRequired &&
    !officiallyVerifiedHalal &&
    !googleListedHalal
  ) {
    exclusionCodes.push("halal_evidence_missing");
  }

  const openNow = candidate.openingHours?.openNow;
  if (preferences.hard.openNowRequired) {
    if (openNow === undefined || openNow === null) {
      exclusionCodes.push("opening_status_unknown");
    } else if (!openNow) {
      exclusionCodes.push("not_open_now");
    }
  }

  const budgetEvidence = preferences.hard.budgetRequirements.map(
    (requirement) => {
      const evidence = classifyBudgetEvidence(
        candidate,
        requirement.amountMyr,
      );
      return {
        requirement,
        evidence,
        group: budgetResultGroup(evidence, requirement.mode),
      };
    },
  );
  const group = budgetEvidence.some((item) => item.group === "excluded") ?
    "excluded" : budgetEvidence.some((item) => item.group === "alternative") ?
      "alternative" : "main";
  if (group === "excluded") exclusionCodes.push("budget_not_supported");

  const cuisine = requestedCuisineIds(preferences).map(
    (cuisineId) => matchCuisineEvidence(candidate, cuisineId),
  );
  const missingFields = [] as Array<
    "coordinates" | "rating" | "review_count" | "price" | "opening_hours"
  >;
  if (!coordinatesAreValid) missingFields.push("coordinates");
  if (!ratingIsValid) missingFields.push("rating");
  if (
    typeof candidate.userRatingCount !== "number" ||
    !Number.isFinite(candidate.userRatingCount)
  ) {
    missingFields.push("review_count");
  }
  if (
    candidate.priceRange == null &&
    candidate.priceLevel == null
  ) {
    missingFields.push("price");
  }
  if (openNow === undefined || openNow === null) {
    missingFields.push("opening_hours");
  }

  return {
    candidate,
    eligible: exclusionCodes.length === 0,
    budgetGroup: exclusionCodes.some(
      (code) => code !== "budget_not_supported",
    ) ? "excluded" : group,
    exclusionCodes: [...new Set(exclusionCodes)],
    evidence: {
      placeId,
      cuisine,
      distanceKm: calculatedDistance,
      rating: ratingIsValid ? candidate.rating as number : null,
      userRatingCount:
        typeof candidate.userRatingCount === "number" &&
        Number.isFinite(candidate.userRatingCount) ?
          candidate.userRatingCount : null,
      halalStatus: officiallyVerifiedHalal ? "officially_verified" :
        googleListedHalal ? "google_listed_halal" : "halal_unknown",
      halalEvidenceSource: officiallyVerifiedHalal ?
        "manual_official_directory" : googleListedHalal ?
          "google_places_type" : "none",
      openingStatus: openNow === true ? "open_now" : openNow === false ?
        "closed_now" : "unknown",
      openingEvidenceSource:
        openNow === true || openNow === false ?
          "google_current_opening_hours" : "none",
      budget: budgetEvidence,
      missingFields,
    },
  };
}
