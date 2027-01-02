"""Items: the lists, an open one, what the owner does with them, and pages saved by address."""

import re
from collections.abc import Iterable
from datetime import datetime
from typing import Any, Literal
from urllib.parse import urlencode

from django.db import transaction
from django.db.models.functions import Coalesce, Left
from django.http import Http404, HttpRequest
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Router, Schema, Status
from procrastinate.exceptions import AlreadyEnqueued

from account.auth import Open
from reader import (
    activity,
    blocks,
    code,
    feeds,
    icons,
    links,
    mutes,
    pages,
    search,
    stories,
    tasks,
    transcripts,
    worth,
)
from reader.api.highlights import HighlightPlace
from reader.api.shapes import Block, Comment, Error, SourceCode
from reader.models import FINISHED, Item, Source, begun, reply_key

router = Router(tags=["reader"], auth=Open())


class PageIn(Schema):
    url: str = Field(max_length=1000)
    # The list the page lands on: Read later, as a pasted address does, or Saved.
    to: Literal["later", "saved"] = "later"


class PreviewIn(Schema):
    url: str = Field(max_length=1000)


class Found(Schema):
    """Where a search matched: some words of the text, and which of them are the match."""

    text: str
    # The match within `text`, counted as JavaScript counts characters.
    start: int
    end: int
    # Whether the words are a reply's, not the item's own.
    reply: bool


class AlsoOut(Schema):
    """Another place the same story is in: a copy of it, or a newsletter that links to it."""

    id: int
    source: SourceCode
    title: str
    origin: str
    icon: str | None
    published_at: datetime
    minutes: int


class ItemOut(Schema):
    """An item as a row in a list."""

    id: int
    # The owner's tags for it, by name.
    tags: list[str]
    source: SourceCode
    title: str
    # Where it came from: the feed, subreddit, channel or account.
    origin: str
    # A secondary line such as "video 18:24". Often empty.
    sub: str
    replies: int
    published_at: datetime
    # How long it is: its words (the replies of a discussion count), and the minutes they take
    # an average reader.
    words: int
    minutes: int
    # How far the owner has read, from 0 to 1 of the way down.
    progress: float
    # When the owner last got further in it, as near as is known.
    reached_at: datetime | None = None
    # The first words of its own text, for the line under its title in a list: of what is
    # read (an email, a feed's article, a saved page). Empty for every other source.
    opening: str
    # In a search: the words round where it matched in the item's text or in a reply, when
    # the title does not show the match. Null otherwise.
    match: Found | None = None
    unread: bool
    # When it was saved or queued for later; null if it is not.
    saved_at: datetime | None
    later_at: datetime | None
    media: Literal["Video", "Image"] | None
    # Where its still or picture is, at Munim, for the small box in a row. Null if it has none.
    thumb: str | None
    # Where the icon of the site it came from is, at Munim. Null for a source with no one site.
    icon: str | None
    # What it can be muted by, besides words in its title: who posted it, and the site it leads
    # to. Each is empty where there is no such thing to mute. They have defaults so that an item
    # an iPhone kept before there were mutes can still be read there.
    by: str = ""
    site: str = ""
    # The other places its story is in (`stories.py`). Said of an open item and in the Stream,
    # where those have no row of their own; null where it was not looked for, as in the answer
    # to a change.
    also: list[AlsoOut] | None = None
    # What a model said when the owner asked if it is worth reading ("Skim it"). Empty if they
    # have not asked.
    verdict: str = ""
    # The picture that stands for it on Today, whatever kind of item it is: its own first one,
    # or the one its page publishes for link previews, if that was looked for. Null for none.
    picture: str | None = None


class LinkOut(Schema):
    """A page the item links to, as a link to it is shown."""

    href: str
    # What the page is called, or empty if that is not known (yet, or at all).
    title: str
    # Where the browser asks Munim for the icon of the page's site.
    icon: str


class PageOut(Schema):
    """A page a Hacker News post links to, with its article to read under the post."""

    href: str
    # What the page is called, or empty if it does not say.
    title: str
    # The site it is on, to say where the words are from.
    site: str
    # Its article, without pictures.
    blocks: list[Block]


class PreviewOut(Schema):
    """A page as it would be kept, to be read before it is kept or not."""

    page: PageOut
    words: int
    minutes: int
    # Where the browser asks Munim for the icon of the page's site.
    icon: str


class ContentsLine(Schema):
    """One line of an item's contents: a heading of its own text."""

    text: str
    # Under the heading before it, as a section within a chapter is.
    sub: bool
    # The unit of the item's text it is, which is where pressing it leads.
    unit: int
    # How far down the text it is, from 0 to 1.
    at: float


class TranscriptWhy(Schema):
    """Why a video has no transcript, as the apps show it beside the button that gets one."""

    head: str
    text: str
    # Whether `text` is a model's words, which have the AI badge, and not a rule of Munim's.
    judged: bool


class ItemDetail(ItemOut):
    """An item opened: its own page's address, its text as blocks, and its replies."""

    # Empty if the source gave none.
    url: str
    blocks: list[Block]
    comments: list[Comment]
    highlights: list[HighlightPlace]
    # When it was opened from a search: for each word searched for, in order, the words in
    # this item's text that match it ("movement" may be "movements" here). Empty otherwise.
    found: list[list[str]]
    # The pages its text and replies link to, each once. While `links_pending`, the worker is
    # still looking some of them up, and asking again will have more titles.
    links: list[LinkOut]
    links_pending: bool
    # For a Hacker News post: the first few pages its own text links to, each with its article,
    # which the apps show folded under the post. They come as the links' titles do: while
    # `links_pending`, some may still be on their way. Empty for anything else.
    pages: list[PageOut]
    # How many of those pages have not been looked at yet: the apps show that many places
    # being filled, so that the owner knows something is coming (owner's request, 2026-12-07).
    # A page that was looked at and has no article is not counted: nothing will come of it.
    pages_pending: int
    # The headings of its text, to move by, if it has enough of them to need a list. Else empty.
    contents: list[ContentsLine]
    # For a video with a long description: how many of the blocks after its player are that
    # description. The apps show four lines of it until asked for the rest, so that what was
    # said in the video (its transcript, which follows) is not pages below. Otherwise 0.
    described: int
    # For a video, where its transcript stands: `kept` (it is in the blocks), `missing` (never
    # fetched: a long video's is fetched only when asked for), `asked` (being fetched now, so
    # ask for the item again), `empty` (YouTube has none) or `failed` (it could not be
    # fetched; the activity log says why). Null for anything that is not a video.
    transcript: Literal["kept", "missing", "asked", "empty", "failed"] | None
    # Why it is `missing`. Null for the rest.
    transcript_why: TranscriptWhy | None = None


class ItemPatch(Schema):
    """What to change. Anything left out stays as it is."""

    read: bool | None = None
    saved: bool | None = None
    later: bool | None = None
    # How far down the owner has read, from 0 to 1.
    progress: float | None = Field(default=None, ge=0, le=1)
    # Show it although something the owner muted matches it.
    unmuted: bool | None = None


class ReadIn(Schema):
    """Which items to mark read, or unread. With `ids`, those. Without, every item of a list
    that is not yet so: a source's, a feed's, a tag's, or with none of them everything."""

    ids: list[int] | None = None
    source: SourceCode | None = None
    feed: int | None = None
    tag: str | None = None
    read: bool = True


class ReadOut(Schema):
    # The items that were changed, which is what taking it back names.
    ids: list[int]


def _thumb(item: Item) -> str | None:
    """The item's first picture, for a video or an image post. It is asked for from this server
    like any picture in an item.

    shortcut: the full-size still, shown small; keep a small one too if lists get slow to load.
    """
    return _picture(item) if item.media else None


def _picture(item: Item) -> str | None:
    """The first picture an item has, whatever kind of item it is: an article's as well as a
    video's still."""
    return f"/api/items/{item.pk}/images/0" if item.pictured else None


# What is read and has no discussion: a row of these says how its text begins (owner's request,
# 2026-12-09). A post's row has its replies to say, and a video its still.
_READ = (Source.NEWSLETTER, Source.RSS, Source.WEB)


def _stands_for(item: Item) -> str | None:
    """Its own picture, or failing that the one its page publishes for link previews."""
    return _picture(item) or (f"/api/items/{item.pk}/preview" if item.preview else None)


def _row(item: Item) -> dict[str, Any]:
    return {
        "icon": icons.address_of(item),
        "by": mutes.by_of(item),
        "site": mutes.site_for(item),
        "id": item.pk,
        "source": item.source,
        "title": item.title,
        # A feed article follows its feed's title, so a renamed feed renames its articles.
        "origin": item.feed.title if item.feed else item.origin,
        "sub": item.sub,
        "opening": _opening(item) if item.source in _READ else "",
        "replies": item.replies,
        "published_at": item.published_at,
        "words": item.words,
        "minutes": feeds.minutes_of(item.words),
        "progress": item.progress,
        "reached_at": item.reached_at or item.read_at,
        "unread": item.read_at is None,
        "saved_at": item.saved_at,
        "later_at": item.later_at,
        "media": item.media or None,
        "thumb": _thumb(item),
        "picture": _stands_for(item),
        # From what was fetched with the row, where a list asked for them all at once.
        "tags": sorted(tag.name for tag in item.tags.all()),
        "verdict": worth.VERDICTS.get(item.worth.verdict, "") if hasattr(item, "worth") else "",
    }


def _also(ids: Iterable[int]) -> dict[int, dict[str, Any]]:
    """These items as the other places of a story, by their number."""
    items = Item.objects.filter(pk__in=ids).select_related("feed")
    return {
        item.pk: {
            "id": item.pk,
            "source": item.source,
            "title": item.title,
            "origin": item.feed.title if item.feed else item.origin,
            "icon": icons.address_of(item),
            "published_at": item.published_at,
            "minutes": feeds.minutes_of(item.words),
        }
        for item in items.defer("comments", "search", "folded", "blocks", "body", "said")
    }


@router.post("/pages", response={201: ItemOut, 422: Error})
def save_page(request: HttpRequest, body: PageIn) -> Status[dict[str, Any]] | Status[Error]:
    """Fetches the page inside the request, as adding a feed does, and keeps it only if it
    has text. Nothing is stored for a page that could not be read. It lands on Read later, or
    among the saved when `to` says so: a link in an item can be kept either way."""
    try:
        saved = pages.save(body.url, saved=body.to == "saved")
    except feeds.FeedProblem as problem:
        activity.note(Source.WEB, feeds.with_scheme(body.url), problem=str(problem))
        return Status(422, Error(detail=str(problem)))
    activity.note(Source.WEB, saved.url or body.url, found=1)
    if body.to == "saved":
        # What is saved is kept whole, as when an item is marked saved.
        tasks.keep_pictures.defer(item_id=saved.pk)
    return Status(201, _row(saved))


@router.post("/pages/preview", response={200: PreviewOut, 422: Error})
def preview_page(request: HttpRequest, body: PreviewIn) -> dict[str, Any] | Status[Error]:
    """A page's article, to read before deciding whether to keep it (owner's request,
    2026-12-07). It is fetched inside the request and cleaned as a saved page is, and nothing
    is stored but the page as it was fetched, held for a day so that keeping it does not fetch
    it again. A page that is kept already, or whose article is kept under a post that links to
    it, is shown from what is kept and not fetched."""
    try:
        url = pages.address_of(body.url)
        held = pages.held(url)
        item = pages.kept(url)
        # As the post has it, which may be with the place in the page it points at.
        linked = [] if item or held else links.kept_of([feeds.with_scheme(body.url), url])
        page = None if linked else pages.read(url, hold=True)
    except feeds.FeedProblem as problem:
        activity.note(Source.WEB, feeds.with_scheme(body.url), problem=str(problem))
        return Status(422, Error(detail=str(problem)))
    icon = f"/api/pages/icon?{urlencode({'url': url})}"
    if page is None:
        said = blocks.text_of(linked[0]["blocks"])  # type: ignore[arg-type]
        shown = code.coloured(linked[0]["blocks"])  # type: ignore[arg-type]
        title, site = linked[0]["title"], linked[0]["site"]
    elif page.pk:
        said, shown, title, site = page.body, _shown(page), page.title, page.origin
        icon = f"/api/items/{page.pk}/icon"
    else:
        if not held:
            activity.note(Source.WEB, f"Preview of {url}")
        # Its pictures are asked of this server, as an item's are, while the page is held.
        shown, pictures = [], 0
        for block in page.blocks:
            if block["type"] in ("image", "video"):
                at = urlencode({"url": url})
                block = {**block, "src": f"/api/pages/images/{pictures}?{at}"}
                pictures += 1
            shown.append(block)
        said, shown, title, site = page.body, code.coloured(shown), page.title, page.origin
    return {
        "page": {"href": url, "title": title, "site": site, "blocks": shown},
        "words": len(said.split()),
        "minutes": feeds.minutes(said),
        "icon": icon,
    }


class ReplyPatch(Schema):
    folded: bool


@router.patch("/items/{item_id}/replies/{index}", response={204: None})
def fold_reply(request: HttpRequest, item_id: int, index: int, body: ReplyPatch) -> Status[None]:
    """Folds a reply, or unfolds it. Folds of replies that are no longer there are dropped.

    shortcut: the reply is named by its place in the thread as the browser last saw it. If the
    thread was fetched again in between, another reply is folded, which the owner sees at once
    and can undo; send the reply's key instead if that ever bites.
    """
    item = get_object_or_404(Item, pk=item_id)
    if not 0 <= index < len(item.comments):
        raise Http404
    key = reply_key(item.comments[index])
    here = {reply_key(reply) for reply in item.comments} - {key}
    item.folded = [k for k in item.folded if k in here] + ([key] if body.folded else [])
    item.save(update_fields=["folded"])
    return Status(204, None)


@router.post("/items/read", response=ReadOut)
def mark_read(request: HttpRequest, body: ReadIn) -> ReadOut:
    """Marks many items read at once: the ones named, or a whole list, the items it has not
    shown yet included. It says which it changed, so that naming those with `read` false takes
    exactly this back and nothing the owner had read before. (It stands before the routes for
    one item, whose address would otherwise take "read" for an item's number.)"""
    items = Item.objects.filter(read_at__isnull=body.read)
    if body.ids is not None:
        # A row stands for its story. Taking it back names each item, so it adds none.
        items = items.filter(pk__in=stories.with_copies(body.ids) if body.read else body.ids)
    if body.source is not None:
        items = items.filter(source=body.source)
    if body.feed is not None:
        items = items.filter(feed_id=body.feed)
    if body.tag is not None:
        items = items.filter(tags__name=body.tag)
    if body.ids is None:
        # A list is what it shows: what is muted is not read by the way.
        items = mutes.visible(items)
    ids = list(items.values_list("pk", flat=True))
    Item.objects.filter(pk__in=ids).update(read_at=timezone.now() if body.read else None)
    return ReadOut(ids=ids)


@router.delete("/items/{item_id}", response={204: None})
def remove_page(request: HttpRequest, item_id: int) -> Status[None]:
    """Removes a page the owner saved or an email that arrived, with its highlights and watch
    matches. Nothing else can be removed: every other item belongs to its source.

    shortcut: pictures already kept for it stay in the data folder; sweep them if it grows.
    """
    get_object_or_404(Item, pk=item_id, source__in=(Source.WEB, Source.NEWSLETTER)).delete()
    return Status(204, None)


# shortcut: a list is capped rather than paged, add paging when a stream outgrows the cap.
MAX_ITEMS = 200
# How much of a text a list reads to say how it begins: an opening is 180 characters, after a
# title and any addresses.
STARTS = 2000


# The most a list ever holds, however much is asked for.
MOST_ITEMS = 2000


@router.get("/items", response=list[ItemOut])
def list_items(
    request: HttpRequest,
    show: Literal["all", "unread", "saved", "later", "started", "begun"] = "all",
    source: SourceCode | None = None,
    feed: int | None = None,
    tag: str | None = None,
    q: str = "",
    limit: int = MAX_ITEMS,
) -> list[ItemOut]:
    """Items, newest first. Saved and queued lists are ordered by when that was done, and the
    started (begun and not finished) with the nearest to its end first; `begun` is the same
    ones with the last read first. At most `limit` come
    back: a list that is exactly that long may have more, which a larger `limit` asks for."""
    # A row shows none of an item's replies; left in, they are most of what is read from
    # the database (a discussion's is hundreds of kilobytes).
    items = (
        Item.objects.select_related("feed", "worth")
        .prefetch_related("tags")
        .defer("comments", "search", "folded", "worth__marks")
    )
    if tag is not None:
        items = items.filter(tags__name=tag)
    if show == "unread":
        items = items.filter(read_at__isnull=True)
    elif show == "saved":
        items = items.filter(saved_at__isnull=False).order_by("-saved_at", "-id")
    elif show == "later":
        items = items.filter(later_at__isnull=False).order_by("-later_at", "-id")
    elif show == "started":
        items = items.filter(begun()).order_by("-progress")
    elif show == "begun":
        items = items.filter(begun()).order_by(
            Coalesce("reached_at", "read_at").desc(nulls_last=True), "-id"
        )
    if source is not None:
        items = items.filter(source=source)
    if feed is not None:
        items = items.filter(feed_id=feed)
    if q.strip():
        together, anywhere = search.matching(q.strip())
        found = items.filter(together)
        if anywhere is not None and not mutes.visible(found).exists():
            found = items.filter(anywhere)
        items = found
    limit = max(1, min(limit, MOST_ITEMS))
    if show in ("all", "unread") and source is None and feed is None and tag is None and not q:
        # The Stream and Today: each story once. One source, feed or tag shows all it has, and
        # so does a search.
        places = stories.folded(mutes.visible(items), limit)
        also = _also(pk for others in places.values() for pk in others)
        # A row says only how a text begins, so only that much of it is read.
        held = (
            items.defer("comments", "search", "folded", "worth__marks", "blocks", "body", "said")
            .annotate(start=Left("body", STARTS))
            .in_bulk(places)
        )
        return [
            ItemOut.model_validate(
                {**_row(held[pk]), "also": [also[one] for one in others if one in also]}
            )
            for pk, others in places.items()
            if pk in held
        ]
    rows = mutes.visible(items)[:limit]
    # A search says where it matched, for a row whose title does not show it.
    return [
        ItemOut.model_validate({**_row(item), "match": search.snippet(item, q)}) for item in rows
    ]


@router.get("/items/{item_id}", response=ItemDetail)
def get_item(request: HttpRequest, item_id: int, q: str = "", keeping: bool = False) -> ItemDetail:
    """One item. With `q`, the search it was opened from, it also says which of its words
    matched, so they can be marked where they are. With `keeping`, it is being fetched to be
    kept on a phone for reading with no connection, not opened by the owner: nothing is looked
    up on its account, since the pages a post links to are fetched only once the owner opens
    the post."""
    item = get_object_or_404(Item.objects.select_related("feed"), pk=item_id)
    hrefs = links.hrefs_of(item)
    titles = links.titles_of(hrefs)
    pages = links.pages_of(item)
    pending = bool(links.unread(hrefs, pages))
    if pending and not keeping:
        # The worker looks them up, a few at a time; one job for an item at a time. In a
        # transaction of its own: if one is already queued the insert fails, and that must not
        # spoil the request's.
        try:
            with transaction.atomic():
                tasks.read_links.configure(queueing_lock=f"links-{item.pk}").defer(item_id=item.pk)
        except AlreadyEnqueued:
            pass
    others = stories.others(item)
    also = _also(others)
    # Validated on the way out: what is stored was written by our own converter, and this
    # checks that it still has the shape the app expects.
    return ItemDetail.model_validate(
        {
            "links": [
                {
                    "href": href,
                    "title": titles.get(href, ""),
                    "icon": f"/api/items/{item.pk}/links/{n}/icon",
                }
                for n, href in enumerate(hrefs)
            ],
            "links_pending": pending,
            "pages": [
                {**page, "blocks": code.coloured(page["blocks"])}  # type: ignore[arg-type]
                for page in links.kept_of(pages)
            ],
            "pages_pending": len(set(links.unread(hrefs, pages)) & set(pages)),
            **_row(item),
            "also": [also[one] for one in others if one in also],
            "url": item.url,
            "blocks": _shown(item),
            "contents": _contents(item),
            "described": _described(item),
            "transcript": _transcript(item),
            "transcript_why": (
                transcripts.why_missing(item) if _transcript(item) == "missing" else None
            ),
            "comments": _comments(item),
            "highlights": list(item.highlights.all()),
            "found": search.found_words(item, q.strip()) if q.strip() else [],
        }
    )


def _age(at: datetime, now: datetime) -> str:
    """ "45m", "3h", "2d": the same short ages the app shows on its rows."""
    minutes = max(0, int((now - at).total_seconds() // 60))
    if minutes < 60:
        return f"{minutes}m"
    if minutes < 60 * 24:
        return f"{minutes // 60}h"
    return f"{minutes // (60 * 24)}d"


def _comments(item: Item) -> list[dict[str, Any]]:
    now = timezone.now()
    folded = set(item.folded)
    return [
        {
            "folded": reply_key(comment) in folded,
            "who": comment["who"],
            "meta": _age(datetime.fromisoformat(comment["at"]), now),
            "depth": comment["depth"],
            # Images reach the browser only through this server, and replies have none.
            "blocks": code.coloured(
                [block for block in comment["blocks"] if block["type"] != "image"]
            ),
        }
        for comment in item.comments
    ]


def _video(item: Item) -> bool:
    return item.source == Source.YOUTUBE and bool(item.blocks) and item.blocks[0]["type"] == "video"


def _transcript(item: Item) -> str | None:
    """Where a video's transcript stands, in the words the apps are given."""
    said = {"kept": "kept", "ask": "asked", "none": "empty", "fail": "failed"}
    return said.get(item.transcript, "missing") if _video(item) else None


@router.post("/items/{item_id}/transcript", response={200: ItemDetail, 404: Error})
def ask_for_transcript(request: HttpRequest, item_id: int) -> ItemDetail | Status[Error]:
    """Asks for a video's transcript, which the worker then fetches: the item is answered
    as it now stands, `asked`, and says `kept`, `empty` or `failed` when asked for again a
    little later. A video that has its transcript is left as it is."""
    item = get_object_or_404(Item, pk=item_id)
    if not _video(item):
        return Status(404, Error(detail="Only a video has a transcript."))
    if item.transcript != "kept":
        Item.objects.filter(pk=item.pk).update(transcript="ask")
        try:
            with transaction.atomic():
                tasks.read_transcript.configure(queueing_lock=f"transcript-{item.pk}").defer(
                    item_id=item.pk
                )
        except AlreadyEnqueued:
            pass
    return get_item(request, item_id)


# A description of more than this is shown folded: lines as its writer broke them, or letters.
FOLD_LINES = 4


FOLD_LETTERS = 320


# Fewer headings than this are seen at a glance: a list of them would only be in the way.
FEWEST_HEADINGS = 3


def _contents(item: Item) -> list[dict[str, Any]]:
    """An item's own headings, to move by (owner's request, mocked and approved 2026-12-10, both
    apps): each with the unit it is, so that pressing it leads where a link within the page
    does, and how far down the text it is, by the letters before it. The smallest level found
    is the chapters'; anything under it is a section. Nothing is stored: it is read from the
    blocks when an item is opened, so a page cleaned better needs no migration."""
    found, units, letters = [], 0, 0
    for block in item.blocks:
        runs = blocks.runs_of(block)
        words = " ".join(blocks.text_of([block]).split()) if block["type"] == "heading" else ""
        if words:
            found.append((words, block.get("level") or 2, units, letters))
        units += len(runs)
        letters += sum(len(span["text"]) for run in runs for span in run)
    if len(found) < FEWEST_HEADINGS:
        return []
    top = min(level for _, level, _, _ in found)
    return [
        {"text": words[:200], "sub": level > top, "unit": unit, "at": round(before / letters, 3)}
        for words, level, unit, before in found
    ]


def _described(item: Item) -> int:
    """How many blocks after a video's player are its description, if that is long enough to
    fold (owner's request, 2026-12-06). It runs to the transcript's heading: a description is
    plain text, which has no headings of its own."""
    text = item.blocks
    if item.source != Source.YOUTUBE or not text or text[0]["type"] != "video":
        return 0
    about = text[1:]
    count = next((n for n, block in enumerate(about) if block["type"] == "heading"), len(about))
    said = [blocks.text_of([block]) for block in about[:count]]
    long = sum(len(one) for one in said) > FOLD_LETTERS
    return count if long or sum(one.count("\n") + 1 for one in said) > FOLD_LINES else 0


def _shown(item: Item) -> list[dict[str, Any]]:
    """The item's blocks as the browser gets them: each picture's address is Munim's own, so the
    browser asks this server for it and never the publisher."""
    shown, images = [], 0
    for block in blocks.within(item.blocks, item.url):
        if block["type"] in ("image", "video"):
            block = {**block, "src": f"/api/items/{item.pk}/images/{images}"}
            images += 1
        shown.append(block)
    return code.coloured(shown)


@router.patch("/items/{item_id}", response=ItemOut)
def change_item(request: HttpRequest, item_id: int, body: ItemPatch) -> ItemOut:
    """Marks an item read or unread, saved or not, queued for later or not, and notes how far
    the owner has read."""
    item = get_object_or_404(Item.objects.select_related("feed"), pk=item_id)
    now = timezone.now()
    changed = []
    for wanted, field in (
        (body.read, "read_at"),
        (body.saved, "saved_at"),
        (body.later, "later_at"),
    ):
        # Asking for what is already so changes nothing, so "saved at" keeps its first time.
        if wanted is not None and wanted != (getattr(item, field) is not None):
            setattr(item, field, now if wanted else None)
            changed.append(field)
            if wanted and field == "saved_at":
                # What is saved is kept whole: the worker fetches its pictures, even ones
                # that were never shown.
                tasks.keep_pictures.defer(item_id=item.pk)
    if body.progress is not None:
        # Taken for read by further reading alone: not by marking it finished, or undoing that.
        if item.progress < body.progress < FINISHED:
            item.reached_at = now
            changed.append("reached_at")
        item.progress = body.progress
        changed.append("progress")
    if body.unmuted is not None:
        item.unmuted = body.unmuted
        changed.append("unmuted")
    # Only the marks: a discussion's row is hundreds of kilobytes to write back whole.
    item.save(update_fields=changed)
    if body.read and "read_at" in changed:
        # Read once: the copies of its story are read with it.
        copies = stories.with_copies([item.pk])
        Item.objects.filter(pk__in=copies, read_at=None).update(read_at=now)
    return ItemOut(**_row(item))


def _opening(item: Item, limit: int = 180) -> str:
    """The first words of an item's own text, to say under its title what it is. They are the
    item's, never a model's."""
    # An address is not a description: a story that is only a link has no words of its own.
    # A list reads only the start of it.
    start: str | None = getattr(item, "start", None)
    body = item.body if start is None else start
    words = " ".join(re.sub(r"https?://\S+", "", body).split())
    # A post's title is the start of its text: the line goes on from where the title stops.
    head = item.title.rstrip("…").strip()
    if head and words.startswith(head):
        words = words[len(head) :].lstrip(" .,:;!?…")
    return words if len(words) <= limit else words[:limit].rsplit(" ", 1)[0] + "…"
