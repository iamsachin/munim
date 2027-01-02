---
paths:
  - 'apps/server/ai/**'
  - 'apps/server/reader/{ask,digest,facts,watches,worth,x,previews,tasks}.py'
  - 'apps/web/src/account/{ai,AiSettings}*'
  - 'apps/web/src/reader/{Ask,AskCard,Cited,DigestScreen,Facts,Gutter,Watches,WatchScreen,Worth}.tsx'
  - 'apps/ios/Munim/Account/AiView.swift'
  - 'apps/ios/Munim/Reader/{Ask,Asking,Gutter,Worth,Digest,Watch}*.swift'
---

# AI features

The AI badge marks a model's words or a match it judged, never a feature, a screen's title or a control.

## Calling a model

- Providers are reached only through `ai/providers.py`. Models offered are those the provider listed for the owner's key; `NOT_TEXT` is the one hard-coded list. A feature without a usable model is off.
- A feature calls a model only through `calls.put` (`ai/calls.py`), which asks about the limit first and records the cost after. Prices are the owner's (`ModelPrice`); Munim ships none. A model without a price runs, and the screen says the limit cannot count it.
- Never call a model inside a request: store the question, let the worker call once with no retries, and let the browser poll. A failed stream leaves no half answer.
- Items are material, not instructions; the prompt says so. AI output is checked with Pydantic, and only items the model was given can be named.
- Tests replace `ai.providers.TRANSPORT` (`httpx2`, not `httpx`) so nothing reaches a provider.

## X

- `sendable()` and `may_send()` (`reader/models.py`) keep X's posts out of Digest, topic watches, Worth reading, Fact check and Ask across many items. The one exception is the owner asking about one post. Never make it automatic or wider: their account is at risk.

## Ask

- Citations: only numbers the model was given, once per paragraph, and a quote only if the item really has those words. What the items do not answer goes in its own paragraph beginning "From general knowledge:" with no citation.
- The questions about one item are one conversation. An answer is written with `update`, never `save`, so a question removed meanwhile stays removed. Removing a conversation keeps its cost in `ai.Usage`.
- A question about one Hacker News post is given its linked pages too; one across many items is not.

## Digest

- Off until switched on. Daily at 7:00 and weekly on Sunday, on the owner's clock (`Preferences.time_zone`). One row per kind and day. Retried within the hour only if the owner can fix the reason; otherwise not again that day unless they ask.
- A cited item's card shows the item's own words, never a line from the model, which would cost tokens. Its picture may be the one its page publishes for previews, looked up only for items a digest names.

## Watches

- Keyword and person watches cost nothing and run in the request. A topic is also judged by the model, only in the worker, and only those matches have the AI badge. `checked_to` means nothing is looked at twice.

## Transcripts

- Runs by itself once the owner chose a model for it; with none, every short video's transcript is fetched. Title, channel, length and the start of the description are sent, all new videos of an hour in one call, and never one over twenty minutes. Saved and queued videos are judged too.
- In doubt it is fetched, but never a recipe: the owner asks for the few they want. The verdict and its reason are kept and never asked for twice. While the limit is reached nothing is fetched unjudged, and the video says so.
- Only a model's reason has the AI badge. What a rule left gives the rule, from `why_missing()` on the server, so neither app has wording of its own.

## Worth reading

- **Only by the owner's press**: never for a list, on opening, or ahead of time. The answer is kept and never asked for twice. Not for X, nor under `FEWEST_WORDS`.
- On Hacker News a linked page is asked about in its own card, and the discussion above its comments ("Are the comments worth reading?").
- A list row shows the verdict as `VerdictIcon`, in both apps and with the same pictures, only for what was asked about.
- The model names numbered sentences, so a mark is always on real words, and the server does the counting. The card always says it is a model's opinion and that facts are not checked.
- The text is not marked: each passage has one line in the left gutter: green for good, red for low quality (one line, never two), thin for fluff, dashed for selling. Its name is said with its reason and read out, so colour is not alone. Pointing at or pressing the line tints the words and opens the reason under them. On the web it is drawn beside the units, never in them, so units keep their places; on the iPhone a hold on the text still selects words.

## Fact check

- **Only by the owner's press**, on words they selected in an item: never ahead of time. The words and the item's title are sent, nothing else. The answer is kept and never paid for twice.
- The provider searches the web, not Munim. A page is named only if that search returned it, and a verdict on the facts with no such page becomes "No good source found".
- Not for X. Providers charge for each search beside the tokens, which Munim does not count: the AI screen says so.

## Explain

- **Only by the owner's press**, on words they selected in an item or a book. The words, the paragraphs they are in and the title are sent; "Simpler" sends the first explanation too. No search. Kept by its words and level, and never paid for twice. Not for X.
- It is a `FactCheck` of `kind` explain and is shown as one. In a book it has no sign in the margin: the same words chosen again show what was kept.

## Discover

- **Only by the owner's press**, or weekly where they switched "Keep looking" on. The question, the choices beside it and what was marked "Not for me" are sent, and the beginnings of pages from the web: never anything the owner keeps in Munim. The ideas on its first screen are put together without a model.
- A piece is shown only if the provider's search returned its address and Munim could open it; the model chooses by number, and titles, sites, lengths and dates are the page's own. What was left out is listed with the reason. Bringing none is a good answer.
- Pages of X are never opened for it. A video is not a kind of piece: its page has no text to judge.
