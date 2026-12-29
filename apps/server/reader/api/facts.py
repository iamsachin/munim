"""Fact check and Explain, of words the owner selected."""

from typing import Any, Literal

from django.db import transaction
from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from ninja import Field, Router, Schema, Status

from account.auth import Open
from reader import facts, tasks
from reader.api.highlights import _nothing
from reader.api.shapes import Error
from reader.models import FactCheck, Item

router = Router(tags=["reader"], auth=Open())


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
