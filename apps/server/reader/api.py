"""The reader's API: feeds, and the items in the stream."""

import math
import re
import secrets
from collections.abc import Iterable
from datetime import date, datetime, timedelta
from typing import Annotated, Any, Literal
from urllib.parse import urlencode, urlsplit
from zoneinfo import available_timezones

import httpx
from django.conf import settings
from django.db import transaction
from django.db.models import Count, Max, Q, QuerySet
from django.db.models.functions import Coalesce
from django.http import Http404, HttpRequest, HttpResponse, HttpResponseRedirect
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Query, Router, Schema, Status
from procrastinate.contrib.django.models import ProcrastinateJob
from procrastinate.exceptions import AlreadyEnqueued

from account import push
from account.auth import Open
from account.models import Device, Preferences
from ai.models import Feature, Usage
from reader import (
    activity,
    ask,
    blocks,
    books,
    code,
    digest,
    facts,
    feeds,
    highlights,
    icons,
    images,
    links,
    mutes,
    newsletters,
    notify,
    pages,
    previews,
    search,
    stories,
    suggest,
    tags,
    tasks,
    watches,
    worth,
    x,
    youtube,
)
from reader.models import (
    FINISHED,
    STARTED,
    Activity,
    Ask,
    Book,
    Connection,
    Digest,
    FactCheck,
    Feed,
    Highlight,
    Item,
    Match,
    Mute,
    Notify,
    Sender,
    Source,
    Watch,
    Worth,
    reply_key,
)

router = Router(tags=["reader"], auth=Open())


class Error(Schema):
    detail: str


class FeedIn(Schema):
    url: str = Field(max_length=1000)


class SuggestedPage(Schema):
    id: int
    title: str
    # When it was saved.
    at: datetime


class SuggestionOut(Schema):
    """A site the owner saved pages from and does not follow."""

    host: str
    # The pages that led to it, the latest first.
    pages: list[SuggestedPage]


class TopicIn(Schema):
    q: str = Field(max_length=100)


class FoundSite(Schema):
    """A feed about a topic, as Feedly's directory of feeds lists it."""

    # The feed's own address, which following it asks for.
    feed: str
    title: str
    # The site it is of.
    host: str
    # What it says of itself. Often empty.
    about: str
    # How many follow it in that directory.
    followers: int


class PassedIn(Schema):
    host: str = Field(max_length=253)
    passed: bool = True


class PageIn(Schema):
    url: str = Field(max_length=1000)
    # The list the page lands on: Read later, as a pasted address does, or Saved.
    to: Literal["later", "saved"] = "later"


class PreviewIn(Schema):
    url: str = Field(max_length=1000)


class FeedOut(Schema):
    id: int
    title: str
    url: str
    articles: int
    # How many of those the owner saved, queued or highlighted: they stay if the feed is removed.
    kept: int
    # Why the last fetch failed, or empty.
    problem: str
    # When it was last fetched, whether or not that worked. Null until the first fetch.
    fetched_at: datetime | None


SourceCode = Literal["X", "HN", "YT", "RSS", "WEB", "NL"]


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


class Span(Schema):
    """A run of text with the same look."""

    text: str
    marks: list[Literal["bold", "italic", "code"]] = []
    # Where it links to, if it is a link.
    href: str | None = None
    # The unit of the item's own text it leads to, if it is a link to another place in the
    # same page (`blocks.within`). It then has no `href`.
    to: int | None = None


class Paragraph(Schema):
    type: Literal["paragraph"]
    spans: list[Span]


class Heading(Schema):
    type: Literal["heading"]
    level: Literal[2, 3]
    spans: list[Span]


class Quote(Schema):
    type: Literal["quote"]
    spans: list[Span]


class ListBlock(Schema):
    type: Literal["list"]
    ordered: bool
    items: list[list[Span]]


class Table(Schema):
    """A table of words and numbers. Each cell is a unit of the text, row by row."""

    type: Literal["table"]
    # Whether its first row is the columns' headings.
    head: bool
    # Every row has as many cells as the first. A cell may be empty.
    rows: list[list[list[Span]]]


class CodePart(Schema):
    text: str
    # What it is, for its colour: a keyword, a string, a comment, a number, a name (of a
    # function, a class, a tag), or nothing in particular.
    kind: Literal["keyword", "string", "comment", "number", "name", ""]


class Code(Schema):
    type: Literal["code"]
    text: str
    # The language it is written in, by its own name ("Python"), told from the code itself
    # when the item is sent (`reader/code.py`); empty if it cannot be told.
    lang: str = ""
    # The same text cut into its parts, in order, for colouring. Empty if the language is not
    # known: then the text is drawn as it is.
    parts: list[CodePart] = []


class Image(Schema):
    type: Literal["image"]
    src: str
    alt: str


class Video(Schema):
    """A video that can be played where it is, in its source's own player. Until the owner
    plays it only the still is shown, and that comes through Munim like any picture."""

    type: Literal["video"]
    # The still, and what the video is called.
    src: str
    alt: str
    # The video's id at YouTube. The app builds the player's address from it, so it is checked.
    video: str = Field(pattern=r"^[A-Za-z0-9_-]{4,32}$")


Block = Annotated[
    Paragraph | Heading | Quote | ListBlock | Table | Code | Image | Video,
    Field(discriminator="type"),
]


class Comment(Schema):
    who: str
    # A secondary line such as its age: "3h".
    meta: str
    # Nesting level, 0 for a top-level reply.
    depth: int
    blocks: list[Block]
    # Whether the owner folded it. The browser then hides it and the replies under it.
    folded: bool


MarkKind = Literal["highlight", "underline", "circle", "bar", "picture", "note"]
NoteHow = Literal["typed", "written", "spoken"]
Colour = Literal["amber", "blue", "red", "violet"]
DigestKind = Literal["daily", "weekly"]
# Where a line goes, as x and y in turn. The most a line and a drawing may have is far more than
# a hand draws, and keeps one highlight from being megabytes.
Points = Annotated[
    list[Annotated[float, Field(ge=-10_000, le=10_000, allow_inf_nan=False)]],
    Field(min_length=2, max_length=4000),
]
_Lines = Annotated[int, Field(ge=0, le=1000)]


class Stroke(Schema):
    """A line the owner drew with a Pencil on words or on a picture. Its points are placed
    within the box round its words, or the picture's own: 0 to 1 across and 0 to 1 down."""

    points: Points
    # The words it was drawn on, as characters of the unit, and how many lines they took up: on
    # another number of lines the shape no longer fits, and is drawn neatly instead.
    start: int = Field(0, ge=0)
    end: int = Field(0, ge=0)
    lines: _Lines = 0
    # Drawn with the highlighter, which is broad and seen through.
    broad: bool = False


class Ink(Schema):
    """A handwritten note: the size it was written at, and its lines. With no lines it is none:
    sent so, it takes the handwriting away (the iPad's client cannot send a null)."""

    width: float = Field(gt=0, le=2000, allow_inf_nan=False)
    height: float = Field(gt=0, le=10_000, allow_inf_nan=False)
    lines: list[Points] = Field(max_length=1500)
    # How much it is tidied where the iPad shows it: each note keeps what was chosen for it.
    tidy: Literal["off", "light", "medium", "strong", "neat"] = "off"


class HighlightPlace(Schema):
    """A highlight as the text it is in needs it: where it is, how it is marked, and its note.
    An iPhone keeps items offline, so whatever is added here has a default."""

    id: int
    # Null for the item's own text, or the number of the reply it is in.
    reply: int | None
    # Which run of text there (paragraph, heading, list item), and the characters within it. For
    # a drawing on a picture, the picture's number in its address.
    unit: int
    start: int
    end: int
    # The unit it ends in, if that is a later one: `end` is counted there.
    end_unit: int | None = None
    # Its words; those of several units are on a line each.
    quote: str
    kind: MarkKind = "highlight"
    strokes: list[Stroke] = []
    note: str = ""
    how: NoteHow = "typed"
    ink: Ink | None = None
    colour: Colour = "amber"


Strokes = Annotated[list[Stroke], Field(max_length=300)]


def _nothing(place: "HighlightIn | FactIn | Highlight") -> bool:
    """Whether a place has no characters in it. One that ends in a later unit has some."""
    if place.end_unit is None:
        return place.end <= place.start
    return place.end_unit <= place.unit


_Note = Annotated[str, Field(max_length=2000)]


class HighlightIn(Schema):
    reply: int | None = Field(None, ge=0)
    unit: int = Field(ge=0)
    start: int = Field(ge=0)
    end: int = Field(gt=0)
    end_unit: int | None = Field(None, ge=0)
    # Empty only for a drawing on a picture.
    quote: str = Field(max_length=5000)
    kind: MarkKind = "highlight"
    strokes: Strokes = []
    note: _Note = ""
    how: NoteHow = "typed"
    ink: Ink | None = None
    colour: Colour = "amber"


class HighlightOut(HighlightPlace):
    """A highlight in the list of them all, with what it was taken from."""

    created_at: datetime
    # The owner's tags for the highlight itself, by name.
    tags: list[str]
    # One of these: the item it is in, the question whose answer it is in, the digest or the book.
    item_id: int | None
    ask_id: int | None
    digest_id: int | None = None
    digest_kind: DigestKind | None = None
    digest_day: date | None = None
    book_id: int | None = None
    # In a book, the letters before it, which its page is told from.
    at: int | None = None
    # The picture it is drawn on.
    picture: str | None = None
    # Null for a passage of an answer or a digest, which is told by its question or its day, and
    # for one of a book.
    source: SourceCode | None
    title: str
    origin: str
    icon: str | None


class HighlightChange(Schema):
    """What to change of a highlight: what is left out stays."""

    note: _Note | None = None
    how: NoteHow | None = None
    # Null, or one with no lines, takes the handwriting away.
    ink: Ink | None = None
    # Its lines and the words they are on, all together: one more was drawn, or one rubbed out.
    strokes: Strokes | None = None
    start: int | None = Field(None, ge=0)
    end: int | None = Field(None, gt=0)
    quote: str | None = Field(None, max_length=5000)
    colour: Colour | None = None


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


class ConnectionOut(Schema):
    """A source that is switched on as a whole."""

    enabled: bool
    # When it was last fetched; null if it never has been.
    synced_at: datetime | None
    # Why the last fetch failed, or empty.
    problem: str


class ConnectionIn(Schema):
    enabled: bool


class YouTubeOut(Schema):
    """Where the YouTube connection stands. Nothing here is a secret."""

    # The Google Cloud project's client ID and secret have been given.
    configured: bool
    # The owner has signed in to Google, and Munim holds lasting access.
    connected: bool
    # Whose account it is, to show.
    account: str
    synced_at: datetime | None
    # Why the last fetch or sign-in failed, or empty.
    problem: str
    # The address Google sends the owner back to after signing in. It must be listed, exactly,
    # in the Google Cloud project; Google accepts only https addresses or this machine.
    redirect_uri: str
    redirect_ok: bool


class YouTubeCredentials(Schema):
    client_id: str = Field(min_length=10, max_length=300)
    client_secret: str = Field(min_length=10, max_length=300)


class Counts(Schema):
    stream: int
    later: int
    saved: int
    highlights: int
    # Matches this week of the watches that are on.
    watches: int
    # Items per source, for every source, including those with none.
    sources: dict[str, int]
    # The same, of what was published in the last day.
    fresh: dict[str, int]
    # How many sources' latest look went wrong.
    problems: int
    books: int = 0
    # Begun and not finished, books among them.
    begun: int = 0
    # The highlights in books, which `highlights` leaves out: see `list_highlights`.
    book_highlights: int = 0


def _thumb(item: Item) -> str | None:
    """The item's first picture, for a video or an image post. It is asked for from this server
    like any picture in an item.

    shortcut: the full-size still, shown small; keep a small one too if lists get slow to load.
    """
    return _picture(item) if item.media else None


def _picture(item: Item) -> str | None:
    """The first picture an item has, whatever kind of item it is: an article's as well as a
    video's still."""
    pictures = (b for b in item.blocks if b["type"] in ("image", "video") and b.get("src"))
    return f"/api/items/{item.pk}/images/0" if next(pictures, None) else None


# What is read and has no discussion: a row of these says how its text begins (owner's request,
# 2026-12-09). A post's row has its replies to say, and a video its still.
_READ = (Source.NEWSLETTER, Source.RSS, Source.WEB)


def _stands_for(item: Item) -> str | None:
    """Its own picture, or failing that the one its page publishes for link previews."""
    return _picture(item) or (f"/api/items/{item.pk}/preview" if item.preview else None)


# How many words items have, by their number and the length of their texts. A list has two hundred
# of them, and counting the words of each anew was most of the time it took (2026-12-28).
_LENGTHS: dict[tuple[int, int, int], int] = {}


def _words(item: Item) -> int:
    """The words of an item and its discussion, which is read too: it counts towards the time."""
    key = (item.pk, len(item.body), len(item.said))
    if (words := _LENGTHS.get(key)) is None:
        if len(_LENGTHS) >= 5000:
            _LENGTHS.clear()
        words = _LENGTHS[key] = len(item.body.split()) + len(item.said.split())
    return words


def _row(item: Item) -> dict[str, Any]:
    words = _words(item)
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
        "words": words,
        "minutes": feeds.minutes_of(words),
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
            "minutes": feeds.minutes_of(_words(item)),
        }
        for item in items.defer("comments", "search", "folded", "blocks")
    }


# An article the owner has done something with. These outlive their feed.
_KEPT = (
    Q(saved_at__isnull=False)
    | Q(later_at__isnull=False)
    | Q(highlights__isnull=False)
    | Q(tags__isnull=False)
)


# The same, counted from a feed: how many articles it has, and how many of them are kept.
_COUNTED = Feed.objects.annotate(
    articles=Count("items", distinct=True),
    kept=Count(
        "items",
        distinct=True,
        filter=Q(items__saved_at__isnull=False)
        | Q(items__later_at__isnull=False)
        | Q(items__highlights__isnull=False)
        | Q(items__tags__isnull=False),
    ),
)


def _feed_out(feed: Feed) -> FeedOut:
    counted = _COUNTED.get(pk=feed.pk) if not hasattr(feed, "kept") else feed
    return FeedOut(
        id=feed.pk,
        title=feed.title,
        url=feed.url,
        articles=counted.articles,  # type: ignore[attr-defined]
        kept=counted.kept,  # type: ignore[attr-defined]
        problem=feed.problem,
        fetched_at=feed.fetched_at,
    )


@router.get("/feeds", response=list[FeedOut])
def list_feeds(request: HttpRequest) -> list[FeedOut]:
    return [_feed_out(feed) for feed in _COUNTED.all()]


@router.delete("/feeds/{feed_id}", response={204: None})
def remove_feed(request: HttpRequest, feed_id: int) -> Status[None]:
    """Stops following a feed. Articles the owner saved, queued or highlighted stay, under the
    feed's name; the rest go with it."""
    with transaction.atomic():
        feed = Feed.objects.select_for_update().filter(pk=feed_id).first()
        if feed is None:
            return Status(204, None)
        for item in feed.items.filter(_KEPT).distinct():
            item.feed = None
            item.origin = feed.title[:300]
            # Its own identifier was only unique within the feed.
            item.guid = f"{feed.url} {item.guid}"[:1000]
            item.save(update_fields=["feed", "origin", "guid"])
        feed.delete()
    return Status(204, None)


@router.get("/suggestions", response=list[SuggestionOut])
def list_suggestions(request: HttpRequest) -> list[dict[str, Any]]:
    """Sites worth following, from the pages the owner saved. Nothing is fetched for it."""
    return suggest.suggested()


@router.put("/suggestions/passed", response=list[SuggestionOut])
def pass_suggestion(request: HttpRequest, body: PassedIn) -> list[dict[str, Any]]:
    """Never suggests a site again, or takes that back. Answers with the list as it now is."""
    suggest.pass_over(body.host, body.passed)
    return suggest.suggested()


@router.post("/suggestions/search", response={200: list[FoundSite], 422: Error})
def search_suggestions(request: HttpRequest, body: TopicIn) -> list[dict[str, Any]] | Status[Error]:
    """The feeds about a topic that Feedly's directory lists. It asks that directory once,
    inside the request, because the owner asked; it leaves its line in the activity log, and
    nothing of what it finds is kept."""
    topic = " ".join(body.q.split())
    if not topic:
        return Status(422, Error(detail="Type a topic to find feeds for."))
    what = f"Feeds about {topic}"
    try:
        found = suggest.search(topic)
    except feeds.FeedProblem as problem:
        activity.note(Source.RSS, what, problem=str(problem))
        return Status(422, Error(detail=str(problem)))
    # In words: the log's own count is of new items, and a search keeps none.
    activity.note(Source.RSS, f"{what}: {len(found)} found")
    return found


@router.post("/feeds", response={201: FeedOut, 409: Error, 422: Error})
def add_feed(request: HttpRequest, body: FeedIn) -> Status[FeedOut] | Status[Error]:
    """Fetches the feed first; it is only added if it can be read. The worker keeps it fresh."""
    url = feeds.with_scheme(body.url)
    try:
        fetched = feeds.download(url)
        if fetched is None:
            raise feeds.FeedProblem("The feed's server sent nothing.")
        try:
            parsed = feeds.parse(fetched.content)
        except feeds.FeedProblem:
            # A site's own address was given: the feed it names is the one meant.
            url = feeds.named_in(fetched.content, url)
            fetched = feeds.download(url) if url else None
            if fetched is None:
                raise
            parsed = feeds.parse(fetched.content)
    except feeds.FeedProblem as problem:
        return Status(422, Error(detail=str(problem)))
    if Feed.objects.filter(url=url).exists():
        return Status(409, Error(detail="That feed is already here."))
    feed = Feed(url=url)
    feeds.store(feed, parsed, fetched)
    return Status(201, _feed_out(feed))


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
        items = items.filter(progress__gt=STARTED, progress__lt=FINISHED).order_by("-progress")
    elif show == "begun":
        items = items.filter(progress__gt=STARTED, progress__lt=FINISHED).order_by(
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
        held = items.in_bulk(places)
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


@router.get("/items/{item_id}/images/{index}", include_in_schema=False)
def get_image(request: HttpRequest, item_id: int, index: int) -> HttpResponse:
    """One of an item's images, fetched through this server and kept on disk."""
    item = get_object_or_404(Item, pk=item_id)
    try:
        return _image(images.source_of(item, index))
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


@router.get("/items/{item_id}/preview", include_in_schema=False)
def get_preview(request: HttpRequest, item_id: int) -> HttpResponse:
    """The picture an item's page publishes for link previews, fetched through this server and
    kept on disk like any picture. Only one that was found for the item can be asked for."""
    item = get_object_or_404(Item, pk=item_id)
    try:
        if not item.preview:
            raise images.ImageProblem("There is no such image.")
        return _image(item.preview)
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


def _image(url: str) -> HttpResponse:
    content, kind = images.fetch(url)
    response = HttpResponse(content, content_type=kind)
    # It will not change, so the browser may keep it; but only this browser, not a shared cache.
    response["Cache-Control"] = "private, max-age=31536000, immutable"
    # Belt and braces: served only as the picture it claims to be, and inert if opened directly.
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "default-src 'none'; sandbox"
    return response


def _icon(site: str) -> HttpResponse:
    """A site's icon, fetched through this server and kept on disk."""
    try:
        content, kind = icons.fetch(site)
    except images.ImageProblem as problem:
        response = HttpResponse(str(problem), status=404, content_type="text/plain")
        # The browser need not ask again for every row: the server looks again after a day.
        response["Cache-Control"] = "private, max-age=86400"
        return response
    response = HttpResponse(content, content_type=kind)
    # A site may change its icon, so the browser keeps it for a week, not for ever.
    response["Cache-Control"] = "private, max-age=604800"
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "default-src 'none'; sandbox"
    return response


@router.get("/sources/{source}/icon", include_in_schema=False)
def source_icon(request: HttpRequest, source: Literal["HN", "YT"]) -> HttpResponse:
    return _icon(icons.SITES[source])


@router.get("/items/{item_id}/icon", include_in_schema=False)
def page_icon(request: HttpRequest, item_id: int) -> HttpResponse:
    """The icon of a saved page's site."""
    item = get_object_or_404(Item, pk=item_id, source=Source.WEB)
    site = urlsplit(item.url)
    return _icon(f"{site.scheme}://{site.netloc}/")


@router.get("/pages/icon", include_in_schema=False)
def preview_icon(request: HttpRequest, url: str) -> HttpResponse:
    """The icon of a previewed page's site. Only of a page that is held from a preview, or
    kept under a post that links to it, so this is not a way to have the server ask any site
    for anything."""
    if not (pages.held(url) or links.kept_of([url])):
        return HttpResponse(icons.NONE, status=404, content_type="text/plain")
    return _icon(links.site_of(url))


@router.get("/pages/images/{index}", include_in_schema=False)
def preview_image(request: HttpRequest, index: int, url: str) -> HttpResponse:
    """One of a previewed page's pictures, fetched through this server and kept on disk. Only
    a picture of a page that is held from a preview can be asked for."""
    found = pages.pictures(url)
    try:
        if not 0 <= index < len(found):
            raise images.ImageProblem("There is no such image.")
        return _image(found[index])
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


@router.get("/items/{item_id}/links/{index}/icon", include_in_schema=False)
def link_icon(request: HttpRequest, item_id: int, index: int) -> HttpResponse:
    """The icon of the site one of the item's links is on. Only a link the item really has can
    be asked for, so this cannot be made to fetch from anywhere."""
    hrefs = links.hrefs_of(get_object_or_404(Item, pk=item_id))
    if not 0 <= index < len(hrefs):
        return HttpResponse(icons.NONE, status=404, content_type="text/plain")
    return _icon(links.site_of(hrefs[index]))


@router.get("/feeds/{feed_id}/icon", include_in_schema=False)
def feed_icon(request: HttpRequest, feed_id: int) -> HttpResponse:
    feed = get_object_or_404(Feed, pk=feed_id)
    return _icon(feed.site_url or feed.url)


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


def _highlight(highlight: Highlight) -> HighlightOut:
    item, asked, written = highlight.item, highlight.ask, highlight.digest
    drawn_on = item and highlight.kind == Highlight.Kind.PICTURE
    return HighlightOut(
        **HighlightPlace.model_validate(highlight).model_dump(),
        created_at=highlight.created_at,
        tags=sorted(tag.name for tag in highlight.tags.all()),
        item_id=highlight.item_id,
        ask_id=highlight.ask_id,
        digest_id=highlight.digest_id,
        digest_kind=written.kind if written else None,  # type: ignore[arg-type]
        digest_day=written.day if written else None,
        book_id=highlight.book_id,
        at=highlight.at,
        picture=f"/api/items/{item.pk}/images/{highlight.unit}" if item and drawn_on else None,
        source=item.source if item else None,  # type: ignore[arg-type]
        title=highlights.title_of(highlight),
        origin=(item.feed.title if item.feed else item.origin)
        if item
        else highlight.book.author
        if highlight.book
        else "Ask"
        if asked
        else "Digest",
        icon=icons.address_of(item) if item else None,
    )


# A highlight shows its item's name and source, never its text.
_HIGHLIGHTS = Highlight.objects.select_related("item__feed", "ask", "digest", "book").defer(
    "book__contents",
    "book__images",
    "book__about",
    "digest__sections",
    "digest__lead",
    *(f"item__{name}" for name in ("comments", "search", "folded", "blocks", "body", "said")),
)


@router.get("/highlights", response=list[HighlightOut])
def list_highlights(request: HttpRequest, books: bool = False) -> list[HighlightOut]:
    """Every highlight, newest first. Those of books are given only to an app that asks for
    them: to one that does not know books they look like words a model wrote."""
    listed = _HIGHLIGHTS if books else _HIGHLIGHTS.filter(book=None)
    return [_highlight(h) for h in listed.prefetch_related("tags")]


@router.get("/highlights/today", response=list[HighlightOut])
def todays_highlights(request: HttpRequest, books: bool = False) -> list[HighlightOut]:
    """Three of the owner's highlights, the same three all day, those not shown for longest
    first (owner's request, 2026-12-25). Those in books are among them only for an app that
    asks (`books`)."""
    chosen = _HIGHLIGHTS.filter(pk__in=highlights.todays(books=books)).order_by("created_at", "pk")
    return [_highlight(h) for h in chosen.prefetch_related("tags")]


class MarkdownIn(Schema):
    # The highlights to write out, by number; left out, all of them.
    ids: list[int] | None = None


class MarkdownOut(Schema):
    markdown: str


@router.post("/highlights/markdown", response=MarkdownOut)
def highlights_as_markdown(request: HttpRequest, body: MarkdownIn) -> dict[str, str]:
    """Highlights as one Markdown file, grouped by what each is from. It changes nothing: it is
    a POST because a long list of numbers does not fit in an address."""
    wanted = _HIGHLIGHTS if body.ids is None else _HIGHLIGHTS.filter(pk__in=body.ids)
    return {"markdown": highlights.markdown(wanted)}


class TagOut(Schema):
    """A tag, and how much is filed under it."""

    name: str
    items: int
    highlights: int


# Named here: inside the class below, `tags` is the field and not the module.
_TagName = Annotated[str, Field(max_length=tags.LONGEST)]


class TagsIn(Schema):
    """The tags a thing is to have: all of them, so that leaving one out removes it."""

    tags: list[_TagName] = Field(max_length=tags.MOST)


@router.get("/tags", response=list[TagOut])
def list_tags(request: HttpRequest) -> list[dict[str, object]]:
    """Every tag in use, by name, with how many items and highlights have it."""
    return tags.counted()


@router.put("/items/{item_id}/tags", response=ItemOut)
def tag_item(request: HttpRequest, item_id: int, body: TagsIn) -> ItemOut:
    """Sets an item's tags. A tag is made when it is first used, in lower case, and removed
    when nothing has it any more."""
    item = get_object_or_404(Item.objects.select_related("feed"), pk=item_id)
    tags.put(item, body.tags)
    return ItemOut(**_row(item))


@router.put("/highlights/{highlight_id}/tags", response=HighlightOut)
def tag_highlight(request: HttpRequest, highlight_id: int, body: TagsIn) -> HighlightOut:
    """Sets a highlight's own tags, which are apart from its item's."""
    highlight = get_object_or_404(_HIGHLIGHTS, pk=highlight_id)
    tags.put(highlight, body.tags)
    return _highlight(highlight)


def _written(ink: Ink | None) -> dict[str, Any] | None:
    return ink.model_dump() if ink and ink.lines else None


def _mark(
    body: HighlightIn,
    item: Item | None = None,
    asked: Ask | None = None,
    written: Digest | None = None,
    book: Book | None = None,
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an item, an answer, a digest or a book, or draws on one of an item's
    pictures. Marking the same words twice in the same way gives back the first highlight."""
    quote = body.quote.strip()
    said = {"note": body.note.strip(), "how": body.how, "ink": _written(body.ink)}
    strokes = [stroke.model_dump() for stroke in body.strokes]
    made: dict[str, Any] = {"quote": quote, "strokes": strokes, "colour": body.colour, **said}
    if book:
        made["at"] = books.place_of(book, body.unit, body.start)[2]
    place = {
        "item": item,
        "ask": asked,
        "digest": written,
        "book": book,
        "reply": body.reply if item else None,
        "kind": body.kind,
        "unit": body.unit,
        "start": body.start,
        "end": body.end,
        "end_unit": body.end_unit,
    }
    if body.kind == "picture":
        try:
            if item is None or body.reply is not None or not strokes:
                raise images.ImageProblem
            images.source_of(item, body.unit)
        except images.ImageProblem:
            return Status(422, Error(detail="There is no such picture to draw on."))
        return Status(201, _highlight(Highlight.objects.create(**place, **{**made, "quote": ""})))
    if _nothing(body) or not quote:
        return Status(422, Error(detail="A highlight needs some text."))
    if body.kind == "note":
        if not said["note"] and not said["ink"]:
            return Status(422, Error(detail="A note needs some words."))
        return Status(201, _highlight(Highlight.objects.create(**place, **made)))
    highlight, _ = Highlight.objects.get_or_create(**place, defaults=made)
    return Status(201, _highlight(highlight))


@router.post("/items/{item_id}/highlights", response={201: HighlightOut, 422: Error})
def add_highlight(
    request: HttpRequest, item_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an item's text or of one of its replies."""
    return _mark(body, item=get_object_or_404(Item.objects.select_related("feed"), pk=item_id))


@router.post("/asks/{ask_id}/highlights", response={201: HighlightOut, 422: Error})
def add_answer_highlight(
    request: HttpRequest, ask_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an answer. `unit` is the number of the line it is in, counting only
    lines that have words."""
    asked = get_object_or_404(Ask, pk=ask_id)
    # An answer still being written may yet be dropped, if its provider fails part way.
    if asked.answered_at is None or not asked.answer:
        return Status(422, Error(detail="There is no finished answer to highlight."))
    return _mark(body, asked=asked)


@router.post("/digests/{kind}/{day}/highlights", response={201: HighlightOut, 422: Error})
def add_digest_highlight(
    request: HttpRequest, kind: DigestKind, day: date, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of a digest. `unit` 0 is its lead; then each section is two, its heading
    and its text."""
    written = get_object_or_404(Digest, kind=kind, day=day)
    # One not yet written is written over when it is.
    if not written.lead:
        return Status(422, Error(detail="There is no written digest to highlight."))
    return _mark(body, written=written)


@router.post("/books/{book_id}/highlights", response={201: HighlightOut, 422: Error})
def add_book_highlight(
    request: HttpRequest, book_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of a book. `unit` is counted through the whole book."""
    return _mark(body, book=get_object_or_404(Book, pk=book_id))


@router.patch("/highlights/{highlight_id}", response={200: HighlightOut, 422: Error})
def change_highlight(
    request: HttpRequest, highlight_id: int, body: HighlightChange
) -> Status[HighlightOut] | Status[Error]:
    """Changes a highlight's note, or what is drawn. An empty note removes it."""
    highlight = get_object_or_404(_HIGHLIGHTS, pk=highlight_id)
    # Of these only the handwriting may be null: that takes it away.
    given = {
        name: value
        for name, value in body.model_dump(exclude_unset=True).items()
        if value is not None or name == "ink"
    }
    if "ink" in given:
        given["ink"] = _written(body.ink)
    for name, value in given.items():
        setattr(highlight, name, value.strip() if name in ("note", "quote") else value)
    if _nothing(highlight) or not (highlight.quote or highlight.kind == "picture"):
        return Status(422, Error(detail="A highlight needs some text."))
    # What stands without handwriting and was not spoken was typed, as in the web app.
    if (
        "how" not in given
        and not highlight.ink
        and (not highlight.note or highlight.how == "written")
    ):
        given["how"] = highlight.how = "typed"
    if given:
        highlight.save(update_fields=[*given])
    return Status(200, _highlight(highlight))


@router.delete("/highlights/{highlight_id}", response={204: None})
def remove_highlight(request: HttpRequest, highlight_id: int) -> Status[None]:
    Highlight.objects.filter(pk=highlight_id).delete()
    return Status(204, None)


def _connection(connection: Connection | None) -> ConnectionOut:
    if connection is None:
        return ConnectionOut(enabled=False, synced_at=None, problem="")
    return ConnectionOut(
        enabled=connection.enabled, synced_at=connection.synced_at, problem=connection.problem
    )


@router.get("/sources/hacker-news", response=ConnectionOut)
def hacker_news(request: HttpRequest) -> ConnectionOut:
    return _connection(Connection.objects.filter(source=Source.HACKER_NEWS).first())


@router.put("/sources/hacker-news", response=ConnectionOut)
def set_hacker_news(request: HttpRequest, body: ConnectionIn) -> ConnectionOut:
    """Switches Hacker News on or off. Off stops the fetching; what was fetched stays."""
    connection, _ = Connection.objects.update_or_create(
        source=Source.HACKER_NEWS, defaults={"enabled": body.enabled}
    )
    if body.enabled:
        # Fetched now by the worker, not on its next quarter hour and not inside this request.
        # In a transaction of its own: if a fetch is already queued the insert fails, and that
        # must not spoil the request's.
        try:
            with transaction.atomic():
                # The periodic decorator hides the task's arguments from the type checker.
                tasks.poll_hacker_news.defer(timestamp=0)  # type: ignore[call-arg]
        except AlreadyEnqueued:
            pass
    return _connection(connection)


def _return_address(request: HttpRequest) -> str:
    return request.build_absolute_uri("/api/sources/youtube/callback")


def _youtube(request: HttpRequest) -> YouTubeOut:
    found = youtube.connection()
    secrets = youtube.secrets_of(found)
    address = _return_address(request)
    host = request.get_host().split(":")[0]
    return YouTubeOut(
        configured=bool(secrets.get("client_id") and secrets.get("client_secret")),
        connected=bool(secrets.get("refresh_token")),
        account=found.account,
        synced_at=found.synced_at,
        problem=found.problem,
        redirect_uri=address,
        redirect_ok=address.startswith("https://") or host in ("localhost", "127.0.0.1"),
    )


@router.get("/sources/youtube", response=YouTubeOut)
def youtube_state(request: HttpRequest) -> YouTubeOut:
    return _youtube(request)


@router.put("/sources/youtube/credentials", response=YouTubeOut)
def set_youtube_credentials(request: HttpRequest, body: YouTubeCredentials) -> YouTubeOut:
    """Stores the Google Cloud project's client ID and secret, sealed. A sign-in made with other
    credentials is of no use with these, so it is forgotten."""
    found = youtube.connection()
    youtube.keep(
        found,
        client_id=body.client_id.strip(),
        client_secret=body.client_secret.strip(),
        refresh_token=None,
    )
    found.enabled = False
    found.account = ""
    found.problem = ""
    found.save()
    return _youtube(request)


_STATE = "youtube_state"


@router.get("/sources/youtube/start", include_in_schema=False)
def start_youtube(request: HttpRequest) -> HttpResponse:
    """Sends the owner to Google to sign in. Google sends them back to the callback below."""
    client_id = youtube.secrets_of(youtube.connection()).get("client_id")
    if not client_id:
        return HttpResponseRedirect("/connections")
    # Google hands this back; a callback without it did not start here.
    state = secrets.token_urlsafe(32)
    request.session[_STATE] = state
    return HttpResponseRedirect(youtube.authorize_url(client_id, _return_address(request), state))


@router.get("/sources/youtube/callback", include_in_schema=False)
def finish_youtube(
    request: HttpRequest, code: str = "", state: str = "", error: str = ""
) -> HttpResponse:
    """Where Google sends the owner back. Whatever happened is shown on Connections."""
    found = youtube.connection()
    expected = request.session.pop(_STATE, None)
    if not expected or not secrets.compare_digest(state, str(expected)):
        found.problem = "That sign-in did not start here. Connect YouTube again."
    elif error or not code:
        found.problem = "Google sign-in was cancelled."
    else:
        try:
            youtube.connect(found, code, _return_address(request))
        except youtube.Problem as problem:
            found.problem = str(problem)[:300]
        except httpx.HTTPError:
            found.problem = "Google could not be reached."
        else:
            # Fetched now by the worker, not on its next hour and not inside this request.
            try:
                with transaction.atomic():
                    tasks.poll_youtube.defer(timestamp=0)  # type: ignore[call-arg]
            except AlreadyEnqueued:
                pass
            return HttpResponseRedirect("/connections")
    found.save(update_fields=["problem"])
    return HttpResponseRedirect("/connections")


@router.delete("/sources/youtube", response=YouTubeOut)
def disconnect_youtube(request: HttpRequest) -> YouTubeOut:
    """Forgets the Google sign-in. Videos already fetched stay."""
    youtube.disconnect(youtube.connection())
    return _youtube(request)


AskScope = Literal["everything", "saved", "week", "item", "tag", "feed"]


class AskIn(Schema):
    question: str = Field(min_length=1, max_length=2000)
    scope: AskScope
    # The item asked about, when the scope is one item.
    item_id: int | None = None
    # The tag's name, or the feed's number, when the scope is one of those.
    tag: str | None = Field(default=None, max_length=300)
    feed_id: int | None = None
    # The earlier question this one follows up. It is then asked of what that one was.
    follows: int | None = None


class Cite(Schema):
    """An item an answer cites, as it was when the answer was written."""

    # Null if the item has since been removed.
    item_id: int | None
    source: SourceCode
    title: str
    origin: str
    icon: str | None
    # The words of the item the answer rests on, if the model quoted any that the item has;
    # then `reply` is the number of the reply they are in (null for the item's own text) and
    # `who` wrote that reply.
    quote: str = ""
    reply: int | None = None
    who: str = ""


class AskOut(Schema):
    """A question and its answer. The answer cites items by number: [1] is the first cite."""

    id: int
    question: str
    scope: AskScope
    # The tag or feed it was asked of, by name, when the scope is one.
    named: str
    # The earlier question it follows up, if it is a follow-up.
    follows: int | None
    # The one item it was asked about, as that item is now. Null if it was asked of more than
    # one item, or the item has since been removed.
    about: Cite | None
    # Waiting for the worker, answered, or not answered (`problem` says why). While it waits,
    # `answer` is what has been written so far.
    status: Literal["pending", "answered", "failed"]
    answer: str
    problem: str
    cites: list[Cite]
    asked_at: datetime


def _ask(asked: Ask, kept: set[int]) -> AskOut:
    status = "pending" if asked.answered_at is None else "failed" if asked.problem else "answered"
    cites = [
        {**cite, "item_id": cite["item"] if cite["item"] in kept else None} for cite in asked.cites
    ]
    return AskOut.model_validate(
        {
            "id": asked.pk,
            "question": asked.question,
            "scope": asked.scope,
            "named": asked.named,
            "follows": asked.follows_id,
            "about": {**ask.told(asked.item), "item_id": asked.item.pk} if asked.item else None,
            "status": status,
            "answer": asked.answer,
            "problem": asked.problem,
            "cites": cites,
            "asked_at": asked.asked_at,
        }
    )


def _asks(asked: list[Ask]) -> list[AskOut]:
    cited = {cite["item"] for one in asked for cite in one.cites}
    kept = set(Item.objects.filter(pk__in=cited).values_list("pk", flat=True))
    return [_ask(one, kept) for one in asked]


# How many questions a list has unless more are asked for.
MOST_ASKS = 50


@router.get("/asks", response=list[AskOut])
def list_asks(request: HttpRequest, limit: int = MOST_ASKS) -> list[AskOut]:
    """The latest questions asked, oldest first, as a conversation reads. A list exactly
    `limit` long may have older ones, which a larger `limit` asks for."""
    # What was asked in a book is shown in the book.
    asked = Ask.objects.exclude(scope=Ask.Scope.BOOK).select_related("item__feed")
    newest = asked.order_by("-asked_at", "-id")
    latest = list(newest[: max(1, min(limit, MOST_ITEMS))])
    return _asks(latest[::-1])


@router.delete("/asks/{ask_id}", response={204: None})
def remove_conversation(request: HttpRequest, ask_id: int) -> Status[None]:
    """Removes the conversation a question is in: every question and answer of it, and the
    highlights made in those answers. What its calls to a model cost stays on the record of AI
    use. Asked twice, the second time removes nothing and is no error."""
    ask.remove(ask_id)
    return Status(204, None)


@router.post("/asks", response={201: AskOut})
def ask_question(request: HttpRequest, body: AskIn) -> Status[AskOut]:
    """Takes a question. The worker puts it to the model, so the answer comes later; what
    stops it being asked at all (no model, the limit, no item) is its answer at once."""
    wanted = body.item_id if body.scope == "item" else None
    item = Item.objects.filter(pk=wanted).first() if wanted is not None else None
    scope: str = body.scope
    wanted_feed = body.feed_id if scope == "feed" else None
    feed = Feed.objects.filter(pk=wanted_feed).first() if wanted_feed is not None else None
    named = (body.tag or "") if scope == "tag" else feed.title if feed else ""
    earlier = Ask.objects.filter(pk=body.follows).first() if body.follows is not None else None
    if earlier is not None:
        scope, item = earlier.scope, earlier.item
        named, feed = earlier.named, earlier.feed
    elif item is not None:
        # The questions about one item are one conversation: each carries on from the last.
        earlier = Ask.objects.filter(item=item).order_by("-asked_at", "-id").first()
    asked = Ask(
        question=body.question.strip(),
        scope=scope,
        item=item,
        named=named,
        feed=feed,
        follows=earlier,
    )
    asked.problem = ask.refusal(asked)
    if asked.problem:
        asked.answered_at = timezone.now()
    asked.save()
    if not asked.problem:
        tasks.answer_ask.defer(ask_id=asked.pk)
    return Status(201, _asks([asked])[0])


WorthKind = Literal["good", "fluff", "selling", "low"]


class WorthMark(Schema):
    """A passage a model marked, placed as a highlight is, and why."""

    reply: int | None
    unit: int
    start: int
    end: int
    kind: WorthKind
    why: str


class WorthStep(Schema):
    """A stretch of the bar that shows where each kind is, from the start to the end."""

    # "none" where nothing is marked.
    kind: Literal["good", "fluff", "selling", "low", "none"]
    size: int


class WorthOut(Schema):
    """Whether something is worth reading, once the owner has asked."""

    # `none`: it cannot be asked (too short, or a post of X). `ready`: it can be, and nothing
    # has been sent. `asked`: a model is reading it. `done`, or `failed` (`problem` says why).
    status: Literal["none", "ready", "asked", "done", "failed"]
    # How long it is, and about how many tokens asking sends.
    words: int
    tokens: int
    problem: str = ""
    # What would put the problem right: a model to choose, or the month's limit.
    needs: Literal["", "model", "limit"] = ""
    # What to do with it ("Skim it"), how much of it is good, and why.
    verdict: str = ""
    lead: str = ""
    why: str = ""
    # For a text too long to send whole: how many of its words were read. Otherwise 0.
    partly: int = 0
    strip: list[WorthStep] = []
    marks: list[WorthMark] = []


class WorthOf(Schema):
    """One of the two: an item, or the address of a page that was previewed."""

    item_id: int | None = None
    url: str | None = Field(default=None, max_length=2000)


def _worth_of(asked: WorthOf) -> tuple[Worth, worth.Text, str]:
    """What is asked about: its row, not stored yet if it was never asked, and its text."""
    if asked.item_id is not None:
        item = get_object_or_404(Item, pk=asked.item_id)
    else:
        try:
            url = pages.address_of(asked.url or "")
        except feeds.FeedProblem:
            raise Http404 from None
        kept = pages.kept(url)
        if kept is None:
            text = worth.of_page(url)
            if text is None:
                raise Http404
            return Worth.objects.filter(url=url, item=None).first() or Worth(url=url), text, ""
        item = kept
    row = Worth.objects.filter(item=item).first() or Worth(item=item)
    return row, worth.of_item(item), item.source


def _worth(row: Worth, text: worth.Text, source: str) -> WorthOut:
    return WorthOut.model_validate(worth.shown(row if row.pk else None, text, source))


@router.get("/worth", response=WorthOut)
def get_worth(request: HttpRequest, asked: Query[WorthOf]) -> WorthOut:
    """Where it stands. Nothing is sent to a model by asking this."""
    return _worth(*_worth_of(asked))


@router.post("/worth", response={200: WorthOut, 422: Error})
def ask_worth(request: HttpRequest, body: WorthOf) -> WorthOut | Status[Error]:
    """Asks a model whether it is worth reading; the worker does the asking. One already
    judged is answered from what was kept and never paid for twice; one that failed is tried
    again. What stops it being asked at all is its answer at once, and is not kept."""
    row, text, source = _worth_of(body)
    if row.pk and not row.problem:
        return _worth(row, text, source)
    if not worth.can(text, source):
        return Status(422, Error(detail="There is too little here to judge."))
    problem, needs = worth.refusal()
    if problem:
        was = worth.shown(None, text, source)
        return WorthOut.model_validate(
            {**was, "status": "failed", "problem": problem, "needs": needs}
        )
    if row.pk:
        row.delete()
    # Pressed twice at once, it is one question.
    fresh, made = Worth.objects.get_or_create(item=row.item, url=row.url)
    if made:
        tasks.judge_worth.defer(worth_id=fresh.pk)
    return _worth(fresh, text, source)


@router.delete("/worth", response=WorthOut)
def stop_worth(request: HttpRequest, asked: Query[WorthOf]) -> WorthOut:
    """Stops one that is being read: the worker sees that it is gone and hangs up. One that
    was judged is kept."""
    row, text, source = _worth_of(asked)
    if row.pk:
        Worth.objects.filter(pk=row.pk, done_at=None).delete()
    return get_worth(request, asked)


class FactSource(Schema):
    """A page a fact check rests on, and what it says about the words."""

    url: str
    title: str
    says: str


class FactTerm(Schema):
    """A hard word of an explanation, and what it means there."""

    term: str
    means: str


class FactOut(Schema):
    """Words the owner asked to have checked, placed as a highlight is, and what was found."""

    # 0 for one that could not be asked, which is not kept.
    id: int
    # `explain`: what the words mean, simply; `why` is then the explanation.
    kind: Literal["fact", "explain"] = "fact"
    level: int = 0
    terms: list[FactTerm] = []
    reply: int | None
    unit: int
    start: int
    end: int
    end_unit: int | None = None
    quote: str
    # `asked`: a model is searching. `done`, or `failed` (`problem` says why).
    status: Literal["asked", "done", "failed"]
    verdict: Literal["", "supported", "contradicted", "partly", "opinion", "unfound"] = ""
    # The verdict in words ("Partly right"), and what the sources show.
    says: str = ""
    why: str = ""
    # The pages it rests on; while it is `asked`, those found so far.
    sources: list[FactSource] = []
    problem: str = ""
    # What would put the problem right: a model to choose, or the month's limit.
    needs: Literal["", "model", "limit"] = ""


class FactIn(Schema):
    kind: Literal["fact", "explain"] = "fact"
    # Of an explanation: 1 asks for a simpler one than the first.
    level: int = Field(0, ge=0, le=1)
    reply: int | None = Field(None, ge=0)
    unit: int = Field(ge=0)
    start: int = Field(ge=0)
    end: int = Field(gt=0)
    end_unit: int | None = Field(None, ge=0)
    quote: str = Field(max_length=5000)


@router.get("/items/{item_id}/facts", response=list[FactOut])
def list_facts(request: HttpRequest, item_id: int) -> list[dict[str, Any]]:
    """What was checked in an item. Nothing is sent to a model by asking this."""
    return [facts.shown(row) for row in FactCheck.objects.filter(item=item_id).order_by("pk")]


@router.post("/items/{item_id}/facts", response={200: FactOut, 422: Error})
def check_fact(request: HttpRequest, item_id: int, body: FactIn) -> dict[str, Any] | Status[Error]:
    """Has a model check some words of an item against the web, or say them simply; the worker
    does the asking. The same words are answered from what was kept and never paid for twice,
    unless that failed. What stops it being asked at all is its answer at once, and is not
    kept."""
    with transaction.atomic():
        # Held, so that pressed twice at once it is one question.
        item = get_object_or_404(Item.objects.select_for_update(), pk=item_id)
        if not facts.can(item):
            return Status(422, Error(detail="Posts from X are not sent to a model."))
        return ask_about(FactCheck(item=item, **body.model_dump()), body)


def ask_about(row: FactCheck, place: FactIn) -> dict[str, Any] | Status[Error]:
    """Asks about the words of a row that is not kept yet."""
    row.quote = row.quote.strip()
    if not row.quote or _nothing(place):
        return Status(422, Error(detail="Select some words first."))
    if len(row.quote) > facts.LONGEST:
        return Status(422, Error(detail="That is too much at once. Select less."))
    said, new = facts.put(row)
    if new:
        tasks.check_fact.defer(check_id=row.pk)
    return said


@router.get("/facts/{check_id}", response=FactOut)
def get_fact(request: HttpRequest, check_id: int) -> dict[str, Any]:
    """One of them, for whoever waits for its answer. Nothing is sent to a model by this."""
    return facts.shown(get_object_or_404(FactCheck, pk=check_id))


@router.delete("/facts/{check_id}", response={204: None})
def stop_fact(request: HttpRequest, check_id: int) -> Status[None]:
    """Stops one that is being checked: the worker sees that it is gone and hangs up. One that
    was answered is kept."""
    FactCheck.objects.filter(pk=check_id, done_at=None).delete()
    return Status(204, None)


class DigestCite(Cite):
    """An item a digest names, with what it is, as it is now: the first words of its own text,
    its first picture if it has one (an article's as well as a video's still), and how many
    replied. Empty for an item that has gone."""

    opening: str = ""
    thumb: str | None = None
    replies: int = 0
    # The site its page is on ("nixos.org"), and where that site's icon is, for a card with no
    # picture to show. A Hacker News story's page is what it links to, not its discussion.
    site: str = ""
    site_icon: str | None = None


class DigestSection(Schema):
    head: str
    text: str
    # The items the text is about, each as it was when the digest was written.
    cites: list[DigestCite]


class DigestOut(Schema):
    id: int
    kind: DigestKind
    # The date it is for, on the owner's clock.
    day: date
    lead: str
    sections: list[DigestSection]
    # Why nothing was written that day, or empty. With no lead either, it is being written.
    problem: str
    # Whether trying again could help: not where there was simply nothing to write about.
    again: bool
    written_at: datetime


class DigestsOut(Schema):
    """Whether digests are written, and the latest of each kind, if any."""

    on: bool
    daily: DigestOut | None
    weekly: DigestOut | None
    # The days there is a digest for, newest first, the latest included.
    daily_days: list[date]
    weekly_days: list[date]


class DigestSwitch(Schema):
    on: bool
    # The browser's time zone, as it names it ("Asia/Tokyo"): seven o'clock is the owner's.
    time_zone: str = Field(max_length=64)


def _opening(item: Item, limit: int = 180) -> str:
    """The first words of an item's own text, to say under its title what it is. They are the
    item's, never a model's."""
    # An address is not a description: a story that is only a link has no words of its own.
    words = " ".join(re.sub(r"https?://\S+", "", item.body).split())
    # A post's title is the start of its text: the line goes on from where the title stops.
    head = item.title.rstrip("…").strip()
    if head and words.startswith(head):
        words = words[len(head) :].lstrip(" .,:;!?…")
    return words if len(words) <= limit else words[:limit].rsplit(" ", 1)[0] + "…"


def _card(item: Item) -> dict[str, Any]:
    """What a digest's card says of an item besides its title."""
    page = previews.page_of(item)
    story = item.source == Source.HACKER_NEWS and page
    return {
        "opening": _opening(item),
        "thumb": _stands_for(item),
        "replies": item.replies,
        "site": (urlsplit(page).hostname or "").removeprefix("www."),
        # A story's page is its first link, whose site's icon is served as any link's is.
        "site_icon": f"/api/items/{item.pk}/links/0/icon" if story else None,
    }


def _told_digest(one: Digest | None) -> DigestOut | None:
    if one is None:
        return None
    named = {cite["item"] for section in one.sections for cite in section["cites"]}
    kept = {
        item.pk: _card(item)
        for item in Item.objects.filter(pk__in=named).defer("comments", "search", "folded")
    }
    sections = [
        {
            **section,
            "cites": [
                {
                    **cite,
                    "item_id": cite["item"] if cite["item"] in kept else None,
                    **kept.get(cite["item"], {}),
                }
                for cite in section["cites"]
            ],
        }
        for section in one.sections
    ]
    return DigestOut.model_validate(
        {
            "id": one.pk,
            "kind": one.kind,
            "day": one.day,
            "lead": one.lead,
            "sections": sections,
            "problem": one.problem,
            "again": one.problem not in ("", digest.NOTHING_NEW),
            "written_at": one.written_at,
        }
    )


def _digests() -> DigestsOut:
    daily = Digest.objects.filter(kind=Digest.Kind.DAILY)
    weekly = Digest.objects.filter(kind=Digest.Kind.WEEKLY)
    return DigestsOut(
        on=Preferences.load().digest_on,
        daily=_told_digest(daily.first()),
        weekly=_told_digest(weekly.first()),
        daily_days=list(daily.values_list("day", flat=True)),
        weekly_days=list(weekly.values_list("day", flat=True)),
    )


@router.get("/digests", response=DigestsOut)
def list_digests(request: HttpRequest) -> DigestsOut:
    """The latest daily and weekly digest, and whether they are being written."""
    return _digests()


@router.put("/digests/on", response={200: DigestsOut, 422: Error})
def switch_digests(request: HttpRequest, body: DigestSwitch) -> Status[DigestsOut] | Status[Error]:
    """Switches the writing of digests on or off. Switched on, today's is written by the
    worker at once if it is already past seven where the owner is."""
    if body.time_zone not in available_timezones():
        return Status(422, Error(detail="That is not a time zone Munim knows."))
    prefs = Preferences.load()
    prefs.digest_on, prefs.time_zone = body.on, body.time_zone
    prefs.save(update_fields=["digest_on", "time_zone"])
    if body.on:
        # In a transaction of its own: if the hourly run is already queued the insert fails,
        # and that must not spoil the request's.
        try:
            with transaction.atomic():
                # The periodic decorator hides the task's arguments from the type checker.
                tasks.write_digests.defer(timestamp=0)  # type: ignore[call-arg]
        except AlreadyEnqueued:
            pass
    return Status(200, _digests())


@router.get("/digests/{kind}/{day}", response=DigestOut)
def get_digest(request: HttpRequest, kind: DigestKind, day: date) -> DigestOut | None:
    """One digest, of whichever day."""
    return _told_digest(get_object_or_404(Digest, kind=kind, day=day))


@router.post("/digests/{kind}/{day}/again", response={200: DigestOut, 409: Error})
def write_digest_again(
    request: HttpRequest, kind: DigestKind, day: date
) -> Status[DigestOut | None] | Status[Error]:
    """Has the worker try once more to write a digest that could not be written. It asks the
    model again, so only the owner's own asking does this."""
    one = get_object_or_404(Digest, kind=kind, day=day)
    # Changed only if it is still so: pressed twice, the model is asked once.
    failed = Digest.objects.filter(pk=one.pk, lead="")
    if not failed.exclude(problem__in=("", digest.NOTHING_NEW)).update(problem=""):
        return Status(409, Error(detail="There is nothing to try again for that digest."))
    tasks.write_digest.defer(digest_id=one.pk)
    one.problem = ""
    return Status(200, _told_digest(one))


class WatchIn(Schema):
    name: str = Field(min_length=1, max_length=100)
    kind: Literal["keyword", "person", "topic"]


class WatchSwitch(Schema):
    """What to change. Anything left out stays as it is."""

    # Its new words. What it has found so far stays.
    name: str | None = Field(default=None, max_length=100)
    on: bool | None = None
    # Whether X is searched for it too. A keyword or a person only.
    on_x: bool | None = None


class WatchOut(Schema):
    id: int
    name: str
    kind: Literal["keyword", "person", "topic"]
    on: bool
    # Whether X is searched for it too, once a day, which the owner pays X for.
    on_x: bool
    # How many items matched it this week and in all, and when the latest was published.
    week: int
    total: int
    last: datetime | None
    # Why a topic could not be judged the last time, or empty.
    problem: str


class MatchOut(Schema):
    """An item that matched a watch."""

    watch: str
    # Whether a model judged it a match (a topic's), and not the watch's words.
    judged: bool
    item_id: int
    source: SourceCode
    title: str
    icon: str | None
    published_at: datetime


class WatchesOut(Schema):
    watches: list[WatchOut]
    # The latest matches of the watches that are on, newest item first.
    matches: list[MatchOut]


MOST_MATCHES = 20


def _found() -> QuerySet[Match]:
    """What the watches matched, without what is muted: a mute beats a watch."""
    return mutes.visible(Match.objects.all(), "item_id")


def _this_week() -> QuerySet[Match]:
    return _found().filter(item__published_at__gte=timezone.now() - watches.WEEK)


def _match(m: Match) -> MatchOut:
    return MatchOut(
        watch=m.watch.name,
        judged=m.judged,
        item_id=m.item.pk,
        source=m.item.source,  # type: ignore[arg-type]
        title=m.item.title,
        icon=icons.address_of(m.item),
        published_at=m.item.published_at,
    )


def _watches() -> WatchesOut:
    week = dict(_this_week().values_list("watch").annotate(n=Count("id")))
    found = {
        watch: (total, last)
        for watch, total, last in _found()
        .values_list("watch")
        .annotate(n=Count("id"), at=Max("item__published_at"))
    }
    latest = (
        _found()
        .filter(watch__on=True)
        .select_related("watch", "item__feed")
        .order_by("-item__published_at", "-id")[:MOST_MATCHES]
    )
    return WatchesOut(
        watches=[
            WatchOut(
                id=w.pk,
                name=w.name,
                kind=w.kind,  # type: ignore[arg-type]
                on=w.on,
                on_x=w.on_x,
                week=week.get(w.pk, 0),
                total=found.get(w.pk, (0, None))[0],
                last=found.get(w.pk, (0, None))[1],
                problem=w.problem,
            )
            for w in Watch.objects.all()
        ],
        matches=[_match(m) for m in latest],
    )


def _look_now() -> None:
    """Has the worker look for the watches now, not on its next hour. In a transaction of its
    own: if the hourly run is already queued the insert fails, and that must not spoil the
    request's."""
    try:
        with transaction.atomic():
            # The periodic decorator hides the task's arguments from the type checker.
            tasks.match_watches.defer(timestamp=0)  # type: ignore[call-arg]
    except AlreadyEnqueued:
        pass


def _look(watch: Watch) -> None:
    """A watch just added or switched on looks at once. By words that is done here, since it
    asks nothing of anyone; a topic is left to the worker, which also calls the model."""
    if watch.kind != Watch.Kind.TOPIC:
        watches.check(watch)
        return
    _look_now()


class ChecksOut(Schema):
    # The sources being looked at now, or about to be.
    checking: list[Literal["HN", "YT", "RSS", "NL"]]


# How often the owner may have a source looked at ahead of its time.
CHECK_EVERY = timedelta(minutes=5)


def _checks() -> ChecksOut:
    names = {task.name: source for source, task in tasks.CHECKS.items()}
    running = ProcrastinateJob.objects.filter(task_name__in=names, status__in=("todo", "doing"))
    found = {names[name] for name in running.values_list("task_name", flat=True)}
    return ChecksOut(checking=sorted(found))  # type: ignore[arg-type]


@router.get("/sources/checks", response=ChecksOut)
def list_checks(request: HttpRequest) -> ChecksOut:
    """Which sources are being looked at now."""
    return _checks()


@router.post("/sources/{source}/check", response={200: ChecksOut, 429: Error})
def check_source(
    request: HttpRequest, source: Literal["HN", "YT", "RSS", "NL"]
) -> Status[ChecksOut] | Status[Error]:
    """Has the worker look at a source now, not at its next time. Once in five minutes each,
    so that nobody's server is asked over and over. X is not among them: it charges."""
    now = timezone.now()
    row, _ = Connection.objects.get_or_create(source=source)
    # Claimed in one step, so that two presses at once are one check.
    due = Q(asked_at__isnull=True) | Q(asked_at__lte=now - CHECK_EVERY)
    if not Connection.objects.filter(due, source=source).update(asked_at=now):
        left = (row.asked_at or now) + CHECK_EVERY - now
        minutes = max(1, math.ceil(left.total_seconds() / 60))
        said = f"Checked a moment ago. It can be checked again in {minutes} min."
        return Status(429, Error(detail=said))
    try:
        with transaction.atomic():
            # The periodic decorator hides the task's arguments from the type checker.
            tasks.CHECKS[Source(source)].defer(timestamp=0)  # type: ignore[call-arg]
    except AlreadyEnqueued:
        pass
    return Status(200, _checks())


class XOut(Schema):
    """Whether Munim has a token for X, and how its last search went. Never the token."""

    connected: bool
    # The token's last four characters, to tell one from another; empty if there is none.
    tail: str
    synced_at: datetime | None
    problem: str


class XToken(Schema):
    token: str = Field(min_length=20, max_length=500)


def _x() -> XOut:
    found = Connection.objects.filter(source=Source.X).first()
    if found is None or not found.sealed:
        return XOut(connected=False, tail="", synced_at=None, problem="")
    return XOut(
        connected=found.enabled,
        tail=found.account,
        synced_at=found.synced_at,
        problem=found.problem,
    )


@router.get("/sources/x", response=XOut)
def x_state(request: HttpRequest) -> XOut:
    return _x()


@router.put("/sources/x", response=XOut)
def set_x_token(request: HttpRequest, body: XToken) -> XOut:
    """Stores the token of the owner's X developer app, sealed. X is not asked anything here:
    it charges for what it returns, so the token is first used when a watch is looked for."""
    x.keep(body.token.strip())
    if Watch.objects.filter(on=True, on_x=True).exists():
        _look_now()
    return _x()


@router.delete("/sources/x", response=XOut)
def forget_x_token(request: HttpRequest) -> XOut:
    """Forgets the token. Posts already fetched stay; nothing more is asked of X."""
    Connection.objects.filter(source=Source.X).delete()
    return _x()


class SenderOut(Schema):
    id: int
    name: str
    address: str
    emails: int
    last_at: datetime | None
    blocked: bool
    # Whether its last email offered the standard one-click unsubscribe.
    can_unsubscribe: bool
    unsubscribed_at: datetime | None


class NewslettersOut(Schema):
    # Whether this install has a Resend key and an address. They are set where it is run.
    set_up: bool
    address: str
    problem: str
    synced_at: datetime | None
    senders: list[SenderOut]


class SenderPatch(Schema):
    blocked: bool


def _newsletters() -> NewslettersOut:
    state = Connection.objects.filter(source=Source.NEWSLETTER).first()
    return NewslettersOut(
        set_up=bool(settings.NEWSLETTER_ADDRESS),
        address=settings.NEWSLETTER_ADDRESS,
        problem=state.problem if state else "",
        synced_at=state.synced_at if state else None,
        senders=[
            SenderOut(
                id=sender.pk,
                name=sender.name,
                address=sender.address,
                emails=sender.emails,
                last_at=sender.last_at,
                blocked=sender.blocked,
                can_unsubscribe=bool(sender.unsubscribe) and not sender.unsubscribed_at,
                unsubscribed_at=sender.unsubscribed_at,
            )
            for sender in Sender.objects.all()
        ],
    )


@router.get("/sources/newsletters", response=NewslettersOut)
def newsletters_state(request: HttpRequest) -> NewslettersOut:
    return _newsletters()


@router.patch("/sources/newsletters/senders/{sender_id}", response=NewslettersOut)
def block_sender(request: HttpRequest, sender_id: int, body: SenderPatch) -> NewslettersOut:
    """Blocked, a sender's later mail is not kept. What has arrived stays."""
    sender = get_object_or_404(Sender, pk=sender_id)
    sender.blocked = body.blocked
    sender.save(update_fields=["blocked"])
    return _newsletters()


@router.post(
    "/sources/newsletters/senders/{sender_id}/unsubscribe",
    response={200: NewslettersOut, 422: Error},
)
def unsubscribe_sender(
    request: HttpRequest, sender_id: int
) -> Status[NewslettersOut] | Status[Error]:
    """Sends the sender's own one-click unsubscribe request, inside this request so the owner
    sees at once whether it was accepted, and blocks the sender."""
    try:
        newsletters.unsubscribe(get_object_or_404(Sender, pk=sender_id))
    except newsletters.Problem as problem:
        return Status(422, Error(detail=str(problem)))
    return Status(200, _newsletters())


@router.get("/watches", response=WatchesOut)
def list_watches(request: HttpRequest) -> WatchesOut:
    """The watches, and the latest items that matched them."""
    return _watches()


@router.get("/watches/{watch_id}/matches", response=list[MatchOut])
def list_matches(request: HttpRequest, watch_id: int, limit: int = MOST_MATCHES) -> list[MatchOut]:
    """Everything one watch has found, newest item first, whether or not it is on. A list
    exactly `limit` long may have more."""
    watch = get_object_or_404(Watch, pk=watch_id)
    found = (
        _found()
        .filter(watch=watch)
        .select_related("watch", "item__feed")
        .defer("item__comments", "item__search", "item__body", "item__blocks", "item__said")
        .order_by("-item__published_at", "-id")
    )
    return [_match(m) for m in found[: max(1, min(limit, MOST_ITEMS))]]


def _unusable(name: str, others: QuerySet[Watch]) -> Status[Error] | None:
    if not name:
        return Status(422, Error(detail="A watch needs a keyword, a person or a topic."))
    if others.filter(name__iexact=name).exists():
        return Status(422, Error(detail="There is already a watch for that."))
    return None


@router.post("/watches", response={201: WatchesOut, 422: Error})
def add_watch(request: HttpRequest, body: WatchIn) -> Status[WatchesOut] | Status[Error]:
    """Adds a watch, which looks back over the past week at once."""
    name = body.name.replace("\x00", "").strip()
    if wrong := _unusable(name, Watch.objects.all()):
        return wrong
    _look(Watch.objects.create(name=name, kind=body.kind))
    return Status(201, _watches())


@router.patch("/watches/{watch_id}", response={200: WatchesOut, 422: Error})
def switch_watch(
    request: HttpRequest, watch_id: int, body: WatchSwitch
) -> Status[WatchesOut] | Status[Error]:
    """Changes a watch's words, or switches it on or off, or on or off for X. Off, it looks
    at nothing and its matches are not among the latest. New words are looked for at once."""
    watch = get_object_or_404(Watch, pk=watch_id)
    if body.on_x and watch.kind == Watch.Kind.TOPIC:
        return Status(422, Error(detail="A topic is not looked for on X."))
    renamed = False
    if body.name is not None:
        name = body.name.replace("\x00", "").strip()
        if wrong := _unusable(name, Watch.objects.exclude(pk=watch.pk)):
            return wrong
        renamed = name != watch.name
        if renamed:
            watches.rename(watch, name)
    if body.on is not None:
        watch.on = body.on
    if body.on_x is not None:
        watch.on_x = body.on_x
    watch.save(update_fields=["on", "on_x"])
    if watch.on and (body.on or renamed):
        _look(watch)
    if watch.on and watch.on_x and (body.on or body.on_x):
        _look_now()
    return Status(200, _watches())


@router.delete("/watches/{watch_id}", response=WatchesOut)
def remove_watch(request: HttpRequest, watch_id: int) -> WatchesOut:
    """Removes a watch and its matches. The items themselves stay."""
    Watch.objects.filter(pk=watch_id).delete()
    return _watches()


class MuteIn(Schema):
    kind: Literal["word", "site", "person"]
    name: str = Field(min_length=1, max_length=300)


class MuteOut(Schema):
    id: int
    kind: Literal["word", "site", "person"]
    name: str
    # How many items of the past week it hides.
    week: int


class HiddenOut(Schema):
    """An item a mute hides."""

    id: int
    source: SourceCode
    title: str
    icon: str | None
    # The mute that hides it.
    by: str


class MutesOut(Schema):
    mutes: list[MuteOut]
    # How many items of the past week they hide between them, and the newest of those.
    week: int
    lately: list[HiddenOut]


class TrialOut(Schema):
    # How many items of the past week it would have hidden.
    week: int


UNMUTABLE = {
    "word": "Type a word or phrase to mute.",
    "site": "Type a site's address, such as example.com.",
    "person": "Type the name of who to mute.",
}


@router.get("/mutes", response=MutesOut)
def list_mutes(request: HttpRequest) -> dict[str, Any]:
    """What is muted, and what that hid of the past week."""
    now = mutes.summary()
    return {
        "mutes": [
            {"id": mute.pk, "kind": mute.kind, "name": mute.name, "week": week}
            for mute, week in now["mutes"]
        ],
        "week": now["week"],
        "lately": [
            {
                "id": item.pk,
                "source": item.source,
                "title": item.title,
                "icon": icons.address_of(item),
                "by": by,
            }
            for item, by in now["lately"]
        ],
    }


@router.get("/mutes/trial", response={200: TrialOut, 422: Error})
def try_mute(request: HttpRequest, asked: Query[MuteIn]) -> dict[str, int] | Status[Error]:
    """What a mute would have hidden of the past week, before it is made."""
    name = mutes.tidied(asked.kind, asked.name)
    if not name:
        return Status(422, Error(detail=UNMUTABLE[asked.kind]))
    return {"week": mutes.trial(asked.kind, name)}


@router.post("/mutes", response={201: MuteOut, 409: Error, 422: Error})
def add_mute(request: HttpRequest, body: MuteIn) -> Status[dict[str, Any]] | Status[Error]:
    """Hides, from now on and of what is already here, what a mute matches."""
    name = mutes.tidied(body.kind, body.name)
    if not name:
        return Status(422, Error(detail=UNMUTABLE[body.kind]))
    if Mute.objects.filter(kind=body.kind, name__iexact=name).exists():
        return Status(409, Error(detail=f"{name} is already muted."))
    mute = Mute.objects.create(kind=body.kind, name=name)
    week = mutes.trial(mute.kind, mute.name)
    return Status(201, {"id": mute.pk, "kind": mute.kind, "name": mute.name, "week": week})


@router.delete("/mutes/{mute_id}", response={204: None})
def remove_mute(request: HttpRequest, mute_id: int) -> Status[None]:
    """Unmutes: everything it hid is back."""
    Mute.objects.filter(pk=mute_id).delete()
    return Status(204, None)


# ---- notifications (reader/notify.py)

How = Literal["off", "summary", "now"]


class NotifyChildOut(Schema):
    """One of a group's own: a sender, a feed, a channel, a watch, a kind of digest."""

    which: str
    name: str
    week: int
    # How it is told of, and whether that is its own setting and not its group's.
    how: How
    apart: bool


class NotifyGroupOut(Schema):
    id: str
    name: str
    how: How
    # Whether it can be put in the summary; if not it is told at once or not at all.
    summary: bool
    week: int
    children: list[NotifyChildOut]


class NotifyWeekOut(Schema):
    """What the past week would have sent, at most, with the settings as they are."""

    now: int
    # The groups told at once: "Newsletters 8".
    by: list[str]
    summary: int
    quiet: int


class NotificationsOut(Schema):
    # Whether this install has an Apple key to send with.
    configured: bool
    # How many iPhones have allowed notifications, whether any is switched on, and whether the
    # device asking is.
    phones: int
    on: bool
    here: bool
    quiet: bool
    # How many at once in a day; 0 for no limit.
    at_most: Literal[0, 3, 5, 10]
    summary_at: Literal[8, 13, 18]
    titles: bool
    groups: list[NotifyGroupOut]
    week: NotifyWeekOut


class NotificationsPatch(Schema):
    """What is left out stays as it is."""

    on: bool | None = None
    quiet: bool | None = None
    at_most: Literal[0, 3, 5, 10] | None = None
    summary_at: Literal[8, 13, 18] | None = None
    titles: bool | None = None


class NotifyRuleIn(Schema):
    group: str = Field(max_length=3)
    # Empty for the group itself.
    which: str = Field("", max_length=300)
    # Left out, it does as its group does again.
    how: How | None = None


class PhoneIn(Schema):
    """What an iPhone says when Apple has given its app an address."""

    token: str = Field(pattern=r"^[0-9a-fA-F]{16,200}$")
    # The app's own identifier: each builder has their own.
    topic: str = Field(pattern=r"^[A-Za-z0-9.-]{1,155}$")
    time_zone: str = Field(max_length=64)
    # Null leaves the switch as it is: the app has only been opened.
    on: bool | None = None


def _notifications(request: HttpRequest) -> dict[str, Any]:
    now, rules, week = Notify.load(), notify.Rules(), notify.last_week()
    phones = push.phones()
    groups, sums, by = [], dict.fromkeys(("off", "summary", "now"), 0), []
    for group, (name, _) in notify.GROUPS.items():
        counts = week[group]
        children = [
            {
                "which": which,
                "name": called,
                "week": counts[which],
                "how": rules.how(group, which),
                "apart": (group, which) in rules.held,
            }
            for which, called in notify.children(group)
        ]
        hows = {which: rules.how(group, which) for which in counts}
        for which, n in counts.items():
            sums[hows[which]] += n
        at_once = sum(n for which, n in counts.items() if hows[which] == "now")
        if at_once:
            by.append(f"{name} {at_once}")
        groups.append(
            {
                "id": group,
                "name": name,
                "how": rules.how(group),
                "summary": group not in notify.NO_SUMMARY,
                "week": counts.total(),
                "children": children,
            }
        )
    most = min(sums["now"], 7 * now.at_most) if now.at_most else sums["now"]
    return {
        "configured": push.configured(),
        "phones": len(phones),
        "on": any(phone.push_since for phone in phones),
        "here": any(
            phone.push_since and phone.session_key == request.session.session_key
            for phone in phones
        ),
        "quiet": now.quiet,
        "at_most": now.at_most,
        "summary_at": now.summary_at,
        "titles": now.titles,
        "groups": groups,
        "week": {
            "now": most,
            "by": by,
            # What is past the day's limit goes there too.
            "summary": sums["summary"] + sums["now"] - most,
            "quiet": sums["off"],
        },
    }


@router.get("/notifications", response=NotificationsOut)
def get_notifications(request: HttpRequest) -> dict[str, Any]:
    """What the owner is told of on their iPhone, and what that would have sent last week."""
    return _notifications(request)


@router.patch("/notifications", response=NotificationsOut)
def change_notifications(request: HttpRequest, body: NotificationsPatch) -> dict[str, Any]:
    """Changes what holds for all of them. `on` is the switch of every iPhone there is."""
    changes = body.dict(exclude_none=True)
    on = changes.pop("on", None)
    if changes:
        Notify.load()
        Notify.objects.filter(pk=1).update(**changes)
    if on is not None:
        known = Device.objects.exclude(push_token="")
        if on:
            known.filter(push_since=None).update(push_since=timezone.now())
        else:
            known.update(push_since=None)
    return _notifications(request)


@router.put("/notifications/rule", response={200: NotificationsOut, 422: Error})
def set_notify_rule(request: HttpRequest, body: NotifyRuleIn) -> dict[str, Any] | Status[Error]:
    """How the owner wants to hear of a group, or of one of its own set apart from it."""
    if (
        body.group not in notify.GROUPS
        or (body.how is None and not body.which)
        or (body.how == "summary" and body.group in notify.NO_SUMMARY)
    ):
        return Status(422, Error(detail="There is no such setting."))
    notify.set_rule(body.group, body.which, body.how)
    return _notifications(request)


@router.put("/notifications/phone", response={200: NotificationsOut, 422: Error})
def set_phone(request: HttpRequest, body: PhoneIn) -> dict[str, Any] | Status[Error]:
    """From the iPhone app: where Apple can reach it, and its own switch."""
    if body.time_zone not in available_timezones():
        return Status(422, Error(detail="That time zone is not known."))
    # An app signed in to a second time has the same address: one of its sign-ins has it.
    Device.objects.filter(push_token=body.token).exclude(
        session_key=request.session.session_key
    ).update(push_token="", push_since=None)
    device = get_object_or_404(Device, session_key=request.session.session_key)
    device.push_token, device.push_topic = body.token, body.topic
    if body.on is not None and body.on != bool(device.push_since):
        device.push_since = timezone.now() if body.on else None
    device.save(update_fields=["push_token", "push_topic", "push_since"])
    prefs = Preferences.load()
    prefs.time_zone = body.time_zone
    prefs.save(update_fields=["time_zone"])
    return _notifications(request)


@router.post("/notifications/test", response={204: None, 409: Error, 502: Error})
def test_notification(request: HttpRequest) -> Status[None] | Status[Error]:
    """Sends one now, so that the owner sees that it works, or is told why it does not."""
    if not push.configured():
        return Status(409, Error(detail="This Munim has no Apple key to send with."))
    try:
        went = push.send(notify.alert("Munim", "This is a test. Notifications work."))
    except push.Unsent as problem:
        return Status(502, Error(detail=str(problem)))
    if not went:
        return Status(409, Error(detail="No iPhone is switched on."))
    return Status(204, None)


@router.get("/counts", response=Counts)
def counts(request: HttpRequest) -> Counts:
    """The numbers beside the sidebar's rows."""
    shown = mutes.visible(Item.objects.order_by())
    by_source = dict(shown.values_list("source").annotate(n=Count("id")))
    day = shown.filter(published_at__gte=timezone.now() - timedelta(days=1))
    fresh = dict(day.values_list("source").annotate(n=Count("id")))
    # The latest look at each source. A page the owner saved is not one.
    looks = Activity.objects.exclude(source=Source.WEB).order_by("source", "-at")
    return Counts(
        stream=sum(by_source.values()),
        later=Item.objects.filter(later_at__isnull=False).count(),
        saved=Item.objects.filter(saved_at__isnull=False).count(),
        highlights=Highlight.objects.filter(book=None).count(),
        book_highlights=Highlight.objects.exclude(book=None).count(),
        watches=_this_week().filter(watch__on=True).count(),
        sources={code: by_source.get(code, 0) for code in Source.values},
        fresh={code: fresh.get(code, 0) for code in Source.values},
        problems=sum(bool(look.problem) for look in looks.distinct("source")),
        books=Book.objects.count(),
        begun=shown.filter(progress__gt=STARTED, progress__lt=FINISHED).count()
        + Book.objects.filter(shelf=Book.Shelf.READING).count(),
    )


class ActivityOut(Schema):
    """One line of the activity log: a run of a source, a search of X, a page saved, or a
    call to a model."""

    at: datetime
    # A source's code, or AI for a call to a model.
    source: Literal["X", "HN", "YT", "RSS", "WEB", "NL", "AI"]
    # What was asked for: "12 feeds", a watch's name, a page's address, a feature and its model.
    what: str
    # How many new items came of it. For X, how many posts it returned: what was charged for.
    found: int
    problem: str
    # For a call to a model: its tokens, and what it cost if its model had a price.
    tokens_in: int | None = None
    tokens_out: int | None = None
    cost: float | None = None


# As many lines as a screen is given unless it asks for more: about a day of an install with
# everything on. The most is more than thirty days of one.
ACTIVITY_LINES = 300
MOST_LINES = 20_000


@router.get("/activity", response=list[ActivityOut])
def list_activity(
    request: HttpRequest,
    show: Literal["all", "problems", "x", "ai"] = "all",
    limit: int = ACTIVITY_LINES,
) -> list[ActivityOut]:
    """What Munim fetched in the last thirty days, newest first: every run of a source, every
    search of X, every page saved and every call to a model. `show` narrows it to what went
    wrong, to X, or to the calls to a model. A list exactly `limit` long may have more."""
    limit = max(1, min(limit, MOST_LINES))
    since = timezone.now() - activity.KEEP
    lines: list[ActivityOut] = []
    if show != "ai":
        runs = Activity.objects.filter(at__gte=since).order_by("-at")
        if show == "problems":
            runs = runs.exclude(problem="")
        if show == "x":
            runs = runs.filter(source=Source.X)
        lines += [
            # Validated, so that a source's code is read as one of those the screens know.
            ActivityOut.model_validate(
                {
                    "at": r.at,
                    "source": r.source,
                    "what": r.what,
                    "found": r.found,
                    "problem": r.problem,
                }
            )
            for r in runs[:limit]
        ]
    if show in ("all", "ai"):
        lines += [
            ActivityOut(
                at=call.at,
                source="AI",
                what=f"{Feature(call.feature).label} · {call.model}",
                found=0,
                problem="",
                tokens_in=call.tokens_in,
                tokens_out=call.tokens_out,
                cost=None if call.cost is None else float(call.cost),
            )
            for call in Usage.objects.filter(at__gte=since).order_by("-at")[:limit]
        ]
    return sorted(lines, key=lambda line: line.at, reverse=True)[:limit]
