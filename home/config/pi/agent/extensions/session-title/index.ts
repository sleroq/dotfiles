import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import config from "./config.json" with { type: "json" };

const instruction = "Name this coding session from the user's request. Return only a specific 3–7 word title in the user's language. No quotes, markdown, or trailing punctuation. Do not answer the request.";

export default function sessionTitle(pi: ExtensionAPI) {
  let pending: AbortController | undefined;

  function cancel() {
    pending?.abort();
    pending = undefined;
  }

  async function generate(ctx: ExtensionContext, text: string, signal: AbortSignal) {
    const active = ctx.model;
    if (!active) return;

    // Private sessions must never fall back to another provider, even if naming fails.
    const identity = [active.provider, active.id, active.name].join("/").toLowerCase();
    const sameModel = config.sameModelKeywords.some(keyword => identity.includes(keyword.toLowerCase()));
    const model = sameModel ? active : ctx.modelRegistry.find("opencode-go", "deepseek-v4.1-flash");
    if (!model) return;

    const timestamp = Date.now();
    const reply = await ctx.modelRegistry.streamSimple(model, {
      messages: [
        { role: "system", content: instruction, timestamp },
        { role: "user", content: text.slice(0, 2000), timestamp },
      ],
    }, {
      sessionId: ctx.sessionManager.getSessionId(),
      reasoning: "low",
      maxTokens: 512,
      maxRetries: 0,
      signal,
    }).result();
    if (signal.aborted || pi.getSessionName() || reply.stopReason !== "stop") return;

    pi.appendUsage({ kind: "session-title", provider: reply.provider, model: reply.model, usage: reply.usage });
    const title = reply.content.filter(part => part.type === "text").map(part => part.text).join("").trim();
    if (title && title.length <= 100 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(title)) pi.setSessionName(title);
  }

  // Use raw input, before Pi expands templates or adds repository context.
  pi.on("input", (event, ctx) => {
    if (ctx.mode !== "tui" || event.source !== "interactive" || event.streamingBehavior) return;
    if (pending || pi.getSessionName() || !ctx.sessionManager.getSessionFile()) return;
    if (ctx.sessionManager.getEntries().some(entry => entry.type === "message" && entry.message.role === "user")) return;
    const text = event.text.trim();
    if (!text || text.startsWith("!")) return;

    pending = new AbortController();
    const signal = AbortSignal.any([pending.signal, AbortSignal.timeout(15000)]);
    void generate(ctx, text, signal).catch(() => { /* Keep Pi's first-message fallback. */ });
  });

  pi.on("session_info_changed", cancel);
  pi.on("session_shutdown", cancel);
}
