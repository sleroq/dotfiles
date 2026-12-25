import { expect, mock, test } from "bun:test";
import sessionTitle from "./index";

async function requestTitle(model) {
  const handlers = new Map();
  sessionTitle({
    on: (event, handler) => handlers.set(event, handler),
    getSessionName: () => undefined,
  });
  const find = mock((provider, id) => ({ provider, id }));
  // Simulate a provider failure to exercise the no-fallback requirement.
  const streamSimple = mock(() => ({ result: async () => ({ stopReason: "error" }) }));
  handlers.get("input")({ source: "interactive", text: "Fix parser crash" }, {
    mode: "tui",
    model,
    modelRegistry: { find, streamSimple },
    sessionManager: { getSessionFile: () => "test.jsonl", getSessionId: () => "test", getEntries: () => [] },
  });
  await Bun.sleep(0);
  return { find, streamSimple };
}

test("Frank titles stay on the active model even if generation fails", async () => {
  for (const field of ["provider", "id", "name"]) {
    const model = { provider: "internal", id: "qwen4", name: "Qwen", [field]: "FrAnKAI" };
    const { find, streamSimple } = await requestTitle(model);
    expect(find).not.toHaveBeenCalled();
    expect(streamSimple).toHaveBeenCalledTimes(1);
    expect(streamSimple.mock.calls[0][0]).toBe(model);
  }
});

test("an unknown active model never sends input to OpenCode Go", async () => {
  const { find, streamSimple } = await requestTitle(undefined);
  expect(find).not.toHaveBeenCalled();
  expect(streamSimple).not.toHaveBeenCalled();
});

test("other sessions still use DeepSeek for titles", async () => {
  const { streamSimple } = await requestTitle({ provider: "fumo", id: "codex", name: "Codex" });
  expect(streamSimple.mock.calls[0][0]).toEqual({ provider: "opencode-go", id: "deepseek-v4.1-flash" });
});
