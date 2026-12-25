import { expect, test } from "bun:test";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ambientSuggestions } from "./ambient";
import type { Sample } from "./prediction";

test("startup drafts use only matching session titles and cache by model and project activity", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ambient-"));
  const previous = process.env.XDG_CACHE_HOME;
  process.env.XDG_CACHE_HOME = dir;
  try {
    await mkdir(join(dir, ".beans"));
    for (const provider of ["FrankAI", "other"]) {
      const entries = [
        { type: "session", cwd: dir, id: provider },
        { type: "model_change", provider, modelId: "chat" },
        { type: "message", message: { role: "user", content: "private prompt" } },
        { type: "session_info", name: provider + " topic" },
      ];
      await writeFile(join(dir, provider + ".jsonl"), entries.map(entry => JSON.stringify(entry)).join("\n") + "\n");
    }

    let status = "## main\n M parser.ts";
    const pi = {
      async exec(command: string, args: string[]) {
        const ok = { code: 0, stderr: "", killed: false, truncated: false };
        if (command === "beans") return { ...ok, stdout: '[{"id":"p-1","title":"Fix CSV","body":"private body"}]' };
        if (args.includes("rev-parse")) return { ...ok, stdout: dir };
        return { ...ok, stdout: args.includes("status") ? status : "abc123 Export CSV" };
      },
    };
    const model = { provider: "FrankAI", id: "chat", baseUrl: "https://example.test" };
    const ctx = {
      cwd: dir, model, isProjectTrusted: () => true,
      sessionManager: { getSessionDir: () => dir, getSessionId: () => "now", getSessionFile: () => "now.jsonl" },
    };

    const inputs: string[] = [];
    async function sample(activity: string): Promise<Sample> {
      inputs.push(activity);
      const suggestions = ["/quit", "!ls", "Review parser.ts", "Review parser.ts", "Test CSV export"];
      return { stopReason: "stop", content: [{ type: "text", text: JSON.stringify({ suggestions }) }] };
    }
    function suggest(refresh = false) {
      return ambientSuggestions(pi, ctx, new AbortController().signal, sample, refresh);
    }

    expect(await suggest()).toEqual(["Review parser.ts", "Test CSV export"]);
    expect(await suggest()).toEqual(["Review parser.ts", "Test CSV export"]);
    expect(inputs).toHaveLength(1);
    expect(inputs[0]).toContain("FrankAI topic");
    expect(inputs[0]).toContain("Fix CSV");
    expect(inputs[0]).not.toMatch(/private|other topic/);

    model.provider = "other";
    await suggest();
    expect(inputs[1]).toContain("other topic");
    expect(inputs[1]).not.toContain("FrankAI topic");

    status += "\n M export.ts";
    await suggest();
    await suggest(true);
    expect(inputs).toHaveLength(4);
  } finally {
    if (previous === undefined) delete process.env.XDG_CACHE_HOME;
    else process.env.XDG_CACHE_HOME = previous;
    await rm(dir, { recursive: true, force: true });
  }
});
