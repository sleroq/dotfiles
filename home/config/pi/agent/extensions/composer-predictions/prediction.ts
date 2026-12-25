import { readFileSync } from "node:fs";
import type { AssistantMessage } from "@earendil-works/pi-ai";

export const prompt = readFileSync(new URL("./prompt.md", import.meta.url), "utf8").trim();

export function suggestionFrom(reply: Pick<AssistantMessage, "stopReason" | "content">): string | undefined {
  if (reply.stopReason !== "stop" || reply.content.some(part => part.type === "toolCall")) return;

  const text = reply.content.filter(part => part.type === "text").map(part => part.text).join("");
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    return;
  }
  if (!value || typeof value !== "object" || !("suggestion" in value)) return;
  const { suggestion } = value;
  if (typeof suggestion !== "string" || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(suggestion)) return;

  // Never offer a Pi command or shell invocation as an editable follow-up.
  const draft = suggestion.trim();
  if (!draft || draft.length > 120 || /^[!/]/.test(draft)) return;
  return draft;
}
