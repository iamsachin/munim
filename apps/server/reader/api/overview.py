"""The counts beside each screen's name, and the activity log."""

from datetime import datetime, timedelta
from typing import Literal

from django.db.models import Count
from django.http import HttpRequest
from django.utils import timezone
from ninja import Router, Schema

from account.auth import Open
from ai.models import Feature, Usage
from reader import activity, mutes
from reader.api.watches import _this_week
from reader.models import Activity, Book, Highlight, Item, Source, begun

router = Router(tags=["reader"], auth=Open())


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
        begun=shown.filter(begun()).count() + Book.objects.filter(shelf=Book.Shelf.READING).count(),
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
