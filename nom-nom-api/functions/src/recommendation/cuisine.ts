/* eslint-disable valid-jsdoc */
import {
  CuisineId,
  CuisineMatchEvidence,
  RestaurantCandidate,
} from "./contracts.js";

export const cuisineTypeRegistry: Record<CuisineId, readonly string[]> = {
  local_food: ["malaysian_restaurant"],
  chinese: [
    "chinese_restaurant",
    "dim_sum_restaurant",
    "cantonese_restaurant",
    "chinese_noodle_restaurant",
    "dumpling_restaurant",
    "taiwanese_restaurant",
  ],
  indian: [
    "indian_restaurant",
    "north_indian_restaurant",
    "south_indian_restaurant",
  ],
  japanese: [
    "japanese_restaurant",
    "ramen_restaurant",
    "sushi_restaurant",
    "japanese_curry_restaurant",
    "japanese_izakaya_restaurant",
    "tonkatsu_restaurant",
    "yakiniku_restaurant",
    "yakitori_restaurant",
  ],
  korean: ["korean_restaurant", "korean_barbecue_restaurant"],
  thai: ["thai_restaurant"],
  western: [
    "american_restaurant",
    "hamburger_restaurant",
    "steak_house",
    "western_restaurant",
  ],
  indonesian: ["indonesian_restaurant"],
  vietnamese: ["vietnamese_restaurant"],
  italian: ["italian_restaurant", "pizza_restaurant", "pizza_delivery"],
  mexican: [
    "mexican_restaurant",
    "burrito_restaurant",
    "taco_restaurant",
    "tex_mex_restaurant",
  ],
  middle_eastern: [
    "middle_eastern_restaurant",
    "lebanese_restaurant",
    "turkish_restaurant",
    "falafel_restaurant",
    "kebab_shop",
    "persian_restaurant",
    "shawarma_restaurant",
  ],
  cafe_dessert: [
    "bakery",
    "cafe",
    "coffee_shop",
    "dessert_shop",
    "ice_cream_shop",
    "cake_shop",
    "dessert_restaurant",
    "donut_shop",
    "pastry_shop",
  ],
};

export const cuisineKeywordRegistry: Record<CuisineId, readonly string[]> = {
  local_food: ["nasi lemak", "nasi kandar", "kopitiam", "mamak"],
  chinese: ["dim sum", "szechuan", "sichuan", "bak kut teh"],
  indian: ["biryani", "banana leaf", "chettinad", "tandoori"],
  japanese: ["ramen", "sushi", "izakaya", "yakitori", "udon", "soba"],
  korean: ["tteokbokki", "samgyeopsal", "bibimbap", "kimchi"],
  thai: ["tom yum", "mookata", "som tam"],
  western: ["steakhouse", "burger grill", "american diner"],
  indonesian: ["ayam penyet", "sate padang", "bakso", "gudeg"],
  vietnamese: ["banh mi", "pho vietnam", "bun cha"],
  italian: ["trattoria", "osteria", "ristorante", "pizzeria"],
  mexican: ["taqueria", "tacos", "burrito", "quesadilla"],
  middle_eastern: ["shawarma", "kebab", "mandi", "lebanese"],
  cafe_dessert: ["patisserie", "gelato", "dessert bar", "coffee roastery"],
};

export const cuisineDisplayNames: Record<CuisineId, string> = {
  local_food: "Malaysian local food",
  chinese: "Chinese",
  indian: "Indian",
  japanese: "Japanese",
  korean: "Korean",
  thai: "Thai",
  western: "Western",
  indonesian: "Indonesian",
  vietnamese: "Vietnamese",
  italian: "Italian",
  mexican: "Mexican",
  middle_eastern: "Middle Eastern",
  cafe_dessert: "cafe or dessert",
};

const genericPlaceTypes = new Set([
  "establishment",
  "food",
  "meal_delivery",
  "meal_takeaway",
  "point_of_interest",
  "restaurant",
]);

const allSpecificTypes = new Set(
  Object.values(cuisineTypeRegistry).flatMap((types) => [...types]),
);

/** Collects unique primary and secondary Google Place types. */
function normalizedTypes(candidate: RestaurantCandidate): string[] {
  return [...new Set([
    ...(candidate.primaryType == null ? [] : [candidate.primaryType]),
    ...(candidate.types ?? []),
  ])];
}

/** Normalizes a restaurant name for whole-keyword matching. */
function normalizedName(name: string | null | undefined): string {
  return (name ?? "").toLocaleLowerCase("en").replace(/[^a-z0-9]+/g, " ")
    .trim();
}

/** Checks a curated keyword without accepting partial-word matches. */
function keywordMatches(name: string, keyword: string): boolean {
  const normalizedKeyword = normalizedName(keyword);
  return (` ${name} `).includes(` ${normalizedKeyword} `);
}

/** Returns deterministic structured or name-based cuisine evidence. */
export function matchCuisineEvidence(
  candidate: RestaurantCandidate,
  cuisineId: CuisineId,
): CuisineMatchEvidence {
  const types = normalizedTypes(candidate);
  const structuredMatch = cuisineTypeRegistry[cuisineId]
    .find((type) => types.includes(type));

  if (structuredMatch !== undefined) {
    return {
      cuisineId,
      score: 10,
      kind: "structured_type",
      matchedValue: structuredMatch,
    };
  }

  const hasSpecificStructuredType = types.some(
    (type) => allSpecificTypes.has(type) && !genericPlaceTypes.has(type),
  );
  if (hasSpecificStructuredType) {
    return {cuisineId, score: 0, kind: "none", matchedValue: null};
  }

  const name = normalizedName(candidate.name);
  const nameMatch = cuisineKeywordRegistry[cuisineId]
    .find((keyword) => keywordMatches(name, keyword));
  if (nameMatch !== undefined) {
    return {
      cuisineId,
      score: 8,
      kind: "name_keyword",
      matchedValue: nameMatch,
    };
  }

  return {cuisineId, score: 0, kind: "none", matchedValue: null};
}

/** Evaluates OR or AND cuisine requirements against candidate evidence. */
export function matchesCuisineRequirement(
  candidate: RestaurantCandidate,
  cuisineIds: CuisineId[],
  matchMode: "any" | "all",
): boolean {
  const matches = cuisineIds.map(
    (cuisineId) => matchCuisineEvidence(candidate, cuisineId).score > 0,
  );
  return matchMode === "all" ? matches.every(Boolean) : matches.some(Boolean);
}

/** Checks whether Google classifies a candidate as a food-service place. */
export function hasSupportedFoodServiceType(
  candidate: RestaurantCandidate,
): boolean {
  const types = normalizedTypes(candidate);
  return types.some(
    (type) => genericPlaceTypes.has(type) || allSpecificTypes.has(type) ||
      type === "halal_restaurant",
  );
}
