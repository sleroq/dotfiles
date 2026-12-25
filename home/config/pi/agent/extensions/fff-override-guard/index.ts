import type { ExtensionAPI, SessionEntry } from "@earendil-works/pi-coding-agent";

type GuardAPI = Pick<ExtensionAPI, "on" | "getActiveTools" | "getAllTools" | "setActiveTools">;
const aliases = new Set(["ffgrep", "fffind"]);

// /fff-mode saves the selection before a reload applies the name change.
function savedMode(entries: SessionEntry[]) {
  for (let i = entries.length - 1; i >= 0; i--) {
    const entry = entries[i];
    if (entry.type !== "custom" || entry.customType !== "fff-mode") continue;
    const data = entry.data;
    if (!data || typeof data !== "object" || !("mode" in data)) continue;
    const mode = data.mode;
    if (mode === "override" || mode === "tools-only" || mode === "tools-and-ui") return mode;
  }
}

export default function fffOverrideGuard(pi: GuardAPI) {
  // Tree restore activates unmentioned extension tools without rerunning session_start.
  pi.on("session_tree", (_event, ctx) => {
    const active = pi.getActiveTools();
    if (!active.includes("grep") || !active.includes("find") || !active.some(name => aliases.has(name))) return;

    // getFlag is extension-local. Check the actual outcome of --fff-mode,
    // PI_FFF_MODE and scan opt-outs: only override registers both pairs together.
    const sources = new Map(pi.getAllTools().map(tool => [tool.name, tool.sourceInfo.path]));
    const fff = sources.get("ffgrep");
    if (!fff || ["fffind", "grep", "find"].some(name => sources.get(name) !== fff)) return;

    const mode = savedMode(ctx.sessionManager.getEntries());
    if (mode && mode !== "override") return;
    for (const entry of ctx.sessionManager.getBranch()) {
      if (entry.type !== "message" || entry.message.role !== "system") continue;
      if (entry.message.toolsAdded?.some(tool => aliases.has(tool.name))) return;
    }
    pi.setActiveTools(active.filter(name => !aliases.has(name)));
  });
}
