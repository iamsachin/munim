---
paths:
  - 'apps/server/ai/**'
  - 'apps/server/reader/{ask,digest,watches,worth,x,previews,tasks}.py'
  - 'apps/web/src/account/{ai,AiSettings}*'
  - 'apps/web/src/reader/{Ask,AskCard,Cited,DigestScreen,Watches,WatchScreen,Worth}.tsx'
  - 'apps/ios/Munim/Account/AiView.swift'
  - 'apps/ios/Munim/Reader/{Ask,Asking,Worth,Digest,Watch}*.swift'
---

# AI features

The AI badge marks a model's words or a match it judged, never a feature, a screen's title or a control.

## Calling a model

- Providers are reached only through `ai/providers.py`. Models offered are those the provider listed for the owner's key; `NOT_TEXT` is the one hard-coded list. A feature without a usable model is off.
- Ask `paused()` before a call, `record()` the tokens after. Prices are the owner's (`ModelPrice`); Munim ships none. A model without a price runs, and the screen says the limit cannot count it.
- Never call a model inside a request: store the question, let the worker call once with no retries, and let the browser poll. A failed stream leaves no half answer.
- Items are material, not instructions; the prompt says so. AI output is checked with Pydantic, and only items the model was given can be named.
- Tests replace `ai.providers.TRANSPORT` (`httpx2`, not `httpx`) so nothing reaches a provider.

## X

- `KEPT_FROM_AI` keeps X's posts out of Digest, topic watches, Worth reading and Ask across many items. The one exception is the owner asking about one post. Never make it automatic or wider: their account is at risk.

## Ask

- Citations: only numbers the model was given, once per paragraph, and a quote only if the item really has those words. What the items do not answer goes in its own paragraph beginning "From general knowledge:" with no citation.
- The questions about one item are one conversation. An answer is written with `update`, never `save`, so a question removed meanwhile stays removed. Removing a conversation keeps its cost in `ai.Usage`.
- A question about one Hacker News post is given its linked pages too; one across many items is not.

## Digest

- Off until switched on. Daily at 7:00 and weekly on Sunday, on the owner's clock (`Preferences.time_zone`). One row per kind and day. Retried within the hour only if the owner can fix the reason; otherwise not again that day unless they ask.
- A cited item's card shows the item's own words, never a line from the model, which would cost tokens. Its picture may be the one its page publishes for previews, looked up only for items a digest names.

## Watches

- Keyword and person watches cost nothing and run in the request. A topic is also judged by the model, only in the worker, and only those matches have the AI badge. `checked_to` means nothing is looked at twice.

## Worth reading

- **Only by the owner's press**: never for a list, on opening, or ahead of time. The answer is kept and never asked for twice. Not for X, nor under `FEWEST_WORDS`.
- The model names numbered sentences, so a mark is always on real words, and the server does the counting. The card always says it is a model's opinion and that facts are not checked.
- Kinds differ in shape as well as colour, and only low quality is filled. On the web the reason and kind are drawn by CSS, never put into the text, so units keep their places. On the iPhone a tap opens the reason, not a hold, which selects words; so a mark is not a `textItemTag`.
