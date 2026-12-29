"""Mutes, and what they hide."""

from typing import Any, Literal

from django.http import HttpRequest
from ninja import Field, Query, Router, Schema, Status

from account.auth import Open
from reader import icons, mutes
from reader.api.shapes import Error, SourceCode
from reader.models import Mute

router = Router(tags=["reader"], auth=Open())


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
