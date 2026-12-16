/* eslint-disable max-len */
import assert from "node:assert/strict";
import test from "node:test";
import {conversationReplies, smallTalkTopic} from "../src/assistant/conversation-replies.js";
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
  for (const reply of Object.values(conversationReplies)) assert.equal(safeHistoryText("assistant", reply), reply);
});
