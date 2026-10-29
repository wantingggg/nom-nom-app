/**
 * Search-only evidence mask. Price and opening fields are deliberately retained
 * as Google evidence; no inferred meal price or opening state is added later.
 */
export const recommendationPlacesFieldMask = [
  "places.id",
  "places.displayName",
  "places.formattedAddress",
  "places.location",
  "places.primaryType",
  "places.types",
  "places.businessStatus",
  "places.rating",
  "places.userRatingCount",
  "places.priceLevel",
  "places.priceRange",
  "places.currentOpeningHours",
  "places.photos",
].join(",");

export const recommendationTextPlacesFieldMask = [
  recommendationPlacesFieldMask,
  "nextPageToken",
].join(",");
