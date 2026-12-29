"""Ask: questions, and the conversations they are in."""

from datetime import datetime
from typing import Literal

from django.http import HttpRequest
from django.utils import timezone
from ninja import Field, Router, Schema, Status

from account.auth import Open
from reader import ask, tasks
from reader.api.items import MOST_ITEMS
from reader.api.shapes import SourceCode
from reader.models import Ask, Feed, Item

router = Router(tags=["reader"], auth=Open())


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
