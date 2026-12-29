"""The daily and the weekly digest."""

from datetime import date, datetime
from typing import Any
from urllib.parse import urlsplit
from zoneinfo import available_timezones

from django.db import transaction
from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from ninja import Field, Router, Schema, Status
from procrastinate.exceptions import AlreadyEnqueued

from account.auth import Open
from account.models import Preferences
from reader import digest, previews, tasks
from reader.api.asks import Cite
from reader.api.items import _opening, _stands_for
from reader.api.shapes import DigestKind, Error
from reader.models import Digest, Item, Source

router = Router(tags=["reader"], auth=Open())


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
