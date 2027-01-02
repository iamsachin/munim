# Progress

Status of the build order in `.claude/CLAUDE.md`. Updated in the same commit as the work it describes. "Approved" means the owner has seen it running and said yes.

Last updated: 2027-01-02

## Now

Milestones 0 to 4 are built and approved by the owner (3 and 4 on 2026-11-17). The owner's daily use runs on the Docker install since that day.

Everything on screen comes from the server: RSS, Hacker News and YouTube; the Stream with search that also looks in replies; saving, with pictures kept; highlights, in items and in answers; Ask, with conversations and quoted citations; Digest, daily and weekly; watches by words and by topic; the AI screen with keys, models, prices, usage and the monthly limit.

Not possible today: replies to any source. X is read for watches only. Reddit and Instagram are dropped: Reddit stopped accepting requests for API access (its answer, 2026-11-20), and Instagram has no official way to read a personal feed.

Milestone 5 has begun: a web page can be saved by its address and removed again. Newsletters by email are built, and wait for the owner's Resend key and subdomain to be tried for real. Next, in the order the owner chose on 2026-12-06: reading settings (font, size, line spacing, width; both apps), tags and filtered views, then books, built for the web, the iPhone and the iPad, and reading books and articles aloud, on the iPhone and iPad. Reading aloud on the web may follow. PDF comes later, with its own design. Since 2026-12-28 words can be explained, what is begun has a list, and Discover finds things to read on the internet. Since 2027-01-02 a model can judge which new videos need their transcript, and a video without one says why.

Milestone 6 has begun: a native iPhone app (`apps/ios`) signs in, reads the Stream and an item with its discussion, and keeps things for later. It runs on the owner's iPhone against their live server.

Milestone 7 has begun: the same app on an iPad, with the Apple Pencil: marks and notes made there show on the web and the iPhone. Drawing with a real Pencil and speaking a note wait for the owner to try them on the iPad.

## 0. Preparation

- [x] Brainstorm and decisions recorded in `.claude/CLAUDE.md`
- [x] `port-design` and `design-gap` skills
- [x] Design handoff copied to `design/handoff/`
- [x] Licence (AGPL-3.0), git repository

## 1. Design system

- [x] Workspace scaffold (pnpm, `apps/web`, strict TypeScript, ESLint, Prettier)
- [x] `pnpm check` runs types, lint, format, Vitest, Playwright visual regression, axe
- [x] Tokens in the Tailwind `@theme` block: colours, type sizes, radii, density
- [x] Fonts (IBM Plex Sans, IBM Plex Mono), self-hosted
- [x] Shared components on a gallery page: AI badge, AI card, section label, buttons (ghost, primary, accent outline), filter chip, On/Off toggle, accent swatch, nav row, table (header, row, row button), source code tag, text input, status dot, highlight mark, save dot, citation row, media thumb, section card
- [x] Accent and density switching
- [x] Themed focus ring; every control is a native, keyboard-operable element
- [x] Light theme (design gap, approved)
- [x] Visual baselines recorded: both themes at every density and every accent (macOS Chromium)
- [x] Unsaved save-dot ring lightened to 3:1 (`dim` token, owner's decision)
- [x] duhview review on request for critical pull requests (`.duhview/`, GitHub Action)
- [x] **Approved by owner**

Not built yet because only one screen uses each: ask bar, suggestion chip, chat bubble, media preview overlay. They come with their screens in milestone 2.

## 2. Screens on mock data

- [x] Typed data layer with fixtures generated from the prototype
- [x] App shell: sidebar, ask bar, routing
- [x] Today
- [x] Stream and thread pane
- [x] Media preview
- [x] Read later
- [x] Saved
- [x] Highlights (list only; highlighting by selecting text is not built)
- [x] RSS
- [x] Digest
- [x] Watches
- [x] Ask
- [x] Connections
- [x] Appearance settings (theme, accent, density), remembered in the browser
- [x] **Designed screens approved by owner**
- [x] Security and settings: Sign-in and lock, Devices, Your data (design gap, approved)
- [x] AI settings: keys, per-feature model, monthly limit, usage (design gap, approved)
- [x] On-demand summaries in place of automatic ones (approved)
- [x] First-run setup, sign-in, lock screen (design gap, approved)
- [x] Loading, error and empty states: patterns and wording (design gap, approved; wired in milestone 3)
- [x] Keyboard navigation, command palette, shortcut help (design gap, approved)
- [x] Disabled-reply state for sources without an official write API (design gap, approved)
- [x] Highlight by selecting text, with a note (approved)
- [x] **Approved by owner**

## 3. Server, sign-in, sources

- [x] Server scaffold in `apps/server`: Django, Django Ninja, uv, ruff, mypy, pytest, wired into `pnpm check`
- [x] Development Postgres in Docker; Django admin and built-in migrations
- [x] Feed and Article models and migrations, in the admin
- [x] Stream items, with read, saved and read-later state (feed articles only so far)
- [x] Models for the rest: other sources' items and their comments, highlights, watches, digests, questions and answers
- [x] OpenAPI document committed, front-end types generated from it and checked for staleness
- [x] Stream, Saved, Read later, Today and sidebar counts from the server
- [x] Highlights, watches, digest, Ask, connections and AI settings from the server; no sample data is left in the web app
- [x] Loading, error and empty states wired into every screen (`ui/States.tsx`, wording in `reader/copy.ts`); audited 2026-11-15, when Today's watches were the one gap. Connections says each row's state in the row itself.
- [x] Postgres job queue, scheduler and worker (Procrastinate); `pnpm dev` runs the worker; a job left behind by a worker that died is put back within five minutes
- [x] Docker Compose: one app container serving web, API and the job worker, plus Postgres (`docker compose up -d`; `README.md` has install, upgrade and backup)
- [x] Master key file, generated on first use (or `MUNIM_MASTER_KEY`)
- [x] Server: passphrase sign-in, sessions, device list with Revoke, lock and idle lock, change passphrase (Django auth and sessions)
- [x] Server-side rate limiting on every passphrase check, with growing waits, counted in the database; tested by attempting a brute force from one address and from many
- [x] Delete-all confirms the passphrase through the same rate-limited check as sign-in
- [x] Trusted reverse-proxy setting (`MUNIM_TRUSTED_PROXIES`), so the limit sees real client addresses behind a proxy
- [x] Web app wired to the account API: setup, sign-in, lock screen with an idle timer, devices, lock settings, change passphrase
- [x] Idle lock: seen for real on 2026-11-17 (five minutes in a visible browser on the test stack: nothing at 4m30s, the Locked cover and a refusing server at 5m30s), and by a browser test that drives the clock
- [x] Encryption card on Security and settings, saying what this install does; and a line on the AI screen about how keys are kept (approved)
- [x] Export (a zip of JSON and text files, with no secrets in it) and delete-all (feeds, items, highlights, connections and API keys; the account stays)
- [x] Encrypted storage for secrets (`munim/vault.py`), first used by the AI provider keys, which the server checks with the provider and stores sealed
- [x] The Connections note about stored sign-ins is back, worded truthfully; the sidebar's status slot stays the Commands button
- [x] RSS: add a feed, fetch and parse it safely, read its articles; every feed is polled every fifteen minutes
- [x] RSS: remove a feed from the app; what the owner saved, queued or highlighted stays (approved)
- [x] RSS articles in the Stream, with unread state
- [x] Rich text: every source's text becomes blocks on the server (headings, lists, quotes, code, links, bold and italic), with images fetched through the server and kept in the data folder
- [x] Hacker News: the front page and each story's discussion, switched on and off in Connections
- [x] YouTube: the owner's subscriptions through OAuth, set up and connected on Connections; videos play where they are; the YouTube page is cards by default (approved)
- [x] X, for watches only: a keyword or person watch switched on for X is searched there once a day, for at most ten posts, with the owner's own token; its posts are kept from AI calls (waits for the owner's approval; not yet tried against the real X)
- [x] Links in text: each with its site's icon; a bare address as a one-line card with the page's title, which the worker looks up when the item is opened (waits for the owner's approval; not yet seen against real pages)
- [x] Sign-in by a code: sent in an email on an install with mail set up, or written to the server's log on one without; sent only to the owner's address, under the same limit as the passphrase; no idle lock; deleting everything confirmed by a code (waits for the owner's approval; not yet sent through a real mail server)
- [x] Reddit: asked for and refused. Reddit stopped accepting requests for API access (2026-11-20), so it is removed as a source
- [x] Connections says only what is true: Hacker News, YouTube and feeds from the server; nothing is listed that Munim cannot read (X is read for watches; Reddit and Instagram are dropped)
- [x] Saving an item (full text of feed articles)
- [x] Saving keeps an item's full text and its comment thread as last fetched: no source ever deletes an item, and removing a feed leaves what was saved. Transcripts are dropped: no official API has them (owner's decision, 2026-11-15).
- [x] Saving an item fetches its pictures in the worker, shown or not, so they stay if the publisher takes them down
- [x] Search (Postgres full-text) in the Stream: the words typed are looked for together first, then anywhere, in titles and article text, in any form; quoted phrases, OR and exclusions as written. Replies are searched too (2026-11-17), and a match in one is marked there.
- [x] Search matches shown in the open article: marked words, a tick for each down the edge, and a stepper (approved)
- [x] Highlights on the server, stored with their position in the text: a highlight can cross bold, italic and links, is marked only where it was made, and is found again by its words if the text changes
- [x] **Approved by owner** (2026-11-17)

## 4. AI and write-back

- [x] OpenAI and Anthropic providers, keys set in the UI
- [x] Per-feature model selection: each provider's own model list, fetched with the key and again daily; the choice is kept on the server
- [x] Usage tracking and display: each call's tokens and cost at the price the owner entered for its model; a monthly limit in dollars that pauses AI
- [x] Summaries on demand, through Ask (no automatic summaries)
- [x] Digest (daily at 7:00 and weekly on Sunday, on the owner's clock): written by the worker from what came in, naming its items; off until switched on; a day that cannot be written says why; a day that waited on the owner is written once they have put it right
- [x] Ask with citations: over everything, saved, this week or the open item; answered by the worker; only the items given can be cited; X's posts are never sent; the answer is shown as it is written; a follow-up carries its conversation on, from the same items; the Ask screen lists conversations, one for each post asked about, with the open one beside the list; a passage of an answer can be highlighted; a citation shows the words of the item it rests on and opens the item at them
- [x] Watches matching: a keyword by its words and a person by who published or replied, both free; a topic by the Watch model, hourly, on new items only; a topic also by its words together, and on its first look by the titles of the past week
- [ ] Replies where the official API allows (none of the connected sources does)
- [x] **Approved by owner** (2026-11-17)

## 5. Reading anything

What Munim takes from Readwise Reader (owner's decisions, 2026-12-03). Each piece needs a design the owner approves before it is built.

- [x] Saved pages: paste an address on Read later or in the palette; the page is fetched while the owner waits, cleaned to its article and lands in Read later, as the source "Web pages"; a page with no text is refused with the reason; a saved page can be removed (approved by the owner, 2026-12-03)
- [x] Newsletters: an install with a Resend key and an address collects the mail sent to it every fifteen minutes, as the source "Newsletters"; an email is cleaned of its hidden preview line, tracking pixels, header line and footer; its pictures are fetched as it arrives; senders are listed on Connections, where one can be blocked, or unsubscribed from where it offers the one-click unsubscribe; an email can be removed (approved by the owner, 2026-12-03; not yet run against the real Resend or a real newsletter)
- [ ] Books (design approved by the owner, 2026-12-27, as a working mock), in four steps:
  - [x] On the web: a file (EPUB, MOBI or AZW3) is added, looked up at Open Library and put on a shelf of covers; an open book turns its pages or scrolls, with contents, bookmarks, a search, and its own text settings
  - [x] On the web: four highlight colours, in articles too; in a book highlights with notes, Look up (Wiktionary), and Ask, which uses the book only as far as it was read unless allowed more
  - [x] On the web: a book's series, genres, publisher and translator, with a way to refresh them; and Your reading on Books and Today (time, pages, pace and sessions, of one book and of all)
  - [x] On the web: a part of the book in Today's sitting, its highlights among the day's three, and books by mail from the senders listed. The addresses are set under Connections. Mail is still to be tried for real
  - [x] The iPad and the iPhone: the shelf and adding a file, the reader, highlights in four colours, Ask, Your reading, and the book in Today's sitting. Another match at Open Library is chosen on the web only
  - [x] Reading aloud on the iPhone and iPad, books and articles: three voices on the device, speed, sleep timer, the word marked, going on while elsewhere, and what was listened to in Your reading
- [ ] PDF uploads: fixed pages, so a design of their own
- [x] Reading settings on the web: the Text button on an open item sets its font (Sans, Serif, System), size, line spacing and width, for the item's text and its replies, kept in the browser (approved by the owner, 2026-12-06). Reading progress was done on 2026-12-04
- [x] Reading settings on the iPhone: Aa on an open item opens a sheet with the same four choices, kept on the phone (approved by the owner, 2026-12-06)
- [ ] A table of contents
- [x] Tags on the web: an item and a highlight are tagged where they are read, the sidebar lists the tags, and each tag has a screen of what is under it (approved by the owner, 2026-12-07)
- [x] Tags on the iPhone: on an open item, on a highlight, and as a list in the Library (approved by the owner, 2026-12-07)
- [ ] An API token and a browser extension that sends the page as the browser shows it

Left out: automatic summaries, an original-email view, text-to-speech, public links, send to Kindle, podcasts, OPML and feed folders.

## Activity log

- [x] A record of what Munim fetched, kept thirty days: a line for each run of a source, each search of X (with the posts X returned), each page saved and each call to a model; a screen for it in the web app, with All, Problems, X and AI (designed as a gap and approved by the owner, 2026-12-04)
- [x] The same screen in the iPhone app, under Settings

## Link menu

- [x] Pressing any link that leaves Munim asks whether to open it, save it or read it later, in the web app and the iPhone app; a page can be saved straight to Saved
- [x] The web menu's design approved by the owner (2026-12-04), and its baselines recorded; an open item's own "Open original" opens at once

## A fuller Today

- [x] Today shows what the digest drew on, new items to open with the most discussed first, new videos by their stills, each watch's newest matches, and when a source was last checked, in the web app and the iPhone app (approved by the owner, 2026-12-04)

## Digest cards

- [x] An item a digest names is a card with its own opening words, where it is from, its replies and its still, on Digest and Today, in the web app and the iPhone app (approved by the owner, 2026-12-04)
- [x] The card's picture fills its left side; an item with no picture of its own gets the one its page publishes for link previews, looked for once by the digest task

## No Shorts

- [x] YouTube Shorts are not fetched, and those fetched before are removed once, sparing what was kept (owner's decision, 2026-12-04)

## Back and forward

- [x] Back and Forward buttons at the right of the web app's top bar (approved by the owner, 2026-12-04)

## Reading progress

- [x] A long item keeps how far it was read, opens there again on either app, and says how much is left; every item says its words and minutes (approved by the owner, 2026-12-04)

## Code

- [x] Code is coloured by its language, which the server tells from the code, in both apps (approved by the owner, 2026-12-07)
- [x] A link can be previewed before it is opened or kept: its article in a dialog on the web and in the link sheet on the iPhone, fetched once (approved by the owner, 2026-12-07)

## Linked pages

- [x] A Hacker News post shows the pages it links to (the first five), each with its article folded under the post, on the web and the iPhone; Ask about the post is given them (owner's request, 2026-12-06)

## Old items

- [x] What was fetched and never touched is removed a year after it arrived; everything the owner marked, and what answers, digests and watches point to, stays (owner's decision, 2026-12-06)

## Five features, mocked and approved together (2026-12-25)

- [x] The small gaps, web and iPhone: keep from Today, mark as unread, older items in every list, earlier digests, a watch's own screen, Ask of a tag or a feed, Check now, previous and next, Face ID unlock
- [x] Mute: a word, a site or a person, web and iPhone, with a Muted screen that says what each hid
- [x] Notifications on the iPhone, chosen source by source
- [x] Highlights to use again: search, copy, Markdown, three a day on Today
- [x] One story, shown once, in the Stream and on Today

## 6. The iPhone app

A native app for the newest iOS only, for the owner's own use (owner's decision, 2026-12-04), drawn from the mockups on the design canvas and the web app's tokens. It talks to the same API as the web app and holds nothing of its own but the sign-in and the look.

- [x] The project: generated with XcodeGen, signed with the builder's own team, IBM Plex bundled, the API client generated from the server's OpenAPI document
- [x] Signing in: the server's address, then a code or the passphrase, as the install does it; unlock; sign out; the list of devices, where one or all the others can be signed out after a confirmation
- [x] Stream: All, Unread, Saved and Video; one source at a time; swipe to save, read later or mark read; pull to refresh
- [x] An item: its text as blocks, links with their site's icon and page's title, pictures through the server that open large, the discussion with thread lines and folding kept by the server; Save, Read later, share, open the original; a saved page or an email removed after a confirmation
- [x] Search, from the Stream's header, across titles, text and replies; an item opened from it is brought to what matched, which is marked
- [x] Library: Read later, with a page saved by its address, and Saved
- [x] Appearance: dark and light, the five accents, three densities
- [x] Today: the morning's digest, what is new by source, the watches that matched, the queue and the latest highlights
- [x] Highlights: made from selected words in an item or a reply, marked where they are, with a note; the list, which opens the item at the highlight (one made in an answer is listed but waits for Ask to be opened)
- [x] RSS feeds (add by a feed's or a site's address, read one, remove one after being told what goes), Watches (add, switch on and off, also on X where X is set up, remove, latest matches) and Digest (daily and weekly, switched on and off, each section with what it drew on)
- [x] Ask: conversations, a question about everything, what is saved or this week, or about an open item; answers marked as AI with the words they rest on, each opening its item there; follow-ups; a passage of an answer highlighted
- [x] Connections (Hacker News on and off, YouTube's state, the X token kept and forgotten), Newsletters (the address, senders blocked or unsubscribed from) and the AI screen (keys, the model for each feature, prices, the monthly limit, what was used)
- [x] Security and data: the Encryption card in the approved words, the idle lock, changing the passphrase, the export, and deleting everything after the passphrase; first-run setup of a new Munim; a video played in place once Play is tapped; the Stream asking for what is new each minute
- [x] Activity: the log of what was fetched, with All, Problems, X and AI
- [x] Saving from another app's share sheet: "Save to Munim" puts the link shared in Read later
- [x] Run on the owner's iPhone

## 7. The iPad app

The iPhone app on an iPad, and one thing more: the Apple Pencil. Drawn first as two working mocks, one for the iPad and one for how its marks show on the web and the iPhone (both approved by the owner, 2026-12-26). Marks stay as they were drawn, with a switch to tidy them; a spoken note keeps its words and no recording.

- [x] The layout: a sidebar, the list and the open item beside it; upright, the item over its list; an item can fill the window
- [x] The server: marks that are circles, underlines and drawings on pictures, their ink, and marks in the Digest
- [x] The Pencil: circle, underline, highlight, draw on pictures; notes written, spoken or typed in the margin beside what was marked, in a box that can be pulled larger
- [x] The marks and notes on the web and the iPhone

## Found and asked for (2026-12-26)

- [x] iPhone: scrolling from the foot of the screen no longer puts what is being read on Read later; the reading place is no longer told once a second
- [x] The Stream, a feed's articles, Read later and the iPhone's Newsletters begin with what is unread
- [x] "Is it worth reading?", on demand, for an item, a discussion or a link's preview, web and iPhone: a verdict, and each passage marked with its reason

## Asked for (2026-12-27)

- [x] "Is it worth reading?" marks passages by lines in the left gutter, each opening its reason under the words, not in the text (mocked and approved)
- [x] Fact check: selected words checked against the web by the model the owner chose, with the pages it rests on, shown as they are found; web, iPad and iPhone (mocked and approved)
- [x] Words can be selected over several paragraphs, for one highlight or one fact check; web, iPad and iPhone
- [x] What "Is it worth reading?" answered shows as a small picture in the lists (mocked and approved)
- [x] Today opens on a sitting: a strip pulled to the time the owner has, filled with what fits; web (mocked and approved)
- [x] The same on the iPad, and on the iPhone, where the strip runs down (mocked and approved)
- [x] What Today can offer gets the preview picture its page publishes
- [x] iPad: a page fills the screen again once a keyboard has gone
- [x] A video counts by its own length on Read later as on Today, and one that is live or yet to begin gets its length once it has ended

## Later

Passkeys and two-step sign-in; more of X than watches; Calendar, Mail and Budget modules.

## Open decisions

See "Open decisions" in `.claude/CLAUDE.md`.
