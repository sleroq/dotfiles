import { expect, mock, test } from "bun:test";
import sessionTitle from "./index";

const codex = { provider: "fumo", id: "codex", name: "Codex" };

function session(model, ...answers) {
  const handlers = new Map();
  const entries = [];
  function append(entry) {
    entries.push({ id: String(entries.length), parentId: entries.at(-1)?.id ?? null, ...entry });
  }

  const find = mock((provider, id) => ({ provider, id }));
  const streamSimple = mock(() => ({
    async result() {
      const answer = await answers.shift();
      if (!answer) return { stopReason: "error" };
      return { stopReason: "stop", content: [{ type: "text", text: answer }] };
    },
  }));
  const ctx = {
    mode: "tui",
    model,
    modelRegistry: { find, streamSimple },
    sessionManager: {
      getSessionFile: () => "test.jsonl",
      getSessionId: () => "test",
      getEntries: () => entries,
      getBranch: () => entries,
    },
  };

  const rename = mock(name => {
    append({ type: "session_info", name });
    handlers.get("session_info_changed")({ name }, ctx);
  });
  function load() {
    sessionTitle({
      on: (event, handler) => handlers.set(event, handler),
      getSessionName: () => entries.findLast(entry => entry.type === "session_info")?.name,
      setSessionName: rename,
      appendUsage: usage => append({ type: "usage", ...usage }),
      appendEntry: (customType, data) => append({ type: "custom", customType, data }),
    });
    handlers.get("session_start")({}, ctx);
  }
  load();

  async function send(...messages) {
    for (const text of messages) {
      handlers.get("input")({ source: "interactive", text }, ctx);
      append({ type: "message", message: { role: "user", content: text } });
      await Bun.sleep(0);
    }
  }

  function select(model) {
    ctx.model = model;
    handlers.get("model_select")({ model }, ctx);
  }
  return { find, streamSimple, rename, load, send, entries, select };
}

test("Frank titles stay on the active model even if generation fails", async () => {
  for (const field of ["provider", "id", "name"]) {
    const model = { provider: "internal", id: "qwen4", name: "Qwen", [field]: "FrAnKAI" };
    const { find, streamSimple, send } = session(model);
    await send("Fix parser crash");
    expect(find).not.toHaveBeenCalled();
    expect(streamSimple).toHaveBeenCalledTimes(1);
    expect(streamSimple.mock.calls[0][0]).toBe(model);
  }
});

test("a private title and its requests never go to DeepSeek after switching models", async () => {
  const frank = { provider: "frank", id: "qwen", name: "Qwen" };
  const { send, select, find, streamSimple } = session(frank, "Fix parser crash", "KEEP");
  await send("Fix parser crash", "test", "review", "adjust", "commit");
  expect(streamSimple.mock.calls.map(([model]) => model)).toEqual([frank, frank]);
  select(codex);
  await send("a", "b", "c", "d", "e");
  expect(find).not.toHaveBeenCalled();
  expect(streamSimple).toHaveBeenCalledTimes(2);
});

test("an unknown active model never sends input to OpenCode Go", async () => {
  const { find, streamSimple, send } = session(undefined);
  await send("Fix parser crash");
  expect(find).not.toHaveBeenCalled();
  expect(streamSimple).not.toHaveBeenCalled();
});

test("DeepSeek reviews each five-message window and only an explicit pivot changes the title", async () => {
  const { send, rename, streamSimple, entries } = session(codex,
    "Fix parser crash", "KEEP", "RENAME: Configure build cache", "Another title suggestion");
  await send("Fix parser crash", "reproduce", "fix", "test");
  expect(streamSimple).toHaveBeenCalledTimes(1);
  expect(streamSimple.mock.calls[0][0]).toEqual({ provider: "opencode-go", id: "deepseek-v4.1-flash" });
  await send("commit");
  expect(streamSimple).toHaveBeenCalledTimes(2);
  expect(rename.mock.calls).toEqual([["Fix parser crash"]]);

  const pivot = ["Now speed up builds", "profile", "try caching", "set up cache", "verify"];
  await send(...pivot);
  expect(JSON.parse(streamSimple.mock.calls[2][1].messages[1].content)).toEqual({ title: "Fix parser crash", requests: pivot });
  expect(rename.mock.calls).toEqual([["Fix parser crash"], ["Configure build cache"]]);
  await send("measure", "again", "adjust", "test", "commit");
  expect(streamSimple).toHaveBeenCalledTimes(4);
  expect(rename).toHaveBeenCalledTimes(2);
  expect(entries.filter(entry => entry.kind === "session-title")).toHaveLength(4);
});

test("reload restores the review cadence, and manual naming wins even during a review", async () => {
  let finish;
  const pending = new Promise(resolve => { finish = resolve; });
  const { send, rename, load, streamSimple } = session(codex, "Fix parser crash", pending);
  await send("Fix parser crash", "test", "now configure CI", "use runners");
  load();
  await send("enable CI");
  expect(streamSimple).toHaveBeenCalledTimes(2);
  rename("My project");
  expect(streamSimple.mock.calls[1][2].signal.aborted).toBe(true);
  finish("RENAME: Configure CI runners");
  await Bun.sleep(0);
  load();
  await send("a", "b", "c", "d", "e");
  expect(streamSimple).toHaveBeenCalledTimes(2);
  expect(rename.mock.calls).toEqual([["Fix parser crash"], ["My project"]]);
});
