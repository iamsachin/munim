"""The API of Discover: what the owner asked to read about, and what was found."""

from datetime import datetime
from typing import Any, Literal

from django.db import transaction
from django.http import HttpRequest, HttpResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Router, Schema, Status

from account.auth import Open
from reader import discover, images, tasks
from reader.api.images import _image
from reader.api.shapes import Error
from reader.models import Discovery

router = Router(tags=["discover"], auth=Open())

Kind = Literal["Articles", "Long reads", "Papers", "Discussions"]
Since = Literal["any", "year", "month"]
Level = Literal["new", "familiar", "deep"]
Size = Literal["few", "shelf"]


class DiscoverIn(Schema):
    question: str = Field(max_length=500)
    kinds: list[Kind] = Field([], max_length=4)
    since: Since = "any"
    level: Level = "new"
    size: Size = "few"


class AgainIn(Schema):
    # What to look for instead: "Newer", or the owner's own words.
    wants: str = Field(max_length=300)


class DiscoverPatch(Schema):
    keep: bool | None = None
    # The address of a piece that is not for the owner, or of one to be shown again.
    gone: str | None = None
    back: str | None = None


class Step(Schema):
    did: Literal["searched", "opened", "left", "choosing"]
    what: str


class Piece(Schema):
    """Something to read. All but `why` and `group` is what the page says of itself."""

    url: str
    title: str
    site: str
    minutes: int
    # The day it was published, where the page says so: 2026-11-14.
    date: str
    picture: str | None
    # The feed the page names as its site's, to follow; empty if it names none.
    feed: str
    # Of the first look: `start`, `deeper` or `other`. Of a later one: `more` (what was asked
    # for is in `asked`), or `week`.
    group: Literal["start", "deeper", "other", "more", "week"]
    asked: str = ""
    why: str
    # The item it is, if it is in Munim already.
    item_id: int | None


class LeftOut(Schema):
    url: str
    title: str
    why: str


class DiscoveryOut(Schema):
    # 0 for one that could not be asked, which is not kept.
    id: int
    question: str
    kinds: list[Kind]
    since: Since
    level: Level
    size: Size
    status: Literal["asked", "done", "failed"]
    steps: list[Step]
    lead: str
    pieces: list[Piece]
    left: list[LeftOut]
    looked: int
    keep: bool
    asked_at: datetime
    problem: str
    needs: Literal["", "model", "limit"]


class DiscoveryRow(Schema):
    id: int
    question: str
    pieces: int
    looking: bool
    keep: bool
    asked_at: datetime


class Idea(Schema):
    why: str
    question: str


class DiscoveriesOut(Schema):
    earlier: list[DiscoveryRow]
    # What to begin with, from the owner's own reading. No model makes them.
    ideas: list[Idea]


@router.get("/discoveries", response=DiscoveriesOut)
def list_discoveries(request: HttpRequest) -> dict[str, Any]:
    """What was looked for, the latest first, and ideas. Nothing is sent by asking this."""
    rows = Discovery.objects.defer("left", "steps")[:100]
    return {
        "earlier": [
            {
                "id": row.pk,
                "question": row.question,
                "pieces": sum(1 for piece in row.pieces if not piece.get("gone")),
                "looking": row.done_at is None,
                "keep": row.keep,
                "asked_at": row.asked_at,
            }
            for row in rows
        ],
        "ideas": discover.ideas(),
    }


@router.get("/discoveries/{discovery_id}", response=DiscoveryOut)
def get_discovery(request: HttpRequest, discovery_id: int) -> dict[str, Any]:
    return discover.shown(get_object_or_404(Discovery, pk=discovery_id))


@router.post("/discoveries", response={200: DiscoveryOut, 422: Error})
def start_discovery(request: HttpRequest, body: DiscoverIn) -> dict[str, Any] | Status[Error]:
    """Looks for pieces to read; the worker does it. What stops it being asked at all is its
    answer at once, and is not kept."""
    question = body.question.replace("\x00", "").strip()
    if not question:
        return Status(422, Error(detail="Say what you want to read about."))
    row = Discovery(**{**body.model_dump(), "question": question})
    row.problem, needs = discover.refusal()
    if row.problem:
        return {**discover.shown(row), "needs": needs}
    discover.begin(row, Discovery.Again.FIRST)
    tasks.look_for.defer(discovery_id=row.pk)
    return discover.shown(row)


@router.post("/discoveries/{discovery_id}/again", response={200: DiscoveryOut, 422: Error})
def look_again(
    request: HttpRequest, discovery_id: int, body: AgainIn
) -> dict[str, Any] | Status[Error]:
    """Looks for more of the same question, as the owner now says. What was found stays."""
    wants = body.wants.replace("\x00", "").strip()
    with transaction.atomic():
        row = get_object_or_404(Discovery.objects.select_for_update(), pk=discovery_id)
        if row.done_at is None:
            return discover.shown(row)
        problem, needs = discover.refusal()
        if problem:
            return {**discover.shown(row), "status": "failed", "problem": problem, "needs": needs}
        # With nothing found yet, it is the first look once more.
        again = Discovery.Again.MORE if row.pieces and wants else Discovery.Again.FIRST
        if row.pieces and not wants:
            return Status(422, Error(detail="Say what to look for instead."))
        discover.begin(row, again, wants)
        tasks.look_for.defer(discovery_id=row.pk)
    return discover.shown(row)


@router.post("/discoveries/{discovery_id}/stop", response={200: DiscoveryOut, 204: None})
def stop_discovery(request: HttpRequest, discovery_id: int) -> dict[str, Any] | Status[None]:
    """Stops looking: the worker sees it and hangs up. What an earlier look found stays; with
    nothing found, nothing is kept."""
    row = get_object_or_404(Discovery, pk=discovery_id)
    if row.done_at is None:
        if not row.pieces:
            row.delete()
            return Status(204, None)
        Discovery.objects.filter(pk=row.pk).update(done_at=timezone.now(), steps=[])
        row.refresh_from_db()
    return discover.shown(row)


@router.patch("/discoveries/{discovery_id}", response=DiscoveryOut)
def change_discovery(
    request: HttpRequest, discovery_id: int, body: DiscoverPatch
) -> dict[str, Any]:
    with transaction.atomic():
        row = get_object_or_404(Discovery.objects.select_for_update(), pk=discovery_id)
        if body.keep is not None:
            row.keep = body.keep
        for piece in row.pieces:
            if piece["url"] == body.gone:
                piece["gone"] = True
            elif piece["url"] == body.back:
                piece.pop("gone", None)
        row.save(update_fields=["keep", "pieces"])
    return discover.shown(row)


@router.delete("/discoveries/{discovery_id}", response={204: None})
def remove_discovery(request: HttpRequest, discovery_id: int) -> Status[None]:
    """Removes it and what it found. What was saved from it stays."""
    get_object_or_404(Discovery, pk=discovery_id).delete()
    return Status(204, None)


@router.get("/discoveries/{discovery_id}/pictures/{n}", include_in_schema=False)
def get_picture(request: HttpRequest, discovery_id: int, n: int) -> HttpResponse:
    """The picture a piece's page publishes for link previews, fetched through this server."""
    row = get_object_or_404(Discovery, pk=discovery_id)
    if n >= len(row.pieces) or not row.pieces[n]["picture"]:
        return HttpResponse(status=404)
    try:
        return _image(row.pieces[n]["picture"])
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")
