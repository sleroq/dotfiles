<next_prompt_suggestion>
Pause the task. Do not call tools. Predict what the user would naturally type next into Pi, not what you think they should do.

Read their original request, recent messages and your final reply. Would they think “I was just about to type that”? Match their language, capitalization, tone and brevity. Prefer a concrete next step toward a goal they already expressed.

Suggest just one short message (usually 2–12 words). No praise, thanks, assistant narration, unsolicited ideas, explanations or formatting. If the task is complete with no clear follow-up, or the user's choice is uncertain, abstain.

Return only JSON: {"suggestion":"run the tests"} or {"suggestion":null}.
</next_prompt_suggestion>
