# Munim

Munim is an open-source, self-hosted personal hub. The first module is a **reader**: one stream for RSS, Hacker News, YouTube and X, with saved pages, newsletters, read-later, highlights, tags, watches, digests and Ask. Web app and native iPhone app on one API. Calendar, Mail and Budget are later modules.

The quality bar is the point of this project. Prefer a smaller thing finished properly over a larger thing half done.

## Where the rules are

This file holds what every session needs. The rest is in `.claude/rules/` and loads by itself when a matching file is read. **When planning or designing, before any file is open, read the ones that fit:**

- `server.md`: API, sign-in, secrets, jobs, migrations, the install
- `sources.md`: fetching, each source, saved pages, newsletters, images, blocks
- `ai.md`: providers, spending, Ask, Digest, Worth reading, watches, X and AI
- `reader.md`: how reading features behave in both apps
- `web.md`: the web app: the look, forms, shell, data
- `books.md`: books: reading the file, places, the reader, Open Library
- `ios.md`: the iPhone app: build, design, behaviour, tests

A rule there or here is a decision already made: ask before changing it, unless it is marked "open". Why and when it was made is in git history (`git log -p .claude/`).

Keeping these short: write a rule only if breaking it would cause harm and the code does not make it plain. One or two sentences, in the file it belongs to. No dates, no story, no description of how a feature works.

## Design source of truth

- `design/handoff/Atrium.dc.html` is the design: dimensions, colours and layout are in its inline styles, mock data and behaviour in the script at the bottom. Read it; do not render or screenshot it unless asked. Its other files (`Feed*`, `Pairings`, `uploads/`) are earlier explorations; Atrium wins.
- The product is **Munim**, never "Atrium". The mark beside the wordmark is the owner's app icon and does not follow the accent.
- Recreate the look pixel-perfectly, not the prototype's structure (inline styles, clickable `div`s). Do not use the "Organic" design system.
- Later decisions win over the handoff, above all the look of labels, edges and spacing (`web.md`). Its text sizes and colours stay.
- A designed screen: `port-design` skill. Anything the handoff does not show: `design-gap` skill, and the owner approves it in the browser before anything is built on it.

## Decisions

- **Audience**: Self-host, one owner account per install. Licence AGPL-3.0.
- **Platform**: Web at desktop width (min 920px), no phone layout. Native iPhone and iPad app in `apps/ios`, SwiftUI, newest iOS only.
- **Stack**: React, Vite, TypeScript, Tailwind v4. Django with Django Ninja, Pydantic, Postgres. Use what Django provides before writing or adding anything.
- **API**: REST with a published OpenAPI document. Client types are generated from it, never hand-written.
- **Jobs**: Queued and scheduled in Postgres. No Redis.
- **Install**: Docker Compose: one app container (web app, API, worker) plus Postgres. `docker compose up` is all of it.
- **Search**: Postgres full-text. Room for pgvector later; no embeddings now.
- **Scope**: Code organised by module; the reader is the first. No plugin framework until a second module exists. Undesigned modules get one line of words on Connections, no row or button.
- **Sources**: RSS, Hacker News, YouTube (own OAuth client), newsletters through Resend, pages saved by address, X for watches only, and books as files (EPUB, MOBI, AZW3; PDF later with its own design). Reddit and Instagram are dropped.
- **Official APIs only**: No scraping, bridges or crawling. The only exceptions: a page the owner saves or previews, a video's transcript, the pages a Hacker News post links to once the owner opens it, the preview picture of an item a digest names or Today can offer (its page asked once), the web search the AI provider makes when the owner presses Fact check or Discover, and the pages a Discover search returns, each opened once to judge it (up to 25 a search).
- **Books**: Details and covers from Open Library, words from Wiktionary, both asked by the server. No Goodreads: it gives out no API keys. No Fact check in books.
- **Reading aloud**: On the iPhone and iPad, by Kokoro's voices Isabella, George and Heart on the device itself. No speech service, and no text leaves the device for it. The voices are fetched once from Hugging Face, only when the owner says so.
- **Writing back**: None: no source allows it today. No reply control is shown.
- **Saving**: Full text, whole comment thread, pictures. Never download video.
- **AI**: OpenAI and Anthropic by their official SDKs, owner's keys. Digest, Ask, Watch matching, Worth reading, Fact check, Explain, Discover and Transcripts (which new videos need theirs fetched), each with its own model. Nothing is summarised automatically. A Discover search repeats weekly only where the owner switched "Keep looking" on. No LiteLLM, no agent framework.
- **X and AI**: X's posts never go to a model, except the one post the owner asks about. Never widen this.
- **Sign-in**: One passphrase, or a mailed eight-digit code when mail is set up. One way in at a time. No switch that removes sign-in.
- **Encryption**: Keys and tokens are sealed with a master key; content is plain in Postgres.
- **Themes**: Dark and light, five accents, three densities.
- **Input**: Keyboard-first (j/k, single keys, command palette) on top of standard accessibility.
- **Left out**: Automatic summaries, original-email view, public links, Kindle, podcasts, OPML, feed folders, X threads.

Tooling: uv, Docker Postgres. Open: ruff, mypy strict with django-stubs, pytest, Procrastinate, `openapi-typescript`, polling rather than server-sent events, Vitest, Playwright. TypeScript stays on 6.0 until typescript-eslint supports 7; ESLint 10 has a peer allowance for eslint-plugin-jsx-a11y in `pnpm-workspace.yaml`.

## Honesty rules

- The prototype's security copy ("End-to-end encrypted", "Keys stay on your devices", "Stored encrypted" and the like) is false here. Never ship it. Any new or changed wording about security, in either app, needs the owner's approval.
- No control may look functional when it is not. What is not built is said in words.
- AI output always has the AI badge and cites the items it drew on. What comes from the model's own knowledge says so and cites nothing.

## Build order

1. Design system. 2. Screens on mock data. 3. Server, sign-in, Postgres, sources. 4. AI, then write-back. Do not start a step until the previous one is approved. `PROGRESS.md` is the checklist: read it at the start of a session; tick items and update "Now" in the same commit as the work.

## Definition of done

Done means these pass and the result was looked at running in a browser (or on the simulator):

- Web: `tsc` strict, ESLint, Prettier, Vitest for logic and data.
- Server: ruff, mypy strict, pytest, with integration tests for routes, connectors and jobs on a real Postgres.
- Playwright visual regression for each component and screen touched. A changed baseline needs the owner's approval, never a silent update.
- Accessibility: real buttons, links and inputs; full keyboard use; visible focus; axe passes; contrast holds in both themes and every accent.

**Run only the tests the change touches**, plus types, lint and format. Run the whole of `pnpm check` only when it matters: a migration, code many tests rest on (block converter, units, the item API's shape), a new dependency, or several changes since the last full run. Say in the pull request which tests ran. Report failures with their output; never call unverified work done.

## Commands

- `pnpm db`: development Postgres (port 5433). Everything below needs it.
- `pnpm dev`: web (5173), server (8000) and worker. `pnpm dev:web`, `pnpm dev:server` for one. Gallery at `/gallery`, API docs at `/api/docs`.
- `pnpm test-stack:server`, `test-stack:web`, `test-stack:worker`: a disposable copy at http://localhost:4173, database `munim_e2e`, emptied at each start. Browser tests by hand run here.
- `pnpm gen:api`: after changing any endpoint or schema.
- `pnpm check`: every gate, a little over a minute. Never run it, or any tests, beside a Docker or Xcode build: tests time out at random.
- `pnpm format`: Prettier.
- `pnpm --filter web exec playwright test --update-snapshots`: only for an approved change; look at every changed image first. Baselines are macOS Chromium only.
- `apps/ios/build.sh`, `build.sh test`, `build.sh test Stream`: build, all tests, one part. Not part of `pnpm check`.
- **Never `docker compose up` here without `-p`**: it starts the owner's old install on this machine, which is stopped so that nothing is fetched and paid for twice. To try an install, use another project: `MUNIM_PORT=8011 docker compose -p munim-smoke up -d --build --wait`, removed with `docker compose -p munim-smoke down -v --rmi local`.

## The owner's data

- The owner's Munim is the online one, the only one running. Their old install on this machine (Compose project `munim-install`) is stopped and keeps its data: start it only when they ask. **Never flush or seed either, change its rows, or remove its volumes** (`down -v` there destroys everything). Reading to diagnose is fine.
- Signing in to it: ask for the passphrase each session, and never write it anywhere. Anything that changes the owner's data (saving, deleting, connecting a source, queueing a job, switching a feature on) needs their say each time.
- After a merge, upgrade only what it touched, without asking, and tell the owner (`release` skill): server or web changes go to the live server; iPhone changes go to their iPhone; tests and notes go nowhere. If an install does not come back healthy, say so at once with its log and do not try to repair the data.
- Nothing else on the live server changes without their say (the owner's own `pi5-release` skill, outside this repository; where it is stands in the uncommitted `.claude/live.env`).
- The development setup is not left running: start it when needed, say so, stop it before the turn ends. Leave its Postgres container up. Its database (`munim`) is a working copy with the owner's keys in it: migrate and change it, but do not flush it, and leave Digest and topic watches off so nothing is paid for twice.
- Never run a Compose command against the project `munim` other than `pnpm db`.

## Git

- Feature branch, small conventional commits, each finished piece committed once its gates pass. Never push to `main`.
- One pull request per feature. The owner's small follow-ups in one sitting share one pull request, merged when they say it is right or move on.
- Merge it yourself (rebase, delete the branch) without asking once the touched tests pass **and** the change was tested in a real, visible browser with the agent-browser skill (for the iPhone alone, its flow on the simulator). A design the owner has not seen waits for their approval.
- The repository is public. Before opening a pull request, read the list of changed files and search the diff for keys, tokens, passphrases, the owner's email or domain, home-folder paths and anything from their install. Say in the pull request that it was done.
- Stacked pull requests: merge the base without deleting its branch, retarget the next to `main`, then delete.
- **duhview is paused: request no reviews until the owner says so.** When it is back: comment `@duhview review` on critical pull requests only (sign-in, secrets, migrations, connectors, write-back, AI calls), fix major findings, list the minor ones left.
- Playwright runs a production build. What behaves differently in development (StrictMode runs effects twice) must also be tried on `pnpm dev`.

## Engineering rules

- Solve the whole task with the least new code. No abstraction, option or dependency that nothing needs yet.
- Secrets never reach the browser, logs, error messages, exports or test fixtures.
- Never hard-code model names; they are read from the provider. Load the `claude-api` skill before writing Anthropic code.
- Validate at trust boundaries: HTTP input, source responses, feed XML, AI output that drives UI, and what the browser reads from its own storage.
- Respect each source's rate limits and terms. Nothing that costs the owner money or tokens runs without their having asked for it.
- Every migration must be safe on a stranger's existing data.
- A rule both apps follow is written twice with the same test cases (`reader.md` lists them): change both.

## Open decisions (ask before building the part that depends on them)

None.
