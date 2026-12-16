/* eslint-disable max-len, require-jsdoc, valid-jsdoc */

export const conversationTopics = [
  "greeting", "how_are_you", "thanks", "capabilities", "hungry",
  "acknowledgement", "goodbye", "off_topic",
] as const;

export type ConversationTopic = typeof conversationTopics[number];

/** Nom Nom's own fixed text: safe to store, and never from a model or Google. */
export const conversationReplies: Record<ConversationTopic, string> = {
  greeting: "Hi there! What are you craving today? I can help you find restaurants based on your preferences, budget and location.",
  how_are_you: "I'm doing great, and ready to find you something tasty! What are you in the mood for?",
  thanks: "You're welcome! Just let me know whenever you'd like more food ideas.",
  capabilities: "I can recommend restaurants using your saved preferences, cuisine, budget, distance and Halal needs. I can also compare the ones I've shown you, tell you more about one, or find more options. What would you like to eat?",
  hungry: "Let's fix that! What are you craving? Tell me a cuisine, budget or area, or just say \"recommend food near me\".",
  acknowledgement: "Great! Tell me whenever you'd like another recommendation or a comparison.",
  goodbye: "Bye for now, and enjoy your meal!",
  off_topic: "I'm best at finding food! Tell me a cuisine, budget or area and I'll look for restaurants.",
};

/** Opening words that may come before another small-talk phrase. */
const opening = "(?:hi+|hello+|hey+|hiya|yo|hai|good (?:morning|afternoon|evening|day)|morning)(?: (?:there|again|nom nom|nomnom|everyone))?";

/**
 * The whole message must be small talk, so anything with a request in it
 * ("Hi, recommend Japanese food") continues to the interpreter.
 */
const smallTalk: ReadonlyArray<readonly [ConversationTopic, RegExp]> = [
  ["greeting", new RegExp(`^${opening}$`)],
  ["how_are_you", new RegExp(`^(?:${opening} )?(?:how are (?:you|u)(?: (?:today|doing|doing today))?|how r u|hows it going|how is it going|whats up)$`)],
  ["thanks", /^(?:(?:ok(?:ay)?|great|nice|perfect|cool) )?(?:thanks?|thank (?:you|u)|thx|tq|ty|many thanks|no thanks|no thank you)(?: (?:so much|very much|a lot|nom nom|nomnom|again))?$/],
  ["capabilities", new RegExp(`^(?:${opening} )?(?:what (?:can|do) (?:you|u) do|what can (?:you|u) help (?:me )?with|how can (?:you|u) help(?: me)?|who are (?:you|u)|help)$`)],
  ["hungry", new RegExp(`^(?:${opening} )?(?:im|i am|am) (?:so |very |really |super )?(?:hungry|starving)$`)],
  ["goodbye", /^(?:bye+|goodbye|bye bye|see (?:you|u|ya)(?: later)?|good night)$/],
];

/** Plain agreement. Not small talk while a question is waiting for an answer. */
const acknowledgement = /^(?:ok(?:ay)?|k|alright|got it|i see|cool|nice|great|perfect|sounds good)$/;

export function smallTalkTopic(message: string, awaitingAnswer = false): ConversationTopic | null {
  const text = message.toLowerCase().replace(/['’]/g, "").replace(/[^a-z0-9]+/g, " ").trim();
  if (text.length === 0 || text.length > 60) return null;
  for (const [topic, pattern] of smallTalk) {
    if (pattern.test(text)) return topic;
  }
  return !awaitingAnswer && acknowledgement.test(text) ? "acknowledgement" : null;
}
