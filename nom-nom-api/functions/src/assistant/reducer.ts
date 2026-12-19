/* eslint-disable valid-jsdoc, require-jsdoc, max-len, indent */
import {calculateAhp} from "../recommendation/ahp.js";
import {
  AhpPriorityStatement,
  ChatbotPreferences,
  CuisineId,
} from "../recommendation/contracts.js";
import {
  AssistantConversationState,
  AssistantInterpretation,
  AssistantPreferenceField,
  AssistantPreferenceOperation,
  AssistantReducerContext,
  AssistantReducerResult,
  HardBudgetValue,
  HardCuisineValue,
} from "./contracts.js";

export class AssistantConversationConflictError extends Error {}

/** Creates the empty canonical state used by a new persistent chat. */
export function createAssistantConversationState(): AssistantConversationState {
  return {
    schemaVersion: 1,
    revision: 0,
    soft: {},
    hard: {},
    ahpPriorities: [],
  };
}

/** A pending question is answered or dropped by the next turn, never copied. */
export function cloneState(state: AssistantConversationState): AssistantConversationState {
  return {
    schemaVersion: 1,
    revision: state.revision,
    soft: {
      ...state.soft,
      ...(state.soft.cuisineIds === undefined ? {} : {
        cuisineIds: [...state.soft.cuisineIds],
      }),
    },
    hard: {
      ...state.hard,
      ...(state.hard.cuisine === undefined ? {} : {cuisine: {
        ...state.hard.cuisine,
        cuisineIds: [...state.hard.cuisine.cuisineIds],
      }}),
      ...(state.hard.budget === undefined ? {} : {
        budget: {...state.hard.budget},
      }),
    },
    ahpPriorities: state.ahpPriorities.map((value) => ({...value})),
    ...(state.searchQuery === undefined ? {} : {searchQuery: state.searchQuery}),
    ...(state.locationQuery === undefined ? {} : {
      locationQuery: state.locationQuery,
    }),
    ...(state.shownList === undefined ? {} : {
      shownList: structuredClone(state.shownList),
    }),
  };
}

function hasField(state: AssistantConversationState, field: AssistantPreferenceField): boolean {
  switch (field) {
    case "soft_cuisines": return state.soft.cuisineIds !== undefined;
    case "soft_budget_myr": return state.soft.budgetMyr !== undefined;
    case "soft_preferred_distance_km":
      return state.soft.preferredDistanceKm !== undefined;
    case "soft_price_preference": return state.soft.preferLowerPrice !== undefined;
    case "soft_distance_preference": return state.soft.preferCloser !== undefined;
    case "hard_cuisines": return state.hard.cuisine !== undefined;
    case "hard_budget": return state.hard.budget !== undefined;
    case "hard_max_distance_km": return state.hard.maxDistanceKm !== undefined;
    case "hard_minimum_rating": return state.hard.minimumRating !== undefined;
    case "hard_halal_required": return state.hard.halalRequired !== undefined;
    case "hard_open_now_required": return state.hard.openNowRequired !== undefined;
    case "ahp_priorities": return state.ahpPriorities.length > 0;
    case "location_query": return state.locationQuery !== undefined;
    case "search_query": return state.searchQuery !== undefined;
  }
}

function setField(
  state: AssistantConversationState,
  operation: AssistantPreferenceOperation,
): void {
  const value = operation.value;
  switch (operation.field) {
    case "soft_cuisines": state.soft.cuisineIds = [...value as CuisineId[]]; break;
    case "soft_budget_myr": state.soft.budgetMyr = value as number; break;
    case "soft_preferred_distance_km":
      state.soft.preferredDistanceKm = value as number; break;
    case "soft_price_preference": state.soft.preferLowerPrice = true; break;
    case "soft_distance_preference": state.soft.preferCloser = true; break;
    case "hard_cuisines": {
      const cuisine = value as HardCuisineValue;
      state.hard.cuisine = {...cuisine, cuisineIds: [...cuisine.cuisineIds]};
      break;
    }
    case "hard_budget": state.hard.budget = {...value as HardBudgetValue}; break;
    case "hard_max_distance_km": state.hard.maxDistanceKm = value as number; break;
    case "hard_minimum_rating": state.hard.minimumRating = value as number; break;
    case "hard_halal_required": state.hard.halalRequired = true; break;
    case "hard_open_now_required": state.hard.openNowRequired = true; break;
    case "ahp_priorities":
      state.ahpPriorities = (value as AhpPriorityStatement[]).map(
        (priority) => ({...priority}),
      );
      break;
    case "location_query": state.locationQuery = value as string; break;
    case "search_query": state.searchQuery = value as string; break;
  }
}

function removeField(
  state: AssistantConversationState,
  field: AssistantPreferenceField,
): void {
  switch (field) {
    case "soft_cuisines": delete state.soft.cuisineIds; break;
    case "soft_budget_myr": delete state.soft.budgetMyr; break;
    case "soft_preferred_distance_km": delete state.soft.preferredDistanceKm; break;
    case "soft_price_preference": delete state.soft.preferLowerPrice; break;
    case "soft_distance_preference": delete state.soft.preferCloser; break;
    case "hard_cuisines": delete state.hard.cuisine; break;
    case "hard_budget": delete state.hard.budget; break;
    case "hard_max_distance_km": delete state.hard.maxDistanceKm; break;
    case "hard_minimum_rating": delete state.hard.minimumRating; break;
    case "hard_halal_required": delete state.hard.halalRequired; break;
    case "hard_open_now_required": delete state.hard.openNowRequired; break;
    case "ahp_priorities": state.ahpPriorities = []; break;
    case "location_query": delete state.locationQuery; break;
    case "search_query": delete state.searchQuery; break;
  }
}

function applyOperation(
  state: AssistantConversationState,
  operation: AssistantPreferenceOperation,
): void {
  if (operation.kind === "keep") return;
  const exists = hasField(state, operation.field);
  if (operation.kind === "set" && exists) {
    throw new AssistantConversationConflictError(
      `${operation.field} already exists; use replace to change it.`,
    );
  }
  if (operation.kind === "replace" && !exists) {
    throw new AssistantConversationConflictError(
      `${operation.field} does not exist; use set to add it.`,
    );
  }
  if (operation.kind === "remove") {
    removeField(state, operation.field);
    return;
  }
  setField(state, operation);
}

const otherBudgetField: Partial<Record<AssistantPreferenceField, AssistantPreferenceField>> = {
  soft_budget_myr: "hard_budget",
  hard_budget: "soft_budget_myr",
};

/**
 * A preferred budget and a budget limit are separate fields, so changing from
 * one to the other must also clear the old one. Both stay when this turn names
 * both, or when one of two saved budgets is only updated. The interpreter may
 * also name the wrong type for a budget the chat already has.
 */
function withBudgetSwitch(
  current: AssistantConversationState,
  operations: readonly AssistantPreferenceOperation[],
): AssistantPreferenceOperation[] {
  return operations.flatMap((operation) => {
    const other = otherBudgetField[operation.field];
    if (other === undefined || operation.kind === "keep" ||
        hasField(current, operation.field) || !hasField(current, other)) return [operation];
    const otherNamed = operations.some((item) => item.field === other);
    if (operation.kind === "remove") {
      return otherNamed ? [] : [{...operation, field: other}];
    }
    const added = {...operation, kind: "set" as const};
    return otherNamed ? [added] : [{kind: "remove" as const, field: other}, added];
  });
}

/** Every cuisine the conversation currently names. */
function statedCuisines(state: AssistantConversationState): CuisineId[] {
  return [...(state.soft.cuisineIds ?? []), ...(state.hard.cuisine?.cuisineIds ?? [])];
}

/**
 * The named food leads the search, so one left over from a different cuisine
 * would override the new request. It is dropped only when this turn changed to
 * entirely different cuisines and did not mention the food itself.
 */
function dropOutdatedFood(
  current: AssistantConversationState,
  next: AssistantConversationState,
  operations: readonly AssistantPreferenceOperation[],
): void {
  if (operations.some((operation) => operation.field === "search_query")) return;
  const before = statedCuisines(current);
  const after = statedCuisines(next);
  if (before.length > 0 && after.length > 0 &&
      !after.some((id) => before.includes(id))) delete next.searchQuery;
}

/** Converts canonical conversation state into the existing engine contract. */
export function conversationChatbotPreferences(
  state: AssistantConversationState,
): ChatbotPreferences {
  const soft: ChatbotPreferences["soft"] = {
    ...(state.soft.cuisineIds === undefined ? {} : {
      cuisineIds: [...state.soft.cuisineIds],
    }),
    ...(state.soft.budgetMyr === undefined ? {} : {
      budgetMyr: state.soft.budgetMyr,
    }),
    ...(state.soft.preferredDistanceKm === undefined ? {} : {
      preferredDistanceKm: state.soft.preferredDistanceKm,
    }),
  };
  const hard: ChatbotPreferences["hard"] = {
    ...(state.hard.cuisine === undefined ? {} : {cuisine: {
      ...state.hard.cuisine,
      cuisineIds: [...state.hard.cuisine.cuisineIds],
    }}),
    ...(state.hard.budget === undefined ? {} : {
      budget: {...state.hard.budget},
    }),
    ...(state.hard.maxDistanceKm === undefined ? {} : {
      maxDistanceKm: state.hard.maxDistanceKm,
    }),
    ...(state.hard.minimumRating === undefined ? {} : {
      minimumRating: state.hard.minimumRating,
    }),
    ...(state.hard.halalRequired === undefined ? {} : {
      halalRequired: state.hard.halalRequired,
    }),
    ...(state.hard.openNowRequired === undefined ? {} : {
      openNowRequired: state.hard.openNowRequired,
    }),
  };
  return {
    ...(Object.keys(soft).length === 0 ? {} : {soft}),
    ...(Object.keys(hard).length === 0 ? {} : {hard}),
    ...(state.ahpPriorities.length === 0 ? {} : {
      ahpPriorities: state.ahpPriorities.map((value) => ({...value})),
    }),
  };
}

/** The preferences alone, as the interpreter sees them. */
export function interpreterState(
  state: AssistantConversationState,
): AssistantConversationState {
  const copy = cloneState(state);
  delete copy.shownList;
  return copy;
}

/** Applies one validated interpretation without relaxing saved Profile Halal. */
export function reduceAssistantConversation(
  current: AssistantConversationState,
  interpretation: AssistantInterpretation,
  context: AssistantReducerContext,
): AssistantReducerResult {
  if (interpretation.intent === "explain") {
    if (interpretation.explanationTarget === null) {
      throw new AssistantConversationConflictError("Explanation target is missing.");
    }
    return {
      kind: "explanation",
      state: cloneState(current),
      target: interpretation.explanationTarget,
    };
  }
  if (interpretation.ambiguities.length > 0 ||
      interpretation.contradictions.length > 0 ||
      interpretation.intent === "clarify") {
    if (interpretation.clarificationQuestion === null) {
      throw new AssistantConversationConflictError("Clarification question is missing.");
    }
    return {
      kind: "clarification_required",
      state: cloneState(current),
      question: interpretation.clarificationQuestion,
      ambiguities: interpretation.ambiguities,
      contradictions: interpretation.contradictions,
    };
  }

  const next = interpretation.intent === "reset" ?
    createAssistantConversationState() : cloneState(current);
  for (const operation of withBudgetSwitch(next, interpretation.operations)) {
    applyOperation(next, operation);
  }
  dropOutdatedFood(current, next, interpretation.operations);

  const ahp = calculateAhp(next.ahpPriorities);
  if (ahp.status === "priority_conflict") {
    throw new AssistantConversationConflictError(ahp.message);
  }
  if (ahp.status === "solver_failure" || ahp.status === "validation_failure") {
    throw new AssistantConversationConflictError(
      "The interpreted importance preferences could not be validated.",
    );
  }

  next.revision = current.revision + 1;
  const effectiveHalalRequired = context.profileHalalRequired ||
    next.hard.halalRequired === true;
  const removedChatbotHalal = interpretation.operations.some(
    (operation) => operation.field === "hard_halal_required" &&
      operation.kind === "remove",
  );
  const notices = context.profileHalalRequired && removedChatbotHalal ? [
    "Saved Profile Halal remains mandatory.",
  ] : [];
  return {
    kind: "applied",
    state: next,
    chatbot: conversationChatbotPreferences(next),
    effectiveHalalRequired,
    notices,
  };
}
