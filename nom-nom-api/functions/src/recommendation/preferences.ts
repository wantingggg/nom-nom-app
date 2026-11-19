/* eslint-disable valid-jsdoc */
import {
  AhpPriorityStatement,
  BudgetRequirement,
  CuisineId,
  CuisineRequirement,
  DirectoryPreferences,
  InterpretedPreferences,
  PreferenceSource,
  RecommendationRequest,
  SearchOrigin,
  SourcedValue,
} from "./contracts.js";

/** Returns values without duplicates while preserving order. */
function unique<T>(values: T[]): T[] {
  return [...new Set(values)];
}

/** Keeps only finite positive numeric preference values. */
function positiveNumber(value: number | null | undefined): number | null {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ?
    value : null;
}

/** Keeps only ratings in Google's zero-to-five range. */
function validRating(value: number | null | undefined): number | null {
  return typeof value === "number" && Number.isFinite(value) &&
    value >= 0 && value <= 5 ? value : null;
}

/** Validates the explicit request origin without creating a fallback. */
function validateOrigin(origin: SearchOrigin): SearchOrigin {
  if (
    !Number.isFinite(origin.latitude) ||
    origin.latitude < -90 ||
    origin.latitude > 90 ||
    !Number.isFinite(origin.longitude) ||
    origin.longitude < -180 ||
    origin.longitude > 180
  ) {
    throw new Error("A valid explicit search origin is required.");
  }

  return {...origin};
}

/** Merges saved and chatbot soft cuisines with source metadata. */
function mergeSoftCuisines(
  profileIds: CuisineId[],
  chatbotIds: CuisineId[],
): SourcedValue<CuisineId[]> | null {
  // An explicit conversational cuisine describes the current search. Saved
  // Profile cuisines remain the fallback when the conversation is silent.
  const value = unique(chatbotIds.length > 0 ? chatbotIds : profileIds);
  if (value.length === 0) return null;

  const sources: PreferenceSource[] = chatbotIds.length > 0 ?
    ["chatbot"] : ["profile"];
  return {value, sources};
}

/** Converts active Directory cuisine choices into an OR requirement. */
function directoryCuisineRequirement(
  directory?: DirectoryPreferences,
): CuisineRequirement | null {
  const ids = unique(directory?.cuisineIds ?? []);
  return ids.length === 0 ? null : {
    cuisineIds: ids,
    matchMode: "any",
    source: "directory",
  };
}

/** Preserves each active budget requirement and its independent semantics. */
function budgetRequirements(
  directoryAmount: number | null,
  directoryMode: "flexible" | "strict",
  chatbotAmount: number | null,
  chatbotMode: "flexible" | "strict" | null,
): BudgetRequirement[] {
  const requirements: BudgetRequirement[] = [];

  if (directoryAmount !== null) {
    requirements.push({
      amountMyr: directoryAmount,
      mode: directoryMode,
      source: "directory",
    });
  }
  if (chatbotAmount !== null && chatbotMode !== null) {
    requirements.push({
      amountMyr: chatbotAmount,
      mode: chatbotMode,
      source: "chatbot",
    });
  }
  return requirements;
}

/** Selects the smallest active hard distance limit. */
function strongestMaximumDistance(
  directoryValue: number | null,
  chatbotValue: number | null,
): SourcedValue<number> | null {
  const values = [
    ...(directoryValue === null ? [] : [{
      value: directoryValue,
      source: "directory" as const,
    }]),
    ...(chatbotValue === null ? [] : [{
      value: chatbotValue,
      source: "chatbot" as const,
    }]),
  ];
  if (values.length === 0) return null;
  const maximum = Math.min(...values.map((item) => item.value));
  return {
    value: maximum,
    sources: values
      .filter((item) => item.value === maximum)
      .map((item) => item.source),
  };
}

/** Selects the largest active hard minimum rating. */
function strongestMinimumRating(
  directoryValue: number | null,
  chatbotValue: number | null,
): SourcedValue<number> | null {
  const values = [
    ...(directoryValue === null ? [] : [{
      value: directoryValue,
      source: "directory" as const,
    }]),
    ...(chatbotValue === null ? [] : [{
      value: chatbotValue,
      source: "chatbot" as const,
    }]),
  ];
  if (values.length === 0) return null;
  const minimum = Math.max(...values.map((item) => item.value));
  return {
    value: minimum,
    sources: values
      .filter((item) => item.value === minimum)
      .map((item) => item.source),
  };
}

/** Interprets and merges profile, Directory, and chatbot preferences. */
export function interpretPreferences(
  request: RecommendationRequest,
): InterpretedPreferences {
  const origin = validateOrigin(request.origin);
  const profile = request.profile;
  const directory = request.directory;
  const chatbot = request.chatbot;

  const profileCuisineIds = unique(profile?.cuisineIds ?? []);
  const chatbotSoftCuisineIds = unique(chatbot?.soft?.cuisineIds ?? []);
  const cuisineRequirements: CuisineRequirement[] = [];
  const directoryCuisine = directoryCuisineRequirement(directory);
  if (directoryCuisine !== null) cuisineRequirements.push(directoryCuisine);

  const chatbotHardCuisineIds = unique(
    chatbot?.hard?.cuisine?.cuisineIds ?? [],
  );
  if (chatbotHardCuisineIds.length > 0) {
    cuisineRequirements.push({
      cuisineIds: chatbotHardCuisineIds,
      matchMode: chatbot?.hard?.cuisine?.matchMode ?? "any",
      source: "chatbot",
    });
  }

  const directoryBudget = directory?.budget?.kind === "up_to" ?
    positiveNumber(directory.budget.amountMyr) : null;
  const chatbotBudget = positiveNumber(chatbot?.hard?.budget?.amountMyr);
  const directoryDistance = directory?.distance?.kind === "within" ?
    positiveNumber(directory.distance.maxKm) : null;
  const chatbotDistance = positiveNumber(chatbot?.hard?.maxDistanceKm);
  const directoryRating = validRating(directory?.minimumRating);
  const chatbotRating = validRating(chatbot?.hard?.minimumRating);

  const halalSources = [] as Array<"profile" | "directory" | "chatbot">;
  if (profile?.halalRequired === true) halalSources.push("profile");
  if (directory?.halalRequired === true) halalSources.push("directory");
  if (chatbot?.hard?.halalRequired === true) halalSources.push("chatbot");
  const openNowSources = [] as Array<"directory" | "chatbot">;
  if (directory?.openNowRequired === true) openNowSources.push("directory");
  if (chatbot?.hard?.openNowRequired === true) openNowSources.push("chatbot");

  const profileBudget = positiveNumber(profile?.budgetMyr);
  const chatbotSoftBudget = positiveNumber(chatbot?.soft?.budgetMyr);
  const profileDistance = positiveNumber(profile?.preferredDistanceKm);
  const chatbotSoftDistance = positiveNumber(
    chatbot?.soft?.preferredDistanceKm,
  );

  const priorities: AhpPriorityStatement[] = [
    ...(chatbot?.ahpPriorities ?? []),
  ];

  return {
    origin,
    soft: {
      cuisineIds: mergeSoftCuisines(
        chatbotSoftCuisineIds.length > 0 ||
          chatbotHardCuisineIds.length > 0 ? [] : profileCuisineIds,
        chatbotSoftCuisineIds,
      ),
      budgetMyr: chatbotSoftBudget !== null ? {
        value: chatbotSoftBudget,
        sources: ["chatbot"],
      } : profileBudget !== null ? {
        value: profileBudget,
        sources: ["profile"],
      } : null,
      preferredDistanceKm: chatbotSoftDistance !== null ? {
        value: chatbotSoftDistance,
        sources: ["chatbot"],
      } : profileDistance !== null ? {
        value: profileDistance,
        sources: ["profile"],
      } : null,
    },
    hard: {
      cuisineRequirements,
      budgetRequirements: budgetRequirements(
        directoryBudget,
        directory?.budget?.kind === "up_to" &&
          directory.budget.mode === "strict" ? "strict" : "flexible",
        chatbotBudget,
        chatbot?.hard?.budget?.mode ?? null,
      ),
      maximumDistanceKm: strongestMaximumDistance(
        directoryDistance,
        chatbotDistance,
      ),
      minimumRating: strongestMinimumRating(
        directoryRating,
        chatbotRating,
      ),
      halalRequired: halalSources.length > 0,
      halalSources,
      openNowRequired: openNowSources.length > 0,
      openNowSources,
    },
    ahpPriorities: priorities,
  };
}
