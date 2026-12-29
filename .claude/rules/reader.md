---
paths:
  - 'apps/server/reader/**'
  - 'apps/web/src/reader/**'
  - 'apps/web/src/shell/**'
  - 'apps/ios/Munim/Reader/**'
---

# How reading behaves, in both apps

**Rules written twice, with the same test cases; change both:** the shapes of marks (`shapes.ts` / `Shapes.swift`), units and highlight places (`units.ts`, `found.ts` / `unitsOf`, `marksFor`, `locate`), folds (`foldsOf`), progress (`progress.tsx` / `Following.swift`), Today (`sitting.ts` / `Sitting.swift`, `lastChecked`), `isBare` and `nameOf`, `onlyLinksTo` / `onlyLinks`, `lostInTheDark`, `tagTone`, `hasWords`, source icons, and the wording of empty lists, removals and digest titles. Places in text are counted in UTF-16 units everywhere.

## Lists

- What is still to be read opens on Unread (Stream, a feed, Read later, the iPhone's Newsletters); Saved and tags do not. What was opened meanwhile stays listed. A search is of everything. Begun but unfinished counts as unread on Read later (open).
- A list asks for 200, says where it stops and offers older ones.
- Mark all as read means the whole list on the server, or the rows shown when a search or filter narrows it (Unread does not narrow). Undo names only what it changed.
- On the web, new Stream items wait behind "N new items · show", so no row moves under the pointer.

## One story once

- Only in the Stream and Today with no filter (`reader/stories.py`). Same page or same title within three days; never merge by likeness. Two posts from one place stay two, and a newsletter is never folded away. Nothing is stored. Opening a story reads its copies; saving keeps only the one saved.

## Mutes

- Anything new that lists items goes through `mutes.visible()`. A mute hides nothing the owner saved, queued, tagged, highlighted or asked to see: a new way to keep an item goes in `_KEPT_BY` (`reader/models.py`). Words are looked for in titles only. A mute beats a watch. Nothing is written on items, so unmuting brings all back.

## Continue reading

- What is begun and not finished, the last read first: items (`show=begun`) and the books on the Reading shelf. `reached_at` moves only when the owner gets further, so Finished and its Undo leave the order alone. Videos have no place, so they are never in it.

## Highlights

- Marks (circle, underline, bar, drawing, note) are highlights of another `kind`. Made only on an iPad; the web and the iPhone show them neatly drawn round the words and let the note's words be edited, never the ink. A note's sign beside the words has no text in it.
- A digest's units are its lead, then each section's heading and text in turn.
- Stored by item, reply, unit and characters, plus the words, and found again by the words if the text moved. **Never put anything into an item's text that was not in it** (titles, icons, labels): it shifts every highlight.
- One may run over several units: `end_unit` is the last, `end` is counted there, and the quote has each unit's words on a line. It is one highlight, with its note told of where it ends. A Fact check is placed the same way.
- A highlight has one of four colours; amber is what it is unless another was picked, whatever the accent. The Pencil's highlighter is always amber.
- A highlight is in an item, an answer, a digest or a book, and only one of them. Three a day on Today, with no quiz and no streak.

## Tags

- An item's and a highlight's tags are separate. Lower case, 40 characters, 20 each; made on first use and gone when unused. No screen renames or deletes one, list rows do not show them, search does not look at them. Setting tags sends all of them. Colour is `tagTone`, one of four by name.

## Links

- A link that leaves Munim asks: Open, Preview, Save, Read later. That is done in one place per app (`LinkMenu.tsx`, `LinkSheet` in `MainView`): open no outside address any other way. "Open original" on an open item goes straight there.
- A bare address shows the page's title as a one-line card in the line of text; a link with words keeps them. Titles are fetched when an item is opened, never by the opening request.
- A link within the page moves to its place and asks nothing.
- Linked pages and previews are not the item's words: no units, highlights, search or reading time.

## Reading

- Read to 95% is finished; in something of thirty minutes or more, to 98% (`started`, and `begun()` on the server).
- Progress is kept for anything of five minutes or more that is read, and told once scrolling pauses. **Never put a value that changes with scrolling into the state of a screen that draws an item** (`Place`, `ReadingPlace`): it froze the iPhone.
- A folded reply is remembered on the server by who wrote it and when. One a search, citation or highlight points at is shown whatever was folded.
- An item's text settings (font, size, spacing, width) reach only its own text, headings and replies.
- Contents appears with three or more headings, and the current one is told from where headings are on screen, not from progress.
- An answer asked for before the owner changed something must not undo it: `cancelQueries` on the web, `Reader.kept` and `changes` on the iPhone. Every new change does the same.
- X's replies are not fetched, and both apps say so in place of "No replies yet".

## Today and Digest

- Today asks for nothing beyond what the app already reads and the activity log.
- It opens on a sitting: the time the owner has, filled with what is begun, then the most discussed, then what is new or queued. Plain sums, never a model. A video counts by its own length, never by its text's, and is left out while it is live or yet to begin. The last thing in it is a part of the book read last, up to half the time. What comes in never changes a sitting already made, and what was opened from it stays in its place, dimmed.
- The handle stays round while it is held: a squeeze was tried and found ugly.

## Removing

- What can be put back goes at once with Undo for ten seconds (page, email, conversation; a watch on the web). What cannot asks first and says what is lost. New removals follow this, and so does a row that leaves its list by a swipe or a button. A change the owner asked for that fails says so.

## Notifications (iPhone)

- Off until asked for; each group is off, daily summary or at once. The server decides everything (`reader/notify.py`), so neither app has a rule of its own. A notice is marked told before it is sent. Nothing at night while quiet is on.
- Never told: what is muted, read, saved by the owner, or older than the asking. Apple is not given the words of X's posts.
- A new group needs a line in `GROUPS` and, on the iPhone, in `Act.groups`.
