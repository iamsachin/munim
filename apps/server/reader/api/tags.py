"""Tags, of items and of highlights."""

from typing import Annotated

from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from ninja import Field, Router, Schema

from account.auth import Open
from reader import tags
from reader.api.highlights import _HIGHLIGHTS, HighlightOut, _highlight
from reader.api.items import ItemOut, _row
from reader.models import Item

router = Router(tags=["reader"], auth=Open())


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
