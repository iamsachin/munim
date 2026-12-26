---
paths:
  - 'apps/web/**'
---

# Web app

## The look

- Tokens live in one `@theme` block. No raw colour, font or size in a component.
- IBM Plex Sans alone, monospace only for code, key caps and addresses to copy. Two weights: regular and `font-semibold`.
- Labels in sentence case with whole words: no capitals, letter-spacing or short forms.
- Space in steps of 2, 4, 8, 16, 24, 40; more means less related. Add no value between.
- `border-dim` for what is typed in or pressed; `border-line` for dividers only. Reading text at most `max-w-[60ch]`.
- What takes a click is at least 28 px. A pressed button dims and does not move.
- The filled accent is a screen's own action; which chip or switch is on is said by fill and weight. What cannot be undone is `danger`: warning colour, no box.
- AI has a colour of its own, `ai` (muted teal), whatever the accent, on the web and the iPhone. `ai-fill` lies only under words a model wrote (`AiSheet`); what they rest on stands below on the page's ground. What sends something to a model is `variant="ai"`. A field to ask in, a wait and a failure are not a model's words: no fill, no badge. Flat: no gradient, no glow.
- `rounded-14` and `rounded-20` are for Today's strip and pictures only.
- `Toggle` is a setting that takes effect at once; `Chip` is a filter or a choice among a few.
- **Tried and undone; do not propose again:** larger or fewer text sizes, and taking the colour off what cannot be pressed (reply authors, counts, AI badge, progress bars).
- Item text uses the reader's tokens (`font-item`, `text-item*`, `leading-item*`, `--read-width`), not `text-read`. Nothing else uses them. With nothing chosen it is pixel for pixel the design.

## Forms and words

- A field has its label above, always in view (`Field`), then hint and error, then the input. Exceptions: a search box, and the empty tag.
- A form's button is always live and says what is missing. A button names verb and thing ("Add feed"). One word per action: Read later, disconnect (a source), sign out (a device).
- Forms sit at the left under the title; buttons run from most to least important, in dialogs too. `Confirm` holds the cursor on Cancel.

## Shell

- The top box searches; asking a model is a separate, deliberate chip. Back and Forward never leave Munim.
- Undo is `removeLater` (still waiting) or `say` (already done) in `shell/Undo.tsx`; lists leave out what is waiting through `useHidden`.
- Panes get their width from `usePane` (`ui/pane.tsx`). Expanded, the list is `hidden`, so the pane must still give a main landmark and a level-one heading.
- What a key opens takes the cursor through `focusWhenDrawn`. A button with a key shows it (`Kbd`).

## Data

- The server is reached only through `api` in `api/client.ts`. A call needing an open session passes its error to `session.refused()`.
- Reads use TanStack Query (`api/queries.tsx`), each screen with `LoadingRows`, `ErrorState` and `EmptyState`. A change to an item is written into what holds it (`useChangeItem`). Older rows come from `useOlder`.

## Tests

- Screens use the stand-in server `e2e/fake-server.ts`: keep it in step with the API. What crosses the boundary for real (cookies, CSRF, proxy) is in `real-server.spec.ts`. Tests of unread-first lists call `showRead` after a reload.
