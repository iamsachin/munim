"""Watches, and what each found."""

from datetime import datetime
from typing import Literal

from django.db import transaction
from django.db.models import Count, Max, QuerySet
from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Router, Schema, Status
from procrastinate.exceptions import AlreadyEnqueued

from account.auth import Open
from reader import icons, mutes, tasks, watches
from reader.api.items import MOST_ITEMS
from reader.api.shapes import Error, SourceCode
from reader.models import Match, Watch

router = Router(tags=["reader"], auth=Open())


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
