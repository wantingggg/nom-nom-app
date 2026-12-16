/* eslint-disable max-len, require-jsdoc, valid-jsdoc */

export const conversationTopics = [
  "greeting", "how_are_you", "thanks", "capabilities", "hungry",
  "acknowledgement", "goodbye", "off_topic",
] as const;

export type ConversationTopic = typeof conversationTopics[number];

/**
 * Nom Nom's own fixed text: safe to store, and never from a model or Google.
 * Keep every sentence that was ever released: saved chats show only these.
 */
export const conversationReplies: Record<ConversationTopic, readonly string[]> = {
  greeting: [
    "Hey there! What are you craving today?",
    "Hi! Hungry for something in particular? Tell me a dish, a budget or an area.",
  ],
  how_are_you: [
    "I'm doing well, thank you! What are you in the mood for?",
    "Feeling good, and ready to find you something tasty. What sounds nice today?",
  ],
  thanks: [
    "You're welcome! Hope you find something delicious.",
    "Happy to help! Enjoy your meal.",
  ],
  capabilities: [
    "I can find places that suit your tastes, budget, distance and Halal needs. I can also compare the ones I've shown you, tell you more about one, or find a few more. What would you like to eat?",
  ],
  hungry: [
    "Let's fix that! What are you craving? A dish, a budget or an area is enough to start.",
    "Then let's find you something good. Any cuisine or budget in mind?",
  ],
  acknowledgement: [
    "Great! I'm here whenever you'd like more ideas or a quick comparison.",
    "Sounds good! Just say the word when you'd like more ideas.",
  ],
  goodbye: [
    "Bye for now, and enjoy your meal!",
  ],
  off_topic: [
    "I'm best with food! Tell me a dish, a budget or an area, and I'll find some places.",
  ],
};

/** From earlier releases and no longer sent; kept for saved chats. */
const earlierReplies: readonly string[] = [
  "Hi there! What are you craving today? I can help you find restaurants based on your preferences, budget and location.",
  "I'm doing great, and ready to find you something tasty! What are you in the mood for?",
  "You're welcome! Just let me know whenever you'd like more food ideas.",
  "I can recommend restaurants using your saved preferences, cuisine, budget, distance and Halal needs. I can also compare the ones I've shown you, tell you more about one, or find more options. What would you like to eat?",
  "Let's fix that! What are you craving? Tell me a cuisine, budget or area, or just say \"recommend food near me\".",
  "Great! Tell me whenever you'd like another recommendation or a comparison.",
  "Bye for now, and enjoy your meal!",
  "I'm best at finding food! Tell me a cuisine, budget or area and I'll look for restaurants.",
];

export const storedConversationReplies: readonly string[] = [
  ...Object.values(conversationReplies).flat(), ...earlierReplies,
];

/** Varies by turn, so a retried turn gets the same sentence. */
export function conversationReply(topic: ConversationTopic, turn: number): string {
  const replies = conversationReplies[topic];
  return replies[turn % replies.length];
}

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

/**
 * The whole message must be one plain answer to "highest rating or most
 * reviews?". Anything longer may change the request, so it is interpreted.
 */
export function ratingOrReviewsAnswer(message: string): "highest_rating" | "most_reviews" | null {
  const text = message.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
  if (/^(?:the )?(?:(?:highest|best) )?ratings?$|^(?:the )?(?:highest|best) rated$/.test(text)) return "highest_rating";
  // "Highest review" is the unclear wording itself, so it is not an answer.
  return /^(?:the )?(?:most |number of |most number of )?reviews?$|^(?:the )?most reviewed$|^(?:the )?review count$/.test(text) ?
    "most_reviews" : null;
}
