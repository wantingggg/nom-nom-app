/* eslint-disable require-jsdoc, valid-jsdoc */
import {
  AssistantInterpretation,
  AssistantInterpretationTransport,
  AssistantTransportInput,
} from "./contracts.js";
import {validateAssistantInterpretation} from "./validation.js";

/** Runs any interpreter through the mandatory untrusted-output validator. */
export async function interpretAssistantMessage(
  transport: AssistantInterpretationTransport,
  input: AssistantTransportInput,
): Promise<AssistantInterpretation> {
  const untrusted = await transport.interpret(input);
  return validateAssistantInterpretation(untrusted);
}

/** Test transport; live Vertex AI integration is intentionally deferred. */
export class MockAssistantInterpretationTransport implements
  AssistantInterpretationTransport {
  constructor(private readonly outputs: unknown[]) {}

  readonly calls: AssistantTransportInput[] = [];

  async interpret(input: AssistantTransportInput): Promise<unknown> {
    this.calls.push({
      ...input,
      state: structuredClone(input.state),
      ...(input.grounding === undefined ? {} : {
        grounding: structuredClone(input.grounding),
      }),
      signal: input.signal,
    });
    if (this.outputs.length === 0) {
      throw new Error("No mocked Gemini interpretation remains.");
    }
    return this.outputs.shift();
  }
}
