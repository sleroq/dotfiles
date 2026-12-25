import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { mkdir, open, readdir, readFile, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { safeDraft, sampleText, type Sample } from "./prediction";

export const ambientPrompt = readFileSync(new URL("./ambient.md", import.meta.url), "utf8").trim();
const lifetime = 60 * 60 * 1000;

type Project = Pick<ExtensionContext, "cwd" | "isProjectTrusted"> & {
  model: Pick<NonNullable<ExtensionContext["model"]>, "provider" | "id" | "baseUrl"> | undefined;
  sessionManager: Pick<ExtensionContext["sessionManager"], "getSessionDir" | "getSessionFile" | "getSessionId">;
};

function drafts(value: string[]): string[] {
  const unique = new Set<string>();
  for (const item of value) {
    if (typeof item !== "string") continue;
    const draft = safeDraft(item);
    if (draft) unique.add(draft);
    if (unique.size === 3) break;
  }
  return [...unique];
}

// Read only a bounded prefix of recent sessions, not Pi's full transcript search index.
async function sessionTitle(path: string, ctx: Project) {
  const file = await open(path, "r");
  try {
    const { buffer, bytesRead } = await file.read(Buffer.alloc(65536));
    const lines = buffer.toString("utf8", 0, bytesRead).split("\n");
    const header = JSON.parse(lines[0]);
    if (header.type !== "session" || header.cwd !== ctx.cwd || header.id === ctx.sessionManager.getSessionId()) return;
    let matched = false;
    for (const line of lines.slice(1, -1)) {
      const entry = JSON.parse(line);
      if (entry.type === "model_change") {
        if (entry.provider !== ctx.model?.provider || entry.modelId !== ctx.model?.id) return;
        matched = true;
      }
      if (matched && entry.type === "session_info" && typeof entry.name === "string") return entry.name.slice(0, 120);
    }
  } finally {
    await file.close();
  }
}

async function recentTitles(ctx: Project) {
  const dir = ctx.sessionManager.getSessionDir();
  const entries = await readdir(dir, { withFileTypes: true });
  const recent = entries.filter(entry => entry.isFile() && entry.name.endsWith(".jsonl"))
    .map(entry => entry.name).sort().slice(-10).reverse();
  const titles = await Promise.all(recent.map(name => sessionTitle(join(dir, name), ctx).catch(() => undefined)));
  return titles.filter(Boolean).slice(0, 5);
}

async function projectActivity(pi: Pick<ExtensionAPI, "exec">, ctx: Project, signal: AbortSignal) {
  async function run(command: string, args: string[], cwd = ctx.cwd) {
    const result = await pi.exec(command, args, { cwd, timeout: 2000, signal, maxBuffer: 128 * 1024 });
    return result.code === 0 && !result.truncated ? result.stdout.trimEnd() : "";
  }
  const root = await run("git", ["rev-parse", "--show-toplevel"]);
  if (!root || signal.aborted) return;

  async function readyIssues() {
    if (!existsSync(join(root, ".beans"))) return [];
    const raw = await run("beans", ["list", "--ready", "--sort", "updated", "--json"], root);
    const issues = JSON.parse(raw);
    return issues.slice(0, 6).map(({ id, title }: { id: string; title: string }) => ({ id, title: title.slice(0, 160) }));
  }

  const [status, commits, sessions, issues] = await Promise.all([
    run("git", ["--no-optional-locks", "status", "--porcelain=v1", "--branch"]),
    run("git", ["log", "-6", "--since=30 days ago", "--format=%h %s"]),
    recentTitles(ctx).catch(() => []),
    readyIssues().catch(() => []),
  ]);
  if (!status.includes("\n") && !commits && !sessions.length && !issues.length) return;
  return JSON.stringify({ status: status.slice(0, 1600), commits: commits.slice(0, 1000), sessions, issues });
}

function digest(value: string) {
  return createHash("sha256").update(value).digest("hex");
}

export async function ambientSuggestions(pi: Pick<ExtensionAPI, "exec">, ctx: Project, signal: AbortSignal,
  sample: (activity: string) => Promise<Sample | undefined>, refresh: boolean) {
  const model = ctx.model;
  if (!model || !ctx.isProjectTrusted() || !ctx.sessionManager.getSessionFile()) return [];
  const activity = await projectActivity(pi, ctx, signal);
  if (!activity || signal.aborted) return [];

  const dir = join(process.env.XDG_CACHE_HOME || join(homedir(), ".cache"), "pi", "ambient");
  const key = digest(JSON.stringify([ctx.cwd, model.provider, model.id, model.baseUrl]));
  const path = join(dir, key + ".json");
  const fingerprint = digest(ambientPrompt + activity);
  if (!refresh) {
    const cached = await readFile(path, "utf8").then(data => JSON.parse(data)).catch(() => undefined);
    if (cached?.fingerprint === fingerprint && cached.expires > Date.now() && Array.isArray(cached.suggestions)) {
      return drafts(cached.suggestions);
    }
  }

  if (signal.aborted) return [];
  const reply = await sample(activity);
  if (!reply || signal.aborted) return [];
  const text = sampleText(reply);
  if (!text) return [];
  let result: unknown;
  try {
    result = JSON.parse(text);
  } catch {
    return [];
  }
  if (!result || typeof result !== "object" || !("suggestions" in result) || !Array.isArray(result.suggestions)) return [];
  const suggestions = drafts(result.suggestions);
  const cache = JSON.stringify({ fingerprint, expires: Date.now() + lifetime, suggestions });
  await mkdir(dir, { recursive: true, mode: 0o700 }).then(() => writeFile(path, cache, { mode: 0o600 })).catch(() => {});
  return suggestions;
}
