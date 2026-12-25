import { clampThinkingLevel, type Message } from "@earendil-works/pi-ai";
import {
  convertToLlm,
  CustomEditor,
  type ContextWithSystemEvent,
  type ExtensionAPI,
  type ExtensionContext,
} from "@earendil-works/pi-coding-agent";
import { visibleWidth, wrapTextWithAnsi } from "@earendil-works/pi-tui";
import { prompt, suggestionFrom } from "./prediction";

export default function composerPredictions(pi: ExtensionAPI) {
  let enabled = true;
  let request: ContextWithSystemEvent["messages"] | undefined;
  let pending: AbortController | undefined;
  let suggestion: string | undefined;
  let editor: CustomEditor | undefined;
  let redraw: (() => void) | undefined;

  function dismiss() {
    pending?.abort();
    pending = undefined;
    if (!suggestion) return;
    suggestion = undefined;
    redraw?.();
  }

  function reset() {
    request = undefined;
    dismiss();
  }

  pi.on("session_start", (_event, ctx) => {
    if (ctx.mode !== "tui" || ctx.ui.getEditorComponent()) return;
    ctx.ui.setEditorComponent((tui, theme, keys) => {
      redraw = () => tui.requestRender();
      class PredictionEditor extends CustomEditor {
        override render(width: number) {
          const lines = super.render(width);
          if (!suggestion || !this.focused || this.getText() || this.isShowingAutocomplete()) return lines;

          // Keep Pi's cursor markers and padding, without putting ghost text in the draft.
          const cursor = lines[1].trimEnd();
          const indent = visibleWidth(cursor);
          const space = width - indent - this.getPaddingX();
          if (space < 2) return lines;
          const ghost = wrapTextWithAnsi(suggestion, space).map((part, i) =>
            (i === 0 ? cursor : " ".repeat(indent)) + ctx.ui.theme.fg("dim", part));
          return [lines[0], ...ghost, ...lines.slice(2)];
        }

        override handleInput(data: string) {
          const draft = suggestion;
          dismiss();
          if (draft && !this.getText() && !this.isShowingAutocomplete()) {
            if (keys.matches(data, "tui.input.tab")) return this.insertTextAtCursor(draft);
            if (keys.matches(data, "app.interrupt")) return;
          }
          super.handleInput(data);
        }

        override setText(text: string) {
          if (text) dismiss();
          super.setText(text);
        }
      }
      editor = new PredictionEditor(tui, theme, keys, { embedWorkingStatus: true });
      return editor;
    });
  });

  function ready(ctx: ExtensionContext) {
    return enabled && editor?.focused && !editor.getText() && !editor.isShowingAutocomplete()
      && ctx.isIdle() && !ctx.hasPendingMessages();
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

    const leaf = ctx.sessionManager.getLeafId();
    const effort = clampThinkingLevel(model, "minimal");
    pending = new AbortController();
    const signal = AbortSignal.any([pending.signal, AbortSignal.timeout(15000)]);
    messages.push({ role: "user", content: prompt, timestamp: Date.now() });

    // Keep tool declarations in the cache prefix, but never run an agent/tool loop.
    const reply = await ctx.modelRegistry.streamSimple(model, { messages }, {
      sessionId: ctx.sessionManager.getSessionId(),
      reasoning: effort === "off" ? undefined : effort,
      maxTokens: 1024,
      maxRetries: 0,
      signal,
    }).result();
    if (signal.aborted) return;
    pending = undefined;
    if (!ready(ctx) || ctx.sessionManager.getLeafId() !== leaf || reply.stopReason === "error") return;
    pi.appendUsage({ kind: "prediction", provider: reply.provider, model: reply.model, usage: reply.usage });
    suggestion = suggestionFrom(reply);
    if (suggestion) redraw?.();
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
  pi.on("model_select", reset);
  pi.on("session_tree", reset);
  pi.on("session_compact", reset);
  pi.on("session_shutdown", () => {
    reset();
    editor = undefined;
    redraw = undefined;
  });

  pi.registerCommand("predictions", {
    description: "Toggle next-message suggestions for this session",
    handler: async (_args, ctx) => {
      enabled = !enabled;
      reset();
      ctx.ui.notify("Composer predictions " + (enabled ? "on" : "off"), "info");
    },
  });
}
