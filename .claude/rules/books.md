---
paths:
  - 'apps/server/reader/book*.py'
  - 'apps/server/reader/openlibrary.py'
  - 'apps/web/src/reader/Book*'
  - 'apps/web/src/reader/book*'
  - 'apps/web/src/reader/Cover.tsx'
---

# Books

The approved design is a working mock outside the repository: ask the owner for its link.

## The file

- A book is not an `Item`: it is kept out of the Stream, digests, mutes, Worth reading, Fact check and the yearly removal.
- The file is a stranger's: nothing in it is run, drawn as markup or fetched, and a picture is served only if the text shows it. What it unpacks to is limited in `_open` and `_get`; read it no other way.
- A Kindle file is converted in a process of its own with a time limit, never inside the server.
- Copy-protected files are refused with the reason. Never add a way round it.
- A book's files are in `books/<id>/` under the data folder and go with it; `images.sweep` does not look there.

## Places

- A place is a unit of the whole book and a character in it. Page numbers and time left come from letters (1,500 to a page), never from the screen, so that they agree on every device. `book.ts` and `books.py` count the same letters, in UTF-16 units.
- A book is drawn a part at a time (`BookPart`), with the next beside it so that a spread runs on. Never lay out a whole book.
- What turns or scrolls a page must not draw the text again (`BookPage` is memoised).
- A place is noted only when the owner moves, not when the window or the text changes: the same words are found again.

## The reader

- Paper and Black are for books only. A book's text settings are apart from an article's.
- The text does not move when the bars come and go.

## Your reading

- An app tells of a page once, as it is left (`POST /books/{id}/read`): the seconds it was in view, and its letters only if the next page goes on from it. What counts is decided on the server (`count_page`), the same for every app: not what was leafed through, nor a page left open for more than five minutes.
- What was read aloud is a session of its own, with the time it would take at normal speed (`plain`). It never counts towards pages a minute: that is the owner's own pace.
- The figures come from sessions alone. Nothing is guessed for what was read before they were counted: the strip shows it paler and says so.

## Today and mail

- How far a sitting goes in a book is reckoned on the server (`stops`), for every app. The part is fixed when the sitting is made; the notice on the page it ends on never stops the reading.
- Books in the day's three highlights go only to an app that asks (`books=true`); another gets others in their place, without changing the day's three.
- Mail with books has its own address and its own list of senders, set by the owner in Settings; only the Resend key is set where Munim is installed. Mail from anyone else is never retrieved, and nothing is said of it. One in a listed name is taken only if Resend found it signed by that domain (DKIM or DMARC; SPF alone is not enough).
- Resend documents no limit on the size of what it receives: promise none.

## Ask, highlights and words

- Ask sends a book only as far as `Ask.upto`, the end of the page the owner is at, unless they allow all of it. The limit is put on the text that is sent, not only on what the model is told.
- What the screen says a question sends (`BookAsk.tsx`) and the limits in `book_ask.py` are changed together.
- Questions about a book are shown only in the book. Book highlights are listed only to an app that asks (`books=true`), and counted apart: an iPhone app that does not know books would take them for a model's words, or fail to read the list.
- A book's text never changes, so its highlights are never looked for by their words.
- Wiktionary is sent the word alone, when Look up is pressed.

## Open Library

- A refresh fills in and replaces, and never leaves a book with less than it had. It does not touch the title and author, which the owner may have put right.

- Asked when a book is added and when the owner searches, never otherwise. It is sent an ISBN, or a title and author, and nothing else. A match is taken without asking only if title and author agree (`_is`).
