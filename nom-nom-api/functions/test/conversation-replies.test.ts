/* eslint-disable max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {conversationReplies, conversationReply, ratingOrReviewsAnswer, smallTalkTopic} from "../src/assistant/conversation-replies.js";
import {safeHistoryText} from "../src/assistant/stored-safety.js";

test("small talk is recognised in varied forms", () => {
  for (const [message, topic] of [
    ["Hi!", "greeting"], ["hiii", "greeting"], ["Hello there 👋", "greeting"], ["Hey Nom Nom", "greeting"],
    ["Good morning", "greeting"], ["How are you?", "how_are_you"], ["hi, how are you today?", "how_are_you"],
    ["Thank you so much!", "thanks"], ["ok thanks", "thanks"], ["tq", "thanks"],
    ["What can you do?", "capabilities"], ["I'm hungry", "hungry"], ["Hi, I’m so hungry!!", "hungry"],
    ["Bye", "goodbye"], ["ok", "acknowledgement"],
  ] as const) assert.equal(smallTalkTopic(message), topic, message);
});

test("anything containing a request is left to the interpreter", () => {
  for (const message of [
    "Hi, recommend Japanese food near me", "I'm hungry, find me ramen", "Thanks, show me more options",
    "Recommend some food near me", "Hello Kitty cafe", "What can you recommend?", "ok the second one",
    "Good morning, breakfast near PJ", "Hi-Tea buffet",
  ]) assert.equal(smallTalkTopic(message), null, message);
});

test("plain agreement is not swallowed while a question is waiting", () => {
  assert.equal(smallTalkTopic("ok", true), null);
  assert.equal(smallTalkTopic("no thanks", true), "thanks");
});

test("fixed replies survive in Chat History", () => {
  for (const reply of Object.values(conversationReplies).flat()) assert.equal(safeHistoryText("assistant", reply), reply);
  // Sent by the backend released on 2026-12-16 and saved in existing chats.
  for (const reply of [
    "Hi there! What are you craving today? I can help you find restaurants based on your preferences, budget and location.",
    "I'm doing great, and ready to find you something tasty! What are you in the mood for?",
    "You're welcome! Just let me know whenever you'd like more food ideas.",
    "I can recommend restaurants using your saved preferences, cuisine, budget, distance and Halal needs. I can also compare the ones I've shown you, tell you more about one, or find more options. What would you like to eat?",
    "Let's fix that! What are you craving? Tell me a cuisine, budget or area, or just say \"recommend food near me\".",
    "Great! Tell me whenever you'd like another recommendation or a comparison.",
    "Bye for now, and enjoy your meal!",
    "I'm best at finding food! Tell me a cuisine, budget or area and I'll look for restaurants.",
  ]) assert.equal(safeHistoryText("assistant", reply), reply);
});

test("replies vary by turn, and the same turn always gets the same one", () => {
  assert.notEqual(conversationReply("greeting", 0), conversationReply("greeting", 1));
  assert.equal(conversationReply("greeting", 4), conversationReply("greeting", 4));
});

test("only a plain answer settles rating or reviews", () => {
  for (const message of ["rating", " Rating. ", "RATINGS!", "the highest rating", "Highest-rated", "best rating"]) {
    assert.equal(ratingOrReviewsAnswer(message), "highest_rating", message);
  }
  for (const message of ["reviews", "Review", "most reviews?", "the most reviews", "Most reviewed", "number of reviews"]) {
    assert.equal(ratingOrReviewsAnswer(message), "most_reviews", message);
  }
  for (const message of ["", "highest review", "rated", "both", "rating please in KL", "rating but only halal", "not rating",
    "rating and reviews", "reviews of the second one", "no", "rating 4"]) assert.equal(ratingOrReviewsAnswer(message), null, message);
});
