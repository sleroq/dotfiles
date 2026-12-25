import { readFileSync } from "node:fs";
import type { AssistantMessage } from "@earendil-works/pi-ai";

export const prompt = readFileSync(new URL("./prompt.md", import.meta.url), "utf8").trim();

export type Sample = Pick<AssistantMessage, "stopReason" | "content">;

export function sampleText(reply: Sample): string | undefined {
  if (reply.stopReason !== "stop" || reply.content.some(part => part.type === "toolCall")) return;

  return reply.content.filter(part => part.type === "text").map(part => part.text).join("");
}

export function suggestionFrom(reply: Sample): string | undefined {
  const text = sampleText(reply);
  if (!text) return;
  try {
    const value: unknown = JSON.parse(text);
    if (value && typeof value === "object" && "suggestion" in value && typeof value.suggestion === "string") {
      return safeDraft(value.suggestion);
    }
  } catch {
    return;
  }
}

export function safeDraft(suggestion: string): string | undefined {
  if (/[\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]/u.test(suggestion)) return;

  // Never offer a Pi command or shell invocation as an editable follow-up.
  const draft = suggestion.trim();
  if (!draft || draft.length > 120 || /^[!/]/.test(draft)) return;
  return draft;
}
