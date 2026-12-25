import { clampThinkingLevel, type Message } from "@earendil-works/pi-ai";
import {
  convertToLlm,
  CustomEditor,
  type ContextWithSystemEvent,
  type ExtensionAPI,
  type ExtensionContext,
} from "@earendil-works/pi-coding-agent";
import { visibleWidth, wrapTextWithAnsi } from "@earendil-works/pi-tui";
import { setTimeout } from "node:timers/promises";
import { ambientPrompt, ambientSuggestions } from "./ambient";
import { prompt, suggestionFrom } from "./prediction";

export default function composerPredictions(pi: ExtensionAPI) {
  let enabled = true;
  let request: ContextWithSystemEvent["messages"] | undefined;
  let pending: AbortController | undefined;
  let drafts: string[] = [];
  let selected = 0;
  let ambient = false;
  let editor: CustomEditor | undefined;
  let redraw: (() => void) | undefined;

  function dismiss() {
    pending?.abort();
    pending = undefined;
    if (!drafts.length) return;
    drafts = [];
    selected = 0;
    ambient = false;
    redraw?.();
  }

  function onEdit() {
    // render() hides a completed follow-up until the draft is empty again.
    if (ambient || !drafts.length) dismiss();
  }

  function reset() {
    request = undefined;
    dismiss();
  }

  pi.on("session_start", (event, ctx) => {
    if (ctx.mode !== "tui" || ctx.ui.getEditorComponent()) return;
    ctx.ui.setEditorComponent((tui, theme, keys) => {
      redraw = () => tui.requestRender();
      class PredictionEditor extends CustomEditor {
        override render(width: number) {
          const lines = super.render(width);
          const suggestion = drafts[selected];
          if (!suggestion || !this.focused || this.getText() || this.isShowingAutocomplete()) return lines;

          // Keep Pi's cursor markers and padding, without putting ghost text in the draft.
          const cursor = lines[1].trimEnd();
          const indent = visibleWidth(cursor);
          const space = width - indent - this.getPaddingX();
          if (space < 2) return lines;
          const ghost = wrapTextWithAnsi(suggestion, space).map((part, i) =>
            (i === 0 ? cursor : " ".repeat(indent)) + ctx.ui.theme.fg("dim", part));
          if (ambient) {
            const cycle = drafts.length > 1 ? "↑↓ " + (selected + 1) + "/" + drafts.length + "  " : "";
            const hint = cycle + "Tab/→ edit  Esc dismiss";
            if (visibleWidth(hint) <= space) ghost.push(" ".repeat(indent) + ctx.ui.theme.fg("muted", hint));
          }
          return [lines[0], ...ghost, ...lines.slice(2)];
        }

        override handleInput(data: string) {
          const draft = drafts[selected];
          const visible = draft && !this.getText() && !this.isShowingAutocomplete();
          if (visible && drafts.length > 1) {
            const up = keys.matches(data, "tui.editor.cursorUp");
            if (up || keys.matches(data, "tui.editor.cursorDown")) {
              selected = (selected + (up ? -1 : 1) + drafts.length) % drafts.length;
              redraw?.();
              return;
            }
          }
          if (visible && (keys.matches(data, "tui.input.tab") || keys.matches(data, "tui.editor.cursorRight"))) {
            dismiss();
            return this.insertTextAtCursor(draft);
          }
          if (visible && keys.matches(data, "app.interrupt")) return dismiss();
          onEdit();
          super.handleInput(data);
        }

        override setText(text: string) {
          if (text) onEdit();
          super.setText(text);
        }
      }
      editor = new PredictionEditor(tui, theme, keys, { embedWorkingStatus: true });
      return editor;
    });
    if (event.reason !== "resume" && event.reason !== "fork") startAmbient(ctx);
  });

  function ready(ctx: ExtensionContext) {
    return enabled && editor?.focused && !editor.getText() && !editor.isShowingAutocomplete()
      && ctx.isIdle() && !ctx.hasPendingMessages();
  }

  async function sample(ctx: ExtensionContext, messages: Message[], signal: AbortSignal, kind: "prediction" | "ambient") {
    const model = ctx.model;
    if (!model || signal.aborted || !ready(ctx)) return;
    const leaf = ctx.sessionManager.getLeafId();
    const effort = clampThinkingLevel(model, "minimal");
    const reply = await ctx.modelRegistry.streamSimple(model, { messages }, {
      sessionId: ctx.sessionManager.getSessionId(),
      reasoning: effort === "off" ? undefined : effort,
      maxTokens: 1024,
      maxRetries: 0,
      signal,
    }).result();
    if (signal.aborted || !ready(ctx) || ctx.sessionManager.getLeafId() !== leaf || reply.stopReason === "error") return;
    pi.appendUsage({ kind, provider: reply.provider, model: reply.model, usage: reply.usage });
    return reply;
  }

  function startAmbient(ctx: ExtensionContext, refresh = false) {
    if (!enabled || !editor || ctx.sessionManager.getEntries().some(entry => entry.type === "message")) return;
    dismiss();
    pending = new AbortController();
    const signal = AbortSignal.any([pending.signal, AbortSignal.timeout(20000)]);
    async function suggest() {
      // Let Pi focus the editor and give immediate input priority over background work.
      await setTimeout(refresh ? 0 : 800, undefined, { signal });
      if (!ready(ctx)) return;
      const options = await ambientSuggestions(pi, ctx, signal, activity => sample(ctx, [
        { role: "system", content: ambientPrompt, timestamp: Date.now() },
        { role: "user", content: activity, timestamp: Date.now() },
      ], signal, "ambient"), refresh);
      if (signal.aborted || !ready(ctx) || !options.length) return;
      drafts = options;
      ambient = true;
      redraw?.();
    }
    void suggest().catch(() => { /* Startup suggestions are optional. */ });
  }

  async function predict(ctx: ExtensionContext, messages: Message[]) {
    const model = ctx.model;
    const last = messages.at(-1);
    if (!model || last?.role !== "assistant" || last.stopReason !== "stop") return;
    if (last.provider !== model.provider || last.model !== model.id) return;
    // Pi filters blocked images after context_with_system. Never replay the unfiltered data.
    if (pi.getSettings().images?.blockImages && messages.some(message =>
      (message.role === "user" || message.role === "toolResult") && Array.isArray(message.content)
      && message.content.some(part => part.type === "image"))) return;

    pending = new AbortController();
    const signal = AbortSignal.any([pending.signal, AbortSignal.timeout(15000)]);
    messages.push({ role: "user", content: prompt, timestamp: Date.now() });

    // Keep tool declarations in the cache prefix, but never run an agent/tool loop.
    const reply = await sample(ctx, messages, signal, "prediction");
    if (!reply || signal.aborted) return;
    const suggestion = suggestionFrom(reply);
    if (suggestion) {
      drafts = [suggestion];
      redraw?.();
    }
  }

  // Retain only the final request, including the actual system prompt and tool patches.
  pi.on("context_with_system", event => {
    if (enabled && editor) request = event.messages;
  });
  pi.on("agent_end", event => {
    const last = event.messages.at(-1);
    request = request && last?.role === "assistant" ? [...request, last] : undefined;
  });
  pi.on("agent_settled", (event, ctx) => {
    const snapshot = request;
    request = undefined;
    if (!snapshot || event.aborted || !ready(ctx)) return;
    void predict(ctx, convertToLlm(snapshot)).catch(() => { /* Predictions are best effort. */ });
  });

  pi.on("agent_start", reset);
  pi.on("input", reset);
  pi.on("model_select", (_event, ctx) => {
    reset();
    startAmbient(ctx);
  });
  pi.on("session_tree", reset);
  pi.on("session_compact", reset);
  pi.on("session_shutdown", () => {
    reset();
    editor = undefined;
    redraw = undefined;
  });

  pi.registerCommand("ambient", {
    description: "Refresh project suggestions in an empty session",
    handler: async (_args, ctx) => startAmbient(ctx, true),
  });

  pi.registerCommand("predictions", {
    description: "Toggle startup and next-message suggestions for this session",
    handler: async (_args, ctx) => {
      enabled = !enabled;
      reset();
      if (enabled) startAmbient(ctx);
      ctx.ui.notify("Composer predictions " + (enabled ? "on" : "off"), "info");
    },
  });
}
