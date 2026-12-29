"""The feeds the owner follows, and sites worth following."""

from datetime import datetime
from typing import Any

from django.db import transaction
from django.db.models import Count
from django.http import HttpRequest
from ninja import Field, Router, Schema, Status

from account.auth import Open
from reader import activity, feeds, suggest
from reader.api.shapes import Error
from reader.models import Feed, Source, kept

router = Router(tags=["reader"], auth=Open())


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


# How many articles a feed has, and how many of them the owner keeps: those outlive it.
_COUNTED = Feed.objects.annotate(
    articles=Count("items", distinct=True),
    kept=Count("items", distinct=True, filter=kept("items__")),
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
        for item in feed.items.filter(kept()).distinct():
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
