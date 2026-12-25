import { expect, test } from "bun:test";
import type { ExtensionContext, ExtensionHandler, SessionTreeEvent } from "@earendil-works/pi-coding-agent";
import guard from "./index";

const original = ["read", "grep", "find", "bash"];
const restored = [...original, "ffgrep", "fffind"];
function system(...names: string[]) {
  return {
    type: "message",
    message: { role: "system", toolsAdded: names.map(name => ({ name })) },
  };
}

interface Scenario {
  active?: string[];
  override?: boolean;
  modes?: string[];
  branch?: ReturnType<typeof system>[];
}

// Model the registry after pi-fff resolves its private flag, env and cwd.
function rewind({ active = restored, override = true, modes = [], branch = [system(...original)] }: Scenario = {}) {
  const updates: string[][] = [];
  let tree!: ExtensionHandler<SessionTreeEvent, void>;
  // SAFETY: The guard only reads names and source paths from tool metadata.
  guard({
    on(event: string, handler: typeof tree) {
      if (event === "session_tree") tree = handler;
    },
    getActiveTools: () => active,
    getAllTools: () => restored.map(name => ({
      name,
      sourceInfo: { path: name.startsWith("ff") || (override && ["grep", "find"].includes(name)) ? "pi-fff" : `builtin:${name}` },
    })),
    setActiveTools(names: string[]) {
      updates.push(names);
    },
  } as Parameters<typeof guard>[0]);
  const entries = modes.map(mode => ({ type: "custom", customType: "fff-mode", data: { mode } }));
  // SAFETY: The handler ignores the event payload and only reads the two session entry lists.
  tree({ type: "session_tree" } as SessionTreeEvent, {
    sessionManager: { getBranch: () => branch, getEntries: () => [...branch, ...entries] },
  } as ExtensionContext);
  return updates;
}

test("session_tree removes only unrecorded aliases in override mode", () => {
  expect(rewind()).toEqual([original]);
  expect(rewind({ active: [...original, "fffind"], modes: ["tools-only", "override"] })).toEqual([original]);
});

test("non-override or scan opt-out leaves builtins and aliases active", () => {
  expect(rewind({ override: false })).toEqual([]);
});

test("a saved non-override mode wins even before reload", () => {
  expect(rewind({ modes: ["override", "tools-and-ui"] })).toEqual([]);
});

test("both replacement tools must be active", () => {
  for (const disabled of ["grep", "find"]) {
    expect(rewind({ active: restored.filter(name => name !== disabled) })).toEqual([]);
  }
});

test("preserves aliases declared by a branch system patch", () => {
  expect(rewind({ branch: [system(...original), system("ffgrep")] })).toEqual([]);
});

test("does not reset a clean loadout", () => {
  expect(rewind({ active: original })).toEqual([]);
});
