import { expect, test } from "bun:test";
import { suggestionFrom } from "./prediction";

test("reads a prediction split across text parts without exposing reasoning", () => {
  expect(suggestionFrom({
    stopReason: "stop",
    content: [
      { type: "thinking", thinking: "reasoning" },
      { type: "text", text: '{"suggestion":"  update ' },
      { type: "text", text: 'Cargo.toml  "}' },
    ],
  })).toBe("update Cargo.toml");
});

test("abstains on malformed output or an unsafe draft", () => {
  for (const suggestion of [null, 1, "", "  /quit", "!ls", "one\ntwo", "\x1b[2J", "x".repeat(121)]) {
    const text = JSON.stringify({ suggestion });
    expect(suggestionFrom({ stopReason: "stop", content: [{ type: "text", text }] })).toBeUndefined();
  }
  expect(suggestionFrom({ stopReason: "stop", content: [{ type: "text", text: "not JSON" }] })).toBeUndefined();
});

test("discards incomplete or tool-using samples even with a valid suggestion", () => {
  const text = '{"suggestion":"run the tests"}';
  expect(suggestionFrom({ stopReason: "length", content: [{ type: "text", text }] })).toBeUndefined();
  expect(suggestionFrom({
    stopReason: "stop",
    content: [{ type: "text", text }, { type: "toolCall", id: "1", name: "bash", arguments: {} }],
  })).toBeUndefined();
});
