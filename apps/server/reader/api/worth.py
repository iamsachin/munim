"""Is it worth reading?"""

from typing import Literal

from django.http import Http404, HttpRequest
from django.shortcuts import get_object_or_404
from ninja import Field, Query, Router, Schema, Status

from account.auth import Open
from reader import feeds, pages, tasks, worth
from reader.api.shapes import Error
from reader.models import Item, Worth

router = Router(tags=["reader"], auth=Open())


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
