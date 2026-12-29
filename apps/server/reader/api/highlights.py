"""Highlights and the Pencil's marks, in items, answers, digests and books."""

from datetime import date, datetime
from typing import TYPE_CHECKING, Annotated, Any, Literal

from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from ninja import Field, Router, Schema, Status

from account.auth import Open
from reader import books, highlights, icons, images
from reader.api.shapes import DigestKind, Error, SourceCode
from reader.models import Ask, Book, Digest, Highlight, Item

if TYPE_CHECKING:
    from reader.api.facts import FactIn

router = Router(tags=["reader"], auth=Open())


MarkKind = Literal["highlight", "underline", "circle", "bar", "picture", "note"]


NoteHow = Literal["typed", "written", "spoken"]


Colour = Literal["amber", "blue", "red", "violet"]


# Where a line goes, as x and y in turn. The most a line and a drawing may have is far more than
# a hand draws, and keeps one highlight from being megabytes.
Points = Annotated[
    list[Annotated[float, Field(ge=-10_000, le=10_000, allow_inf_nan=False)]],
    Field(min_length=2, max_length=4000),
]


_Lines = Annotated[int, Field(ge=0, le=1000)]


class Stroke(Schema):
    """A line the owner drew with a Pencil on words or on a picture. Its points are placed
    within the box round its words, or the picture's own: 0 to 1 across and 0 to 1 down."""

    points: Points
    # The words it was drawn on, as characters of the unit, and how many lines they took up: on
    # another number of lines the shape no longer fits, and is drawn neatly instead.
    start: int = Field(0, ge=0)
    end: int = Field(0, ge=0)
    lines: _Lines = 0
    # Drawn with the highlighter, which is broad and seen through.
    broad: bool = False


class Ink(Schema):
    """A handwritten note: the size it was written at, and its lines. With no lines it is none:
    sent so, it takes the handwriting away (the iPad's client cannot send a null)."""

    width: float = Field(gt=0, le=2000, allow_inf_nan=False)
    height: float = Field(gt=0, le=10_000, allow_inf_nan=False)
    lines: list[Points] = Field(max_length=1500)
    # How much it is tidied where the iPad shows it: each note keeps what was chosen for it.
    tidy: Literal["off", "light", "medium", "strong", "neat"] = "off"


class HighlightPlace(Schema):
    """A highlight as the text it is in needs it: where it is, how it is marked, and its note.
    An iPhone keeps items offline, so whatever is added here has a default."""

    id: int
    # Null for the item's own text, or the number of the reply it is in.
    reply: int | None
    # Which run of text there (paragraph, heading, list item), and the characters within it. For
    # a drawing on a picture, the picture's number in its address.
    unit: int
    start: int
    end: int
    # The unit it ends in, if that is a later one: `end` is counted there.
    end_unit: int | None = None
    # Its words; those of several units are on a line each.
    quote: str
    kind: MarkKind = "highlight"
    strokes: list[Stroke] = []
    note: str = ""
    how: NoteHow = "typed"
    ink: Ink | None = None
    colour: Colour = "amber"


Strokes = Annotated[list[Stroke], Field(max_length=300)]


def _nothing(place: "HighlightIn | FactIn | Highlight") -> bool:
    """Whether a place has no characters in it. One that ends in a later unit has some."""
    if place.end_unit is None:
        return place.end <= place.start
    return place.end_unit <= place.unit


_Note = Annotated[str, Field(max_length=2000)]


class HighlightIn(Schema):
    reply: int | None = Field(None, ge=0)
    unit: int = Field(ge=0)
    start: int = Field(ge=0)
    end: int = Field(gt=0)
    end_unit: int | None = Field(None, ge=0)
    # Empty only for a drawing on a picture.
    quote: str = Field(max_length=5000)
    kind: MarkKind = "highlight"
    strokes: Strokes = []
    note: _Note = ""
    how: NoteHow = "typed"
    ink: Ink | None = None
    colour: Colour = "amber"


class HighlightOut(HighlightPlace):
    """A highlight in the list of them all, with what it was taken from."""

    created_at: datetime
    # The owner's tags for the highlight itself, by name.
    tags: list[str]
    # One of these: the item it is in, the question whose answer it is in, the digest or the book.
    item_id: int | None
    ask_id: int | None
    digest_id: int | None = None
    digest_kind: DigestKind | None = None
    digest_day: date | None = None
    book_id: int | None = None
    # In a book, the letters before it, which its page is told from.
    at: int | None = None
    # The picture it is drawn on.
    picture: str | None = None
    # Null for a passage of an answer or a digest, which is told by its question or its day, and
    # for one of a book.
    source: SourceCode | None
    title: str
    origin: str
    icon: str | None


class HighlightChange(Schema):
    """What to change of a highlight: what is left out stays."""

    note: _Note | None = None
    how: NoteHow | None = None
    # Null, or one with no lines, takes the handwriting away.
    ink: Ink | None = None
    # Its lines and the words they are on, all together: one more was drawn, or one rubbed out.
    strokes: Strokes | None = None
    start: int | None = Field(None, ge=0)
    end: int | None = Field(None, gt=0)
    quote: str | None = Field(None, max_length=5000)
    colour: Colour | None = None


def _highlight(highlight: Highlight) -> HighlightOut:
    item, asked, written = highlight.item, highlight.ask, highlight.digest
    drawn_on = item and highlight.kind == Highlight.Kind.PICTURE
    return HighlightOut(
        **HighlightPlace.model_validate(highlight).model_dump(),
        created_at=highlight.created_at,
        tags=sorted(tag.name for tag in highlight.tags.all()),
        item_id=highlight.item_id,
        ask_id=highlight.ask_id,
        digest_id=highlight.digest_id,
        digest_kind=written.kind if written else None,  # type: ignore[arg-type]
        digest_day=written.day if written else None,
        book_id=highlight.book_id,
        at=highlight.at,
        picture=f"/api/items/{item.pk}/images/{highlight.unit}" if item and drawn_on else None,
        source=item.source if item else None,  # type: ignore[arg-type]
        title=highlights.title_of(highlight),
        origin=(item.feed.title if item.feed else item.origin)
        if item
        else highlight.book.author
        if highlight.book
        else "Ask"
        if asked
        else "Digest",
        icon=icons.address_of(item) if item else None,
    )


# A highlight shows its item's name and source, never its text.
_HIGHLIGHTS = Highlight.objects.select_related("item__feed", "ask", "digest", "book").defer(
    "book__contents",
    "book__images",
    "book__about",
    "digest__sections",
    "digest__lead",
    *(f"item__{name}" for name in ("comments", "search", "folded", "blocks", "body", "said")),
)


@router.get("/highlights", response=list[HighlightOut])
def list_highlights(request: HttpRequest, books: bool = False) -> list[HighlightOut]:
    """Every highlight, newest first. Those of books are given only to an app that asks for
    them: to one that does not know books they look like words a model wrote."""
    listed = _HIGHLIGHTS if books else _HIGHLIGHTS.filter(book=None)
    return [_highlight(h) for h in listed.prefetch_related("tags")]


@router.get("/highlights/today", response=list[HighlightOut])
def todays_highlights(request: HttpRequest, books: bool = False) -> list[HighlightOut]:
    """Three of the owner's highlights, the same three all day, those not shown for longest
    first (owner's request, 2026-12-25). Those in books are among them only for an app that
    asks (`books`)."""
    chosen = _HIGHLIGHTS.filter(pk__in=highlights.todays(books=books)).order_by("created_at", "pk")
    return [_highlight(h) for h in chosen.prefetch_related("tags")]


class MarkdownIn(Schema):
    # The highlights to write out, by number; left out, all of them.
    ids: list[int] | None = None


class MarkdownOut(Schema):
    markdown: str


@router.post("/highlights/markdown", response=MarkdownOut)
def highlights_as_markdown(request: HttpRequest, body: MarkdownIn) -> dict[str, str]:
    """Highlights as one Markdown file, grouped by what each is from. It changes nothing: it is
    a POST because a long list of numbers does not fit in an address."""
    wanted = _HIGHLIGHTS if body.ids is None else _HIGHLIGHTS.filter(pk__in=body.ids)
    return {"markdown": highlights.markdown(wanted)}


def _written(ink: Ink | None) -> dict[str, Any] | None:
    return ink.model_dump() if ink and ink.lines else None


def _mark(
    body: HighlightIn,
    item: Item | None = None,
    asked: Ask | None = None,
    written: Digest | None = None,
    book: Book | None = None,
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an item, an answer, a digest or a book, or draws on one of an item's
    pictures. Marking the same words twice in the same way gives back the first highlight."""
    quote = body.quote.strip()
    said = {"note": body.note.strip(), "how": body.how, "ink": _written(body.ink)}
    strokes = [stroke.model_dump() for stroke in body.strokes]
    made: dict[str, Any] = {"quote": quote, "strokes": strokes, "colour": body.colour, **said}
    if book:
        made["at"] = books.place_of(book, body.unit, body.start)[2]
    place = {
        "item": item,
        "ask": asked,
        "digest": written,
        "book": book,
        "reply": body.reply if item else None,
        "kind": body.kind,
        "unit": body.unit,
        "start": body.start,
        "end": body.end,
        "end_unit": body.end_unit,
    }
    if body.kind == "picture":
        try:
            if item is None or body.reply is not None or not strokes:
                raise images.ImageProblem
            images.source_of(item, body.unit)
        except images.ImageProblem:
            return Status(422, Error(detail="There is no such picture to draw on."))
        return Status(201, _highlight(Highlight.objects.create(**place, **{**made, "quote": ""})))
    if _nothing(body) or not quote:
        return Status(422, Error(detail="A highlight needs some text."))
    if body.kind == "note":
        if not said["note"] and not said["ink"]:
            return Status(422, Error(detail="A note needs some words."))
        return Status(201, _highlight(Highlight.objects.create(**place, **made)))
    highlight, _ = Highlight.objects.get_or_create(**place, defaults=made)
    return Status(201, _highlight(highlight))


@router.post("/items/{item_id}/highlights", response={201: HighlightOut, 422: Error})
def add_highlight(
    request: HttpRequest, item_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an item's text or of one of its replies."""
    return _mark(body, item=get_object_or_404(Item.objects.select_related("feed"), pk=item_id))


@router.post("/asks/{ask_id}/highlights", response={201: HighlightOut, 422: Error})
def add_answer_highlight(
    request: HttpRequest, ask_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of an answer. `unit` is the number of the line it is in, counting only
    lines that have words."""
    asked = get_object_or_404(Ask, pk=ask_id)
    # An answer still being written may yet be dropped, if its provider fails part way.
    if asked.answered_at is None or not asked.answer:
        return Status(422, Error(detail="There is no finished answer to highlight."))
    return _mark(body, asked=asked)


@router.post("/digests/{kind}/{day}/highlights", response={201: HighlightOut, 422: Error})
def add_digest_highlight(
    request: HttpRequest, kind: DigestKind, day: date, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of a digest. `unit` 0 is its lead; then each section is two, its heading
    and its text."""
    written = get_object_or_404(Digest, kind=kind, day=day)
    # One not yet written is written over when it is.
    if not written.lead:
        return Status(422, Error(detail="There is no written digest to highlight."))
    return _mark(body, written=written)


@router.post("/books/{book_id}/highlights", response={201: HighlightOut, 422: Error})
def add_book_highlight(
    request: HttpRequest, book_id: int, body: HighlightIn
) -> Status[HighlightOut] | Status[Error]:
    """Marks a passage of a book. `unit` is counted through the whole book."""
    return _mark(body, book=get_object_or_404(Book, pk=book_id))


@router.patch("/highlights/{highlight_id}", response={200: HighlightOut, 422: Error})
def change_highlight(
    request: HttpRequest, highlight_id: int, body: HighlightChange
) -> Status[HighlightOut] | Status[Error]:
    """Changes a highlight's note, or what is drawn. An empty note removes it."""
    highlight = get_object_or_404(_HIGHLIGHTS, pk=highlight_id)
    # Of these only the handwriting may be null: that takes it away.
    given = {
        name: value
        for name, value in body.model_dump(exclude_unset=True).items()
        if value is not None or name == "ink"
    }
    if "ink" in given:
        given["ink"] = _written(body.ink)
    for name, value in given.items():
        setattr(highlight, name, value.strip() if name in ("note", "quote") else value)
    if _nothing(highlight) or not (highlight.quote or highlight.kind == "picture"):
        return Status(422, Error(detail="A highlight needs some text."))
    # What stands without handwriting and was not spoken was typed, as in the web app.
    if (
        "how" not in given
        and not highlight.ink
        and (not highlight.note or highlight.how == "written")
    ):
        given["how"] = highlight.how = "typed"
    if given:
        highlight.save(update_fields=[*given])
    return Status(200, _highlight(highlight))


@router.delete("/highlights/{highlight_id}", response={204: None})
def remove_highlight(request: HttpRequest, highlight_id: int) -> Status[None]:
    Highlight.objects.filter(pk=highlight_id).delete()
    return Status(204, None)
