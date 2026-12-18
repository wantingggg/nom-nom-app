/* eslint-disable valid-jsdoc, require-jsdoc, max-len, indent */
import {
  AhpCriterion,
  AhpPriorityStatement,
  cuisineIds,
  CuisineId,
} from "../recommendation/contracts.js";
import {
  AssistantExplanationTarget,
  AssistantFollowup,
  AssistantInterpretation,
  AssistantInterpretationIssue,
  AssistantOperationKind,
  AssistantPreferenceField,
  AssistantPreferenceOperation,
  assistantIntentKinds,
  comparisonMetrics,
  followupScopes,
  ShownBatch,
  ShownReference,
} from "./contracts.js";
import {conversationTopics} from "./conversation-replies.js";

const ahpCriteria: readonly AhpCriterion[] = [
  "cuisine_match",
  "distance",
  "price",
  "rating",
  "popularity",
];

export type AssistantInterpretationValidationReason =
  "invalid_operation_value" |
  "unsupported_field" |
  "intent_contract_mismatch" |
  "missing_required_field" |
  "unsupported_enum" |
  "invalid_structure" |
  "invalid_interpretation";

export class AssistantInterpretationValidationError extends Error {
  constructor(
    message: string,
    readonly reasonCode: AssistantInterpretationValidationReason =
      "invalid_interpretation",
  ) {
    super(message);
  }
}

function structuralReason(value: unknown): AssistantInterpretationValidationReason {
  return value === undefined ? "missing_required_field" : "invalid_structure";
}

function valueReason(
  value: unknown,
  field: string,
): AssistantInterpretationValidationReason {
  if (value === undefined) return "missing_required_field";
  return field.includes(".value") || field.endsWith("_value") ?
    "invalid_operation_value" : "invalid_structure";
}

function object(value: unknown, field: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new AssistantInterpretationValidationError(
      `${field} must be an object.`,
      field.includes(".value") ? valueReason(value, field) :
        structuralReason(value),
    );
  }
  return value as Record<string, unknown>;
}

function strictObject(
  value: unknown,
  field: string,
  keys: readonly string[],
): Record<string, unknown> {
  const result = object(value, field);
  const unexpected = Object.keys(result).filter((key) => !keys.includes(key));
  if (unexpected.length > 0) {
    throw new AssistantInterpretationValidationError(
      `${field} contains unsupported fields: ${unexpected.join(", ")}.`,
      "unsupported_field",
    );
  }
  return result;
}

function enumValue<T extends string>(
  value: unknown,
  field: string,
  values: readonly T[],
): T {
  if (typeof value !== "string" || !values.includes(value as T)) {
    throw new AssistantInterpretationValidationError(
      `${field} is not supported.`,
      field.endsWith(".field") ? "unsupported_field" : "unsupported_enum",
    );
  }
  return value as T;
}

function text(value: unknown, field: string, maximum: number): string {
  if (typeof value !== "string" || value.trim().length === 0 ||
    value.length > maximum) {
    throw new AssistantInterpretationValidationError(
      `${field} must be a non-empty string up to ${maximum} characters.`,
      valueReason(value, field),
    );
  }
  return value.trim();
}

function number(
  value: unknown,
  field: string,
  minimum: number,
  maximum: number,
): number {
  if (typeof value !== "number" || !Number.isFinite(value) ||
    value < minimum || value > maximum) {
    throw new AssistantInterpretationValidationError(
      `${field} must be between ${minimum} and ${maximum}.`,
      valueReason(value, field),
    );
  }
  return value;
}

function cuisineList(value: unknown, field: string): CuisineId[] {
  if (!Array.isArray(value) || value.length === 0 || value.length > 13) {
    throw new AssistantInterpretationValidationError(
      `${field} must contain between 1 and 13 cuisines.`,
      valueReason(value, field),
    );
  }
  const parsed = value.map((entry, index) => enumValue(
    entry,
    `${field}[${index}]`,
    cuisineIds,
  ));
  if (new Set(parsed).size !== parsed.length) {
    throw new AssistantInterpretationValidationError(`${field} contains duplicates.`);
  }
  return parsed;
}

function criterion(value: unknown, field: string): AhpCriterion {
  return enumValue(value, field, ahpCriteria);
}

function criteria(
  value: unknown,
  field: string,
  minimumLength: number,
): AhpCriterion[] {
  if (!Array.isArray(value) || value.length < minimumLength ||
    value.length > 5) {
    throw new AssistantInterpretationValidationError(
      `${field} must contain between ${minimumLength} and 5 criteria.`,
      valueReason(value, field),
    );
  }
  const parsed = value.map((entry, index) => criterion(
    entry,
    `${field}[${index}]`,
  ));
  if (new Set(parsed).size !== parsed.length) {
    throw new AssistantInterpretationValidationError(`${field} contains duplicates.`);
  }
  return parsed;
}

function priority(value: unknown, field: string): AhpPriorityStatement {
  const raw = strictObject(value, field, [
    "kind", "criteria", "criterion", "otherCriterion", "ratio",
  ]);
  const kind = enumValue(raw.kind, `${field}.kind`, [
    "most_important",
    "more_important_than",
    "much_more_important_than",
    "times_as_important",
    "equally_important",
  ] as const);
  if (kind === "most_important" || kind === "equally_important") {
    return {kind, criteria: criteria(
      raw.criteria,
      `${field}.criteria`,
      kind === "equally_important" ? 2 : 1,
    )};
  }
  const parsedCriterion = criterion(raw.criterion, `${field}.criterion`);
  const parsedOtherCriterion = criterion(
    raw.otherCriterion,
    `${field}.otherCriterion`,
  );
  if (parsedCriterion === parsedOtherCriterion) {
    throw new AssistantInterpretationValidationError(
      `${field} cannot compare a criterion with itself.`,
    );
  }
  if (kind === "times_as_important") {
    return {
      kind,
      criterion: parsedCriterion,
      otherCriterion: parsedOtherCriterion,
      ratio: number(raw.ratio, `${field}.ratio`, 1, 9),
    };
  }
  if (kind === "more_important_than") {
    return {
      kind,
      criterion: parsedCriterion,
      otherCriterion: parsedOtherCriterion,
      ...(raw.ratio === undefined ? {} : {
        ratio: number(raw.ratio, `${field}.ratio`, 1, 9),
      }),
    };
  }
  return {
    kind,
    criterion: parsedCriterion,
    otherCriterion: parsedOtherCriterion,
  };
}

function priorities(value: unknown, field: string): AhpPriorityStatement[] {
  if (!Array.isArray(value) || value.length > 20) {
    throw new AssistantInterpretationValidationError(
      `${field} must be an array of up to 20 statements.`,
      valueReason(value, field),
    );
  }
  return value.map((entry, index) => priority(entry, `${field}[${index}]`));
}

const operationKinds = ["set", "replace", "remove", "keep"] as const;
const preferenceFields = [
  "soft_cuisines",
  "soft_budget_myr",
  "soft_preferred_distance_km",
  "soft_price_preference",
  "soft_distance_preference",
  "hard_cuisines",
  "hard_budget",
  "hard_max_distance_km",
  "hard_minimum_rating",
  "hard_halal_required",
  "hard_open_now_required",
  "ahp_priorities",
  "location_query",
  "search_query",
] as const;

function operationValue(field: AssistantPreferenceField, value: unknown):
  AssistantPreferenceOperation["value"] {
  switch (field) {
    case "soft_cuisines": return cuisineList(value, `${field}.value`);
    case "soft_budget_myr": return number(value, `${field}.value`, 0.01, 10000);
    case "soft_preferred_distance_km":
    case "hard_max_distance_km":
      return number(value, `${field}.value`, 0.01, 500);
    case "soft_price_preference":
      return enumValue(value, `${field}.value`, ["lower"] as const);
    case "soft_distance_preference":
      return enumValue(value, `${field}.value`, ["closer"] as const);
    case "hard_cuisines": {
      const raw = strictObject(value, `${field}.value`, ["cuisineIds", "matchMode"]);
      return {
        cuisineIds: cuisineList(raw.cuisineIds, `${field}.value.cuisineIds`),
        matchMode: enumValue(
          raw.matchMode,
          `${field}.value.matchMode`,
          ["any", "all"] as const,
        ),
      };
    }
    case "hard_budget": {
      const raw = strictObject(value, `${field}.value`, ["amountMyr", "mode"]);
      return {
        amountMyr: number(raw.amountMyr, `${field}.value.amountMyr`, 0.01, 10000),
        mode: enumValue(
          raw.mode,
          `${field}.value.mode`,
          ["flexible", "strict"] as const,
        ),
      };
    }
    case "hard_minimum_rating":
      return number(value, `${field}.value`, 0, 5);
    case "hard_halal_required":
    case "hard_open_now_required":
      if (value !== true) {
        throw new AssistantInterpretationValidationError(
          `${field}.value must be true; use remove to clear the conversational requirement.`,
          "invalid_operation_value",
        );
      }
      return true;
    case "ahp_priorities": return priorities(value, `${field}.value`);
    case "location_query": return text(value, `${field}.value`, 120);
    case "search_query": return text(value, `${field}.value`, 120);
  }
}

function operation(value: unknown, index: number): AssistantPreferenceOperation {
  const fieldName = `operations[${index}]`;
  const raw = strictObject(value, fieldName, [
    "kind", "field", "value", "evidenceText",
  ]);
  const kind = enumValue<AssistantOperationKind>(
    raw.kind,
    `${fieldName}.kind`,
    operationKinds,
  );
  const field = enumValue<AssistantPreferenceField>(
    raw.field,
    `${fieldName}.field`,
    preferenceFields,
  );
  const evidenceText = raw.evidenceText === undefined ? undefined :
    text(raw.evidenceText, `${fieldName}.evidenceText`, 160);
  if (kind === "remove" || kind === "keep") {
    if (raw.value !== undefined) {
      throw new AssistantInterpretationValidationError(
        `${fieldName}.value is not allowed for ${kind}.`,
        "invalid_operation_value",
      );
    }
    return {kind, field, ...(evidenceText === undefined ? {} : {evidenceText})};
  }
  if (raw.value === undefined) {
    throw new AssistantInterpretationValidationError(
      `${fieldName}.value is required for ${kind}.`,
      "missing_required_field",
    );
  }
  return {
    kind,
    field,
    value: operationValue(field, raw.value),
    ...(evidenceText === undefined ? {} : {evidenceText}),
  };
}

function issue(value: unknown, field: string): AssistantInterpretationIssue {
  const raw = strictObject(value, field, ["code", "message", "fields"]);
  if (!Array.isArray(raw.fields) || raw.fields.length === 0 ||
    raw.fields.length > preferenceFields.length) {
    throw new AssistantInterpretationValidationError(
      `${field}.fields must be a non-empty array.`,
    );
  }
  return {
    code: text(raw.code, `${field}.code`, 80),
    message: text(raw.message, `${field}.message`, 240),
    fields: raw.fields.map((entry, index) => enumValue(
      entry,
      `${field}.fields[${index}]`,
      preferenceFields,
    )),
  };
}

function issues(value: unknown, field: string): AssistantInterpretationIssue[] {
  if (!Array.isArray(value) || value.length > 10) {
    throw new AssistantInterpretationValidationError(
      `${field} must be an array of up to 10 issues.`,
      value === undefined ? "missing_required_field" : "invalid_structure",
    );
  }
  return value.map((entry, index) => issue(entry, `${field}[${index}]`));
}

function explanation(value: unknown): AssistantExplanationTarget | null {
  if (value === null) return null;
  const raw = strictObject(value, "explanationTarget", ["kind", "placeId", "topic"]);
  const kind = enumValue(raw.kind, "explanationTarget.kind", [
    "restaurant_reason", "match_score", "ranking_method", "evidence_limit",
  ] as const);
  if (kind === "restaurant_reason") {
    return {kind, placeId: text(raw.placeId, "explanationTarget.placeId", 240)};
  }
  if (kind === "match_score") {
    return raw.placeId === undefined ? {kind} : {
      kind,
      placeId: text(raw.placeId, "explanationTarget.placeId", 240),
    };
  }
  if (kind === "evidence_limit") {
    return {
      kind,
      topic: enumValue(
        raw.topic,
        "explanationTarget.topic",
        ["price", "halal", "opening_hours"] as const,
      ),
    };
  }
  return {kind};
}

function batch(value: unknown, field: string): {batch?: ShownBatch} {
  if (value === undefined || value === null) return {};
  if (value === "latest" || value === "previous") return {batch: value};
  return {batch: wholeNumber(value, field, 20)};
}

function wholeNumber(value: unknown, field: string, maximum: number): number {
  const parsed = number(value, field, 1, maximum);
  if (!Number.isInteger(parsed)) {
    throw new AssistantInterpretationValidationError(
      `${field} must be a whole number.`,
      "invalid_structure",
    );
  }
  return parsed;
}

function shownReference(value: unknown, field: string): ShownReference {
  const raw = strictObject(value, field, [
    "kind", "index", "count", "from", "batch", "text",
  ]);
  const kind = enumValue(
    raw.kind, `${field}.kind`, ["position", "range", "name"] as const,
  );
  if (kind === "name") {
    return {kind, text: text(raw.text, `${field}.text`, 120)};
  }
  const from = raw.from === undefined ? "start" :
    enumValue(raw.from, `${field}.from`, ["start", "end"] as const);
  return kind === "position" ? {
    kind, from, index: wholeNumber(raw.index, `${field}.index`, 1000),
    ...batch(raw.batch, `${field}.batch`),
  } : {
    kind, from, count: wholeNumber(raw.count, `${field}.count`, 1000),
    ...batch(raw.batch, `${field}.batch`),
  };
}

function flag(value: unknown, field: string): boolean {
  if (value === undefined || value === null) return false;
  if (typeof value !== "boolean") {
    throw new AssistantInterpretationValidationError(
      `${field} must be true or false.`,
      "invalid_structure",
    );
  }
  return value;
}

/** Omitted parts mean the ordinary case: everything shown so far. */
function followup(
  value: unknown,
  intent: "compare" | "details" | "more",
): AssistantFollowup {
  const raw = value === undefined || value === null ? {} :
    strictObject(value, "followup", [
      "metric", "scope", "references", "distanceFrom", "aspect",
      "refersToShownList", "widerArea", "count",
    ]);
  const references = raw.references ?? [];
  if (!Array.isArray(references) || references.length > 20) {
    throw new AssistantInterpretationValidationError(
      "followup.references must be an array of up to 20 references.",
      "invalid_structure",
    );
  }
  const metric = raw.metric === undefined || raw.metric === null ? null :
    enumValue(raw.metric, "followup.metric", comparisonMetrics);
  return {
    metric: intent === "compare" ? metric ?? "overview" : null,
    scope: raw.scope === undefined || raw.scope === null ? "shown" :
      enumValue(raw.scope, "followup.scope", followupScopes),
    references: references.map((entry, index) =>
      shownReference(entry, `followup.references[${index}]`)),
    distanceFrom: raw.distanceFrom === undefined || raw.distanceFrom === null ?
      "unspecified" : enumValue(
        raw.distanceFrom, "followup.distanceFrom",
        ["user", "search_area", "unspecified"] as const,
      ),
    aspect: raw.aspect === undefined || raw.aspect === null ? "about" :
      enumValue(raw.aspect, "followup.aspect", ["about", "reason"] as const),
    refersToShownList: flag(raw.refersToShownList, "followup.refersToShownList"),
    widerArea: intent === "more" && flag(raw.widerArea, "followup.widerArea"),
    ...(intent !== "more" || raw.count === undefined || raw.count === null ?
      {} : {count: wholeNumber(raw.count, "followup.count", 1000)}),
  };
}

/** Validates untrusted Gemini output before it can affect conversation state. */
export function validateAssistantInterpretation(
  value: unknown,
): AssistantInterpretation {
  const raw = strictObject(value, "interpretation", [
    "schemaVersion",
    "language",
    "intent",
    "operations",
    "ambiguities",
    "contradictions",
    "clarificationQuestion",
    "explanationTarget",
    "followup",
    "topic",
    "answerFocus",
  ]);
  if (raw.schemaVersion !== 1 || raw.language !== "en") {
    throw new AssistantInterpretationValidationError(
      "Only assistant schema version 1 in English is supported.",
      "unsupported_enum",
    );
  }
  const intent = enumValue(raw.intent, "intent", assistantIntentKinds);
  if (!Array.isArray(raw.operations) || raw.operations.length > 20) {
    throw new AssistantInterpretationValidationError(
      "operations must be an array of up to 20 operations.",
      raw.operations === undefined ?
        "missing_required_field" : "invalid_structure",
    );
  }
  const operations = raw.operations.map(operation);
  const duplicateFields = operations.map((item) => item.field).filter(
    (field, index, values) => values.indexOf(field) !== index,
  );
  if (duplicateFields.length > 0) {
    throw new AssistantInterpretationValidationError(
      `Each field may appear at most once per turn: ${[...new Set(duplicateFields)].join(", ")}.`,
    );
  }
  const ambiguities = issues(raw.ambiguities, "ambiguities");
  const contradictions = issues(raw.contradictions, "contradictions");
  const clarificationQuestion = raw.clarificationQuestion === null ? null :
    text(raw.clarificationQuestion, "clarificationQuestion", 240);
  const explanationTarget = explanation(raw.explanationTarget);

  if ((ambiguities.length > 0 || contradictions.length > 0 ||
      intent === "clarify") && clarificationQuestion === null) {
    throw new AssistantInterpretationValidationError(
      "A clarification question is required for ambiguity, contradiction, or clarify intent.",
      "intent_contract_mismatch",
    );
  }
  if (ambiguities.length > 0 || contradictions.length > 0) {
    if (operations.some((item) => item.kind !== "keep")) {
      throw new AssistantInterpretationValidationError(
        "Ambiguous or contradictory interpretations cannot mutate preferences.",
      );
    }
  }
  if (intent === "explain") {
    if (explanationTarget === null || operations.length > 0) {
      throw new AssistantInterpretationValidationError(
        "Explain intent requires an explanation target and no preference operations.",
        "intent_contract_mismatch",
      );
    }
  } else if (explanationTarget !== null) {
    throw new AssistantInterpretationValidationError(
      "Explanation targets are allowed only for explain intent.",
      "intent_contract_mismatch",
    );
  }
  const isFollowup = intent === "compare" || intent === "details" ||
    intent === "more";
  if ((isFollowup || intent === "converse") && operations.length > 0) {
    throw new AssistantInterpretationValidationError(
      "Follow-up and conversation intents cannot change preferences.",
      "intent_contract_mismatch",
    );
  }
  const isSearch = intent === "recommend" || intent === "refine";
  const answerFocus = !isSearch || raw.answerFocus === undefined ||
    raw.answerFocus === null ? undefined :
    enumValue(raw.answerFocus, "answerFocus", comparisonMetrics);
  if (intent === "reset" && operations.length > 0) {
    throw new AssistantInterpretationValidationError(
      "Reset intent cannot include preference operations.",
      "intent_contract_mismatch",
    );
  }
  if (intent === "refine" && operations.length === 0) {
    throw new AssistantInterpretationValidationError(
      "Refine intent requires at least one operation.",
      "intent_contract_mismatch",
    );
  }

  return {
    schemaVersion: 1,
    language: "en",
    intent,
    operations,
    ambiguities,
    contradictions,
    clarificationQuestion,
    explanationTarget,
    ...(isFollowup ? {followup: followup(raw.followup, intent)} : {}),
    ...(intent === "converse" ? {
      topic: enumValue(raw.topic ?? "off_topic", "topic", conversationTopics),
    } : {}),
    ...(answerFocus === undefined ? {} : {answerFocus}),
  };
}
