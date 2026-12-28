"""Everything the owner has put into Munim: handing it over as an archive, and removing it."""

import json
import shutil
import tempfile
import zipfile
from collections.abc import Iterable
from pathlib import Path
from typing import IO, Any

from django.conf import settings
from django.db import transaction
from django.utils.text import slugify

from account.models import Preferences
from ai.models import FeatureModel, ModelPrice, ProviderKey, Usage
from reader import books
from reader.models import (
    Activity,
    Ask,
    Book,
    BookMail,
    Channel,
    Connection,
    Digest,
    Discovery,
    FactCheck,
    Feed,
    Highlight,
    Item,
    Link,
    Mute,
    Notice,
    Notify,
    NotifyRule,
    PassedSite,
    Sender,
    Tag,
    Watch,
    Worth,
)

# Items are read this many at a time: a discussion is large, and 2,000 of them (the default) at
# once is most of a gigabyte.
ROWS = 100

ABOUT = """\
Everything Munim held when this archive was made.

feeds.json        the feeds you follow
items.json        every item: where it came from, what you did with it (your tags
                  included), its text and replies
highlights.json   your highlights, notes and tags, each with the id of its item or book, the
                  question whose answer it is from or its digest, and what you drew and
                  wrote by hand
asks.json         what you asked, what was answered, and the items each answer cited
worth.json        what a model said when you asked whether something is worth reading
fact-checks.json  the words you had checked or explained, and what was found or said
discoveries.json  what you asked to read about, and the pieces found for it
digests.json      the digests written for you, and the items each names
watches.json      your watches, and the items that matched each
senders.json      who your newsletters come from, and which of them you blocked
passed-sites.json the sites you asked not to be suggested for following again
mutes.json        the words, sites and people you muted
notifications.json  what your iPhone is told of, and how
activity.json     what Munim fetched in the last thirty days, a line for each run
settings.json     the settings kept on the server
ai-usage.json     each call made to an AI model: when, by which feature, its tokens and cost
books.json        the books on your shelf: where you are in each, your rating, bookmarks
                  and reading sessions
books/            each book, as the file you added
saved/            the text of each item you saved, as a plain file

Not here: the API keys and source sign-ins you gave Munim, your passphrase, and the pictures in
articles (those are fetched again from where they were published).
"""


def _rows(archive: zipfile.ZipFile, name: str, rows: Iterable[dict[str, Any]]) -> None:
    """Writes rows as one JSON list, a row at a time, so a large table is never all in memory."""
    with archive.open(name, "w") as out:
        out.write(b"[")
        for n, row in enumerate(rows):
            line = json.dumps(row, ensure_ascii=False, default=str)
            out.write((",\n" if n else "\n").encode() + line.encode())
        out.write(b"\n]\n")


def _item(item: Item) -> dict[str, Any]:
    return {
        "id": item.pk,
        "source": item.get_source_display(),
        "from": item.feed.title if item.feed else item.origin,
        "feed": item.feed.url if item.feed else None,
        "url": item.url,
        "title": item.title,
        "published_at": item.published_at,
        "read_at": item.read_at,
        "saved_at": item.saved_at,
        "later_at": item.later_at,
        "replies": item.replies,
        "text": item.body,
        "blocks": item.blocks,
        "comments": item.comments,
        "folded": item.folded,
        "tags": sorted(tag.name for tag in item.tags.all()),
    }


def export() -> IO[bytes]:
    """A zip of everything, in a temporary file that is removed when it is closed."""
    out = tempfile.TemporaryFile()  # noqa: SIM115  handed to the response, which closes it
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("README.txt", ABOUT)
        _rows(
            archive,
            "feeds.json",
            ({"title": f.title, "url": f.url, "added_at": f.added_at} for f in Feed.objects.all()),
        )
        items = Item.objects.select_related("feed").prefetch_related("tags")
        _rows(archive, "items.json", (_item(item) for item in items.iterator(chunk_size=ROWS)))
        _rows(
            archive,
            "highlights.json",
            (
                {
                    "item": h.item_id,
                    "asked": h.ask.question if h.ask else None,
                    "digest": f"{h.digest.kind} {h.digest.day}" if h.digest else None,
                    "book": h.book_id,
                    "page": None if h.at is None else books.page(h.at),
                    "colour": h.colour,
                    "kind": h.kind,
                    "quote": h.quote,
                    "note": h.note,
                    "note_made": h.how,
                    # What the owner drew and wrote by hand.
                    "strokes": h.strokes,
                    "ink": h.ink,
                    "tags": sorted(tag.name for tag in h.tags.all()),
                    "created_at": h.created_at,
                }
                for h in Highlight.objects.select_related("ask", "digest").prefetch_related("tags")
            ),
        )
        on = set(Connection.objects.filter(enabled=True).values_list("source", flat=True))
        prefs = Preferences.load()
        chosen = FeatureModel.objects.all()
        _rows(
            archive,
            "settings.json",
            [
                {
                    "lock_after_minutes": prefs.lock_after_minutes,
                    "sources_on": sorted(on),
                    "ai_models": {c.feature: f"{c.provider}/{c.model}" for c in chosen},
                    "ai_limit": prefs.ai_limit,
                    "digest_on": prefs.digest_on,
                    "ai_tools": prefs.ai_tools,
                    "time_zone": prefs.time_zone,
                    "ai_prices": {
                        f"{p.provider}/{p.model}": {"input": p.input, "output": p.output}
                        for p in ModelPrice.objects.all()
                    },
                }
            ],
        )
        _rows(
            archive,
            "ai-usage.json",
            (dict(call) for call in Usage.objects.order_by("at").values().iterator()),
        )
        _rows(
            archive,
            "asks.json",
            (
                {
                    "question": a.question,
                    "scope": a.get_scope_display(),
                    "named": a.named,
                    "answer": a.answer or a.problem,
                    "book": a.book_id,
                    # Of a book, the words it rests on.
                    "cites": [cite.get("title") or cite["quote"] for cite in a.cites],
                    "asked_at": a.asked_at,
                }
                for a in Ask.objects.iterator()
            ),
        )
        _rows(
            archive,
            "worth.json",
            (
                {
                    "item": w.item_id,
                    "url": w.url,
                    "verdict": w.verdict or w.problem,
                    "why": w.why,
                    "marks": [{k: m[k] for k in ("kind", "words", "why")} for m in w.marks],
                    "asked_at": w.asked_at,
                }
                for w in Worth.objects.iterator()
            ),
        )
        _rows(
            archive,
            "fact-checks.json",
            (
                {
                    "kind": f.kind,
                    "item": f.item_id,
                    "book": f.book_id,
                    "words": f.quote,
                    "verdict": f.verdict or f.problem,
                    "why": f.why,
                    "sources": f.sources,
                    "terms": f.terms,
                    "asked_at": f.asked_at,
                }
                for f in FactCheck.objects.iterator()
            ),
        )
        _rows(
            archive,
            "discoveries.json",
            (
                {
                    "question": d.question,
                    "asked_at": d.asked_at,
                    "lead": d.lead or d.problem,
                    "pieces": d.pieces,
                    "keep_looking": d.keep,
                }
                for d in Discovery.objects.iterator()
            ),
        )
        _rows(
            archive,
            "digests.json",
            (
                {
                    "kind": d.kind,
                    "day": d.day,
                    "lead": d.lead or d.problem,
                    "sections": [
                        {
                            "head": section["head"],
                            "text": section["text"],
                            "items": [cite["title"] for cite in section["cites"]],
                        }
                        for section in d.sections
                    ],
                }
                for d in Digest.objects.iterator()
            ),
        )
        _rows(
            archive,
            "watches.json",
            (
                {
                    "name": w.name,
                    "kind": w.get_kind_display(),
                    "on": w.on,
                    "on_x": w.on_x,
                    "matches": [match.item.title for match in w.matches.select_related("item")],
                }
                for w in Watch.objects.iterator()
            ),
        )
        _rows(
            archive,
            "senders.json",
            (
                {
                    "name": sender.name,
                    "address": sender.address,
                    "emails": sender.emails,
                    "blocked": sender.blocked,
                    "unsubscribed_at": sender.unsubscribed_at,
                }
                for sender in Sender.objects.iterator()
            ),
        )
        _rows(
            archive,
            "passed-sites.json",
            ({"host": site.host, "at": site.at} for site in PassedSite.objects.iterator()),
        )
        _rows(
            archive,
            "mutes.json",
            (
                {"kind": m.get_kind_display(), "name": m.name, "at": m.at}
                for m in Mute.objects.iterator()
            ),
        )
        told = Notify.load()
        _rows(
            archive,
            "notifications.json",
            [
                {
                    "quiet_hours": told.quiet,
                    "at_most_in_a_day": told.at_most,
                    "summary_at": told.summary_at,
                    "titles": told.titles,
                    "rules": [
                        {"group": rule.group, "which": rule.which, "how": rule.how}
                        for rule in NotifyRule.objects.order_by("group", "which")
                    ],
                }
            ],
        )
        _rows(
            archive,
            "activity.json",
            (
                {
                    "at": line.at,
                    "source": line.source,
                    "what": line.what,
                    "found": line.found,
                    "problem": line.problem,
                }
                for line in Activity.objects.order_by("at").iterator(chunk_size=ROWS)
            ),
        )
        shelf = Book.objects.prefetch_related("bookmarks", "sessions")
        _rows(
            archive,
            "books.json",
            (
                {
                    "id": b.pk,
                    "title": b.title,
                    "author": b.author,
                    "year": b.year,
                    "about": b.about,
                    "series": f"{b.series} {b.series_number}".strip(),
                    "publisher": b.publisher,
                    "translator": b.translator,
                    "genres": b.genres,
                    "isbn": b.isbn,
                    "file": f"books/{b.pk}-{b.name}",
                    "shelf": b.get_shelf_display(),
                    "rating": b.rating,
                    "read": round(b.at / max(b.letters, 1), 3),
                    "bookmarks": [mark.words for mark in b.bookmarks.all()],
                    "sessions": [
                        {
                            "began_at": s.began_at,
                            "seconds": s.seconds,
                            "pages": round(s.letters / books.PAGE, 1),
                        }
                        for s in b.sessions.all()
                    ],
                    "added_at": b.added_at,
                    "read_at": b.read_at,
                    "finished_at": b.finished_at,
                }
                for b in shelf
            ),
        )
        for b in shelf:
            # A book is packed already.
            if (file := books.folder(b) / "original").exists():
                archive.write(file, f"books/{b.pk}-{b.name}", zipfile.ZIP_STORED)
        for item in items.filter(saved_at__isnull=False).iterator(chunk_size=ROWS):
            name = f"saved/{item.pk}-{slugify(item.title)[:60] or 'untitled'}.txt"
            archive.writestr(name, f"{item.title}\n{item.url}\n\n{item.body}\n")
    out.seek(0)
    return out


def delete_all() -> None:
    """Removes what the owner put in: feeds, items with their highlights, books, what was asked and
    answered, what was looked for, the digests, the watches, the mutes, what notifications are
    sent and for what, the newsletter senders, the activity log,
    which sources are on, the API keys, the model chosen for each AI feature, the prices and the
    record of AI use. The account itself (passphrase, devices, lock setting, AI limit) stays."""
    with transaction.atomic():
        Ask.objects.all().delete()
        Worth.objects.all().delete()
        FactCheck.objects.all().delete()
        Discovery.objects.all().delete()
        Digest.objects.all().delete()
        Watch.objects.all().delete()
        Sender.objects.all().delete()
        PassedSite.objects.all().delete()
        Mute.objects.all().delete()
        Notice.objects.all().delete()
        NotifyRule.objects.all().delete()
        Notify.objects.all().delete()
        # It names the feeds, the watches and the pages saved.
        Activity.objects.all().delete()
        # Not the owner's own, but it says what they read: the titles of pages they met.
        Link.objects.all().delete()
        Item.objects.all().delete()
        Book.objects.all().delete()
        # Where the mail was read to stays, or books removed here would arrive again.
        BookMail.objects.update(problem="", address="", senders=[])
        Tag.objects.all().delete()
        Feed.objects.all().delete()
        Connection.objects.all().delete()
        Channel.objects.all().delete()
        ProviderKey.objects.all().delete()
        FeatureModel.objects.all().delete()
        ModelPrice.objects.all().delete()
        Usage.objects.all().delete()
    for held in ("images", "books"):
        shutil.rmtree(Path(settings.DATA_DIR) / held, ignore_errors=True)
