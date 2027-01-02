---
paths:
  - 'apps/server/reader/**'
  - 'apps/server/tests/**'
  - 'apps/web/src/account/Connections.tsx'
  - 'apps/web/src/account/Newsletters.tsx'
---

# Sources and fetching

## Fetching

- Anything fetched because of an address goes through `download()` in `reader/feeds.py` or its checks: http(s) only, private networks refused at every redirect, size capped, one deadline for the whole fetch. `MUNIM_ALLOW_PRIVATE_FEEDS=1` is the only way round.
- A fetch on the owner's behalf leaves a line in the activity log (`activity.noted()`), kept thirty days. Pictures, link titles, linked pages and preview pictures are not logged. AI calls are listed from `ai.Usage`, not written again.
- A source has a `Connection` row and is off until switched on, which queues its first fetch. Its sign-in is sealed: `secrets_of()`, `keep()`. The OAuth `state` is used once.
- **Check now** queues a source's own task at most once in five minutes. X is not offered, since it charges.

## Blocks

- All outside content becomes blocks (`reader/blocks.py`). Nothing a source sends is rendered as HTML; an email's own layout is never drawn. No new block or mark without a converter test, and a new kind must say how many units it is (`unitCount`).
- A table is kept only if it is a table of words; any other lays a page out and is read as text.
- At most `MAX_IMAGES` pictures a text, and `MAX_KEPT_BYTES` kept in advance. Replies carry no pictures.
- Code colouring (`reader/code.py`, Pygments, open) is worked out when an item is sent, not stored. An unsure language gets no colour. A new language is a line in `_SIGNS` and a sample in `tests/test_code.py`.

## Images

- The browser never asks a publisher for anything. Pictures, icons and previews come through Munim's endpoints, which serve only what an item, feed or held page really has, so they cannot be used to fetch any address. Icons are never SVG.
- The one exception is a video's embedded player (YouTube's no-cookie address), loaded only when Play is pressed.
- Preview pictures (`previews.py`) are looked for once a page, only for items a digest names and those Today can offer, at most `MOST_NEW` a source. Never for X, nor for Today for a newsletter: its page's address can tell the sender it was opened.
- Saving an item fetches all its pictures. `images.sweep` removes pictures no item names: a new place that keeps one under `images/` needs an item naming it or a folder of its own.

## Hacker News

- Y Combinator's own API for the front page, HN Search (Algolia) for a discussion in one request.
- When a post is opened, up to five pages its own text links to are kept without pictures (`links.pages_of`). Never for an unopened post, a link in a reply, a link inside a page, or another source.

## YouTube

- 10,000 units a day, one per call. A channel's uploads are read only when its video count changed. Keep new calls inside that.
- Shorts are left out: three minutes or less and square or vertical (`is_short`). Unknown shape is kept. No chapters.
- Transcripts (`reader/transcripts.py`) use `youtube-transcript-api`, which is undocumented and against YouTube's terms for programs; the owner accepted that. Nothing of their Google sign-in is sent. **Never ask oftener than now**: automatic only for videos up to twenty minutes and fourteen days old (or saved or queued), tried at two hours and once more at two days, ten a run, and nothing for a day after a refusal. The owner's own press is always tried. With a model chosen for Transcripts, each of those is judged once, before YouTube is asked (`ai.md`); a video with no transcript always says why.
- Only English and Hindi captions, never translated.

## X

- **Every post returned costs the owner money.** One search a day per keyword or person watch that is on for X, ten posts at most. A keyword search is filtered in the query (`WORTH_READING`: fifty likes, English, no replies, not promoted). Never add a call that returns posts outside that, nor fetch replies or quoted posts.

## Saved pages

- Only the address the owner gives is fetched, with trafilatura for cleaning (open) but never its downloader. No link followed, no paywall passed, no headless browser. A page already saved is not fetched again, so highlights keep their place.
- Too little text (`FEWEST`) is refused with the reason and nothing stored. Its date comes only from where the page states it, never guessed.
- A preview is held on disk for a day so that saving it asks the site for nothing more.
- Only saved pages and emails can be removed by the owner.

## Newsletters

- Resend's receiving API, `MUNIM_RESEND_KEY` and `MUNIM_NEWSLETTER_ADDRESS`; mail to any other name is ignored. Stored oldest first, moving the cursor after each.
- Named by its From line, not by its sender: one address sends several. A blocked sender's email is never retrieved.
- Pictures are fetched on arrival so the sender does not learn when it was read; tracking pixels are dropped. trafilatura's article extraction does not work on email.
- One-click unsubscribe is kept only if DKIM passed, and is posted without following redirects.

## Suggestions

- Finding feeds is under Discover (Sites to follow), not on the RSS screen, which only adds by address.
- Suggested sites are counted from saved pages alone and ask nobody anything. Topic search asks Feedly's directory once per press, keeps nothing, and fetches nothing from a site until Follow. Hacker News search was tried and gave poor sites; Substack has no official search.
- `EVERYONES` (places everything is posted to) are never suggested.

## Removal after a year

- `reader/old.py` removes items the owner never touched, a year after `Item.added_at`. **A new way to mark an item, or a new thing that points at one, must be added to what `old.remove()` spares.**
