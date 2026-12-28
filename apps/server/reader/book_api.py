"""The API of the owner's books: the shelf, and reading one."""

from dataclasses import asdict
from datetime import datetime
from typing import Annotated, Any, Literal

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import validate_email
from django.db import transaction
from django.db.models import Count, F, Q, Sum
from django.db.models.functions import Coalesce
from django.http import FileResponse, HttpRequest, HttpResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, File, Router, Schema, Status
from ninja.files import UploadedFile

from account.auth import Open
from reader import ask, books, feeds, openlibrary, tasks, wiktionary
from reader.api import (
    Code,
    Error,
    FactIn,
    FactOut,
    Heading,
    ListBlock,
    Paragraph,
    Quote,
    Table,
    ask_about,
)
from reader.models import Ask, Book, BookMail, Bookmark, BookSession, FactCheck

router = Router(tags=["books"], auth=Open())

Shelf = Literal["reading", "want", "done"]
Cover = Literal["", "file", "found"]


class Picture(Schema):
    type: Literal["image"]
    src: str
    alt: str


class Break(Schema):
    """A gap between two scenes, which a printed book leaves or marks with stars."""

    type: Literal["break"]


BookBlock = Annotated[
    Paragraph | Heading | Quote | ListBlock | Table | Code | Picture | Break,
    Field(discriminator="type"),
]


class BookOut(Schema):
    id: int
    title: str
    author: str
    year: int | None
    shelf: Shelf
    # The owner's stars, 0 for none.
    rating: int
    # Where its cover is, at Munim's server. Without one the app draws it.
    cover: str | None
    # How long it is in letters, and how many of them are before the owner's place.
    letters: int
    at: int
    # The chapter the owner is in.
    chapter: str
    # The series it is in, and its number there. Often empty.
    series: str
    series_number: str
    # Whether it came by mail.
    mailed: bool
    added_at: datetime
    read_at: datetime | None
    finished_at: datetime | None


class PartOut(Schema):
    """A part of the book that begins on a page of its own."""

    # The chapter it is in, and whether that begins here.
    title: str
    begins: bool
    # Its first unit, counted through the whole book, and the letters before it.
    first: int
    start: int


class BookLine(Schema):
    text: str
    depth: int
    unit: int
    at: int


class BookmarkOut(Schema):
    id: int
    unit: int
    char: int
    at: int
    words: str


class BookDetail(BookOut):
    # From Open Library, or else from the file. Often empty.
    about: str
    about_in_file: bool
    publisher: str
    translator: str
    genres: list[str]
    isbn: str
    # Whether it was found at Open Library.
    found: bool
    # The covers there are to choose from, each with where it is; "" is the one the app draws.
    covers: list["CoverOut"]
    format: str
    size: int
    # As the book says it: "en", "en-GB". For hyphens, and for reading aloud. Often empty.
    language: str
    # Where the owner is: a unit of the book and a character in it.
    unit: int
    char: int
    parts: list[PartOut]
    contents: list[BookLine]
    bookmarks: list[BookmarkOut]


class CoverOut(Schema):
    cover: Cover
    src: str | None


class PartText(Schema):
    blocks: list[BookBlock]


class BookPatch(Schema):
    title: str | None = Field(default=None, min_length=1, max_length=500)
    author: str | None = Field(default=None, max_length=300)
    shelf: Shelf | None = None
    rating: int | None = Field(default=None, ge=0, le=5)
    cover: Cover | None = None


class BookPlace(Schema):
    # No more than a column of the database holds.
    unit: int = Field(ge=0, le=2**31 - 1)
    char: int = Field(ge=0, le=2**31 - 1)


class BookPlaced(Schema):
    at: int
    shelf: Shelf


class BookFound(Schema):
    """A place in a book that has the words searched for."""

    unit: int
    start: int
    end: int
    at: int
    chapter: str
    # The words themselves, and a little of the text on each side.
    before: str
    words: str
    after: str


class BookMatch(Schema):
    """A book Open Library knows."""

    key: str
    title: str
    author: str
    year: int | None


class DetailsIn(Schema):
    # The one the owner chose of what was found. Without it Munim looks for the book itself.
    key: str = Field(default="", pattern=r"^(/works/OL\d{1,15}W)?$")
    # Whether what the file says of itself is read again first.
    again: bool = False


def _cover(book: Book, which: str) -> str | None:
    """Where a cover is. The time it was written is in its address, so that a new one is seen."""
    file = books.folder(book) / f"cover-{which}"
    if not which or not file.exists():
        return None
    return f"/api/books/{book.pk}/cover/{which}?v={int(file.stat().st_mtime)}"


def _chapter(book: Book) -> str:
    return next((line["text"] for line in reversed(book.contents) if line["at"] <= book.at), "")


def _book(book: Book) -> dict[str, Any]:
    return {
        "id": book.pk,
        "title": book.title,
        "author": book.author,
        "year": book.year,
        "shelf": book.shelf,
        "rating": book.rating,
        "cover": _cover(book, book.cover),
        "letters": book.letters,
        "at": book.at,
        "chapter": _chapter(book),
        "series": book.series,
        "series_number": book.series_number,
        "mailed": book.mailed,
        "added_at": book.added_at,
        "read_at": book.read_at,
        "finished_at": book.finished_at,
    }


def _marks(book: Book) -> list[dict[str, Any]]:
    return [dict(m) for m in book.bookmarks.values("id", "unit", "char", "at", "words")]


def _detail(book: Book) -> dict[str, Any]:
    there = [(which, _cover(book, which)) for which in ("file", "found")]
    return {
        **_book(book),
        "about": book.about,
        "about_in_file": book.about_in_file,
        "publisher": book.publisher,
        "translator": book.translator,
        "genres": book.genres,
        "isbn": book.isbn,
        "found": bool(book.work),
        "covers": [
            *({"cover": which, "src": src} for which, src in there if src),
            {"cover": "", "src": None},
        ],
        "format": book.format,
        "size": book.size,
        "language": book.language,
        "unit": book.unit,
        "char": book.char,
        "parts": list(book.parts.values("title", "begins", "first", "start")),
        "contents": book.contents,
        "bookmarks": _marks(book),
    }


@router.get("/books", response=list[BookOut])
def list_books(request: HttpRequest) -> list[dict[str, Any]]:
    """The shelf: what was read last comes first, then what was added last."""
    shelf = sorted(Book.objects.all(), key=lambda book: book.read_at or book.added_at, reverse=True)
    return [_book(book) for book in shelf]


@router.post("/books", response={200: BookDetail, 201: BookDetail, 422: Error})
def add_book(
    request: HttpRequest, file: File[UploadedFile]
) -> Status[dict[str, Any]] | Status[Error]:
    """Puts a file on the shelf: 201 if it is new there, 200 if that very file was there."""
    if (file.size or 0) > books.MAX_BYTES:
        return Status(422, Error(detail=books.TOO_LARGE))
    try:
        book, new = books.add(file, file.name or "")
    except books.BookProblem as problem:
        return Status(422, Error(detail=str(problem)))
    return Status(201 if new else 200, _detail(book))


class ReadSession(Schema):
    began_at: datetime
    seconds: int
    letters: int
    # What was read, as pairs of letters of the book: from, to.
    pieces: list[tuple[int, int]]
    # Whether it was read aloud to the owner.
    aloud: bool

    @staticmethod
    def resolve_aloud(session: BookSession) -> bool:
        return session.plain is not None


class BookRead(Schema):
    id: int
    title: str
    # How long it is, and how many of its letters are before the owner's place.
    letters: int
    at: int
    shelf: Shelf
    # How many sessions there were. In those the owner read themselves: how long, and how many
    # letters. In those read aloud to them the same, and how long that is at normal speed.
    sessions: int
    seconds: int
    read: int
    listened: int
    heard: int
    plain: int


class ReadingOut(Schema):
    # The books there was a session with, and the one being read. What was read last is first.
    books: list[BookRead]
    # The book being read, of the ones above, and each of its sessions.
    current: int | None
    sessions: list[ReadSession]


@router.get("/books/reading", response=ReadingOut)
def reading(request: HttpRequest) -> dict[str, Any]:
    """How long the owner has read, and how much: each book, and the one being read session by
    session."""
    own = Q(sessions__plain=None)
    counted = Book.objects.annotate(
        times=Count("sessions"),
        seconds=Coalesce(Sum("sessions__seconds", filter=own), 0),
        read=Coalesce(Sum("sessions__letters", filter=own), 0),
        listened=Coalesce(Sum("sessions__seconds", filter=~own), 0),
        heard=Coalesce(Sum("sessions__letters", filter=~own), 0),
        plain=Coalesce(Sum("sessions__plain"), 0),
    ).order_by(F("read_at").desc(nulls_last=True), "-id")
    rows = list(counted)
    now = next((b for b in rows if b.shelf == Book.Shelf.READING), None)
    return {
        "books": [
            {
                "id": b.pk,
                "title": b.title,
                "letters": b.letters,
                "at": b.at,
                "shelf": b.shelf,
                "sessions": b.times,
                "seconds": b.seconds,
                "read": b.read,
                "listened": b.listened,
                "heard": b.heard,
                "plain": b.plain,
            }
            for b in rows
            if b.times or b == now
        ],
        "current": now.pk if now else None,
        "sessions": list(now.sessions.all()) if now else [],
    }


class StopOut(Schema):
    """How far to read in so many minutes: to this many letters of the book, which is the end of
    the book, of the chapter named, or of a paragraph."""

    # The sitting it is for, which it takes up to half of.
    sitting: int
    minutes: int
    to: int
    ends: Literal["book", "chapter", "page"]
    chapter: str


class BookSitting(Schema):
    """The part of the book being read that a sitting on Today may hold, for each length."""

    id: int
    at: int
    stops: list[StopOut]


@router.get("/books/sitting", response=BookSitting | None)
def sitting(request: HttpRequest) -> dict[str, Any] | None:
    """For the book read last of those being read, or null if there is none with more to read."""
    reading = Book.objects.filter(shelf=Book.Shelf.READING, at__lt=F("letters") - 1)
    book = reading.order_by(F("read_at").desc(nulls_last=True), "-id").first()
    if book is None:
        return None
    return {
        "id": book.pk,
        "at": book.at,
        "stops": [
            {"sitting": round(half * 2), **asdict(stop)}
            for half, stop in zip(books.HALVES, books.stops(book), strict=True)
        ],
    }


class BookMailIn(Schema):
    # Where books are mailed to, and from which addresses. Both empty switches it off.
    address: str = Field(max_length=320)
    senders: list[str] = Field(max_length=20)


class BookMailOut(BookMailIn):
    # Whether this install can read mail at all: it has a key for Resend.
    can: bool
    # The domain newsletters arrive at, where the address for books can be too. Often empty.
    domain: str
    # Why the last one mailed is not on the shelf. Empty if it is.
    problem: str


def _book_mail() -> dict[str, Any]:
    state = BookMail.objects.first() or BookMail()
    return {
        "can": bool(settings.RESEND_KEY),
        "domain": settings.NEWSLETTER_ADDRESS.partition("@")[2],
        "address": state.address,
        "senders": state.senders,
        "problem": state.problem if state.address else "",
    }


@router.get("/books/mail", response=BookMailOut)
def book_mail(request: HttpRequest) -> dict[str, Any]:
    return _book_mail()


@router.put("/books/mail", response={200: BookMailOut, 422: Error})
def set_book_mail(request: HttpRequest, body: BookMailIn) -> Status[dict[str, Any]] | Status[Error]:
    """Sets where books are mailed to and who may send them."""
    address = body.address.strip().lower()
    senders = list(dict.fromkeys(one.strip().lower() for one in body.senders if one.strip()))
    if bool(address) != bool(senders):
        missing = "the address you send from" if address else "the address for books"
        return Status(422, Error(detail=f"Type {missing} as well, or leave both empty."))
    for one in [address, *senders] if address else []:
        try:
            validate_email(one)
        except ValidationError:
            return Status(422, Error(detail=f"{one[:100]} is not an email address."))
    if address and address == settings.NEWSLETTER_ADDRESS.lower():
        return Status(422, Error(detail="Newsletters arrive at that address. Choose another."))
    BookMail.objects.update_or_create(
        pk=1, defaults={"address": address, "senders": senders, "problem": ""}
    )
    return Status(200, _book_mail())


@router.get("/books/matches", response={200: list[BookMatch], 502: Error})
def search_catalogue(request: HttpRequest, q: str) -> list[dict[str, Any]] | Status[Error]:
    """What Open Library has for the words typed. One request to it for each search."""
    words = " ".join(q.split())[:200]
    try:
        found = openlibrary.matches(words) if words else []
    except feeds.FeedProblem as problem:
        return Status(502, Error(detail=str(problem)))
    return [
        {"key": m.key, "title": m.title, "author": m.author, "year": m.first_publish_year}
        for m in found
    ]


@router.get("/books/{book_id}", response=BookDetail)
def get_book(request: HttpRequest, book_id: int) -> dict[str, Any]:
    return _detail(get_object_or_404(Book, pk=book_id))


@router.patch("/books/{book_id}", response=BookDetail)
def change_book(request: HttpRequest, book_id: int, body: BookPatch) -> dict[str, Any]:
    book = get_object_or_404(Book, pk=book_id)
    changed = body.dict(exclude_none=True)
    for name, value in changed.items():
        setattr(book, name, value.replace("\x00", "").strip() if name == "title" else value)
    if body.shelf is not None:
        book.finished_at = (book.finished_at or timezone.now()) if body.shelf == "done" else None
        changed["finished_at"] = None
    book.save(update_fields=list(changed))
    return _detail(book)


@router.delete("/books/{book_id}", response={204: None})
def remove_book(request: HttpRequest, book_id: int) -> Status[None]:
    """Takes a book off the shelf, with its file, the owner's place and their bookmarks."""
    books.remove(get_object_or_404(Book, pk=book_id))
    return Status(204, None)


@router.post("/books/{book_id}/details", response={200: BookDetail, 502: Error})
def find_details(
    request: HttpRequest, book_id: int, body: DetailsIn
) -> dict[str, Any] | Status[Error]:
    """Asks Open Library for the book's year, description and cover. `found` says whether it
    has the book. The title and author change only for a match the owner chose."""
    book = get_object_or_404(Book, pk=book_id)
    if body.again:
        try:
            books.read_again(book)
        except books.BookProblem as problem:
            return Status(502, Error(detail=str(problem)))
    try:
        openlibrary.fill(book, body.key)
    except feeds.FeedProblem as problem:
        return Status(502, Error(detail=str(problem)))
    return _detail(book)


@router.get("/books/{book_id}/parts/{n}", response=PartText)
def get_part(request: HttpRequest, book_id: int, n: int) -> dict[str, Any]:
    """The text of one part, by its number in the book's list of parts."""
    book = get_object_or_404(Book, pk=book_id)
    part = get_object_or_404(book.parts, n=n)
    return {
        "blocks": [
            {
                "type": "image",
                "src": f"/api/books/{book.pk}/images/{block['n']}",
                "alt": block["alt"],
            }
            if block["type"] == "image"
            else block
            for block in part.blocks
        ]
    }


@router.put("/books/{book_id}/place", response=BookPlaced)
def set_place(request: HttpRequest, book_id: int, body: BookPlace) -> dict[str, Any]:
    """Notes where the owner is. A book that is read is among those being read, unless it was
    finished: looking something up in one does not begin it again."""
    book = get_object_or_404(Book, pk=book_id)
    book.unit, book.char, book.at, _ = books.place_of(book, body.unit, body.char)
    book.read_at = timezone.now()
    if book.shelf == Book.Shelf.WANT:
        book.shelf = Book.Shelf.READING
    book.save(update_fields=["unit", "char", "at", "read_at", "shelf"])
    return {"at": book.at, "shelf": book.shelf}


class PageRead(Schema):
    """A page the owner has left: the seconds it was in view, and the letters of the book that
    were read on it, from `start` to `end`. The two are the same if they went elsewhere."""

    seconds: int = Field(ge=0, le=2**31 - 1)
    start: int = Field(default=0, ge=0, le=2**31 - 1)
    end: int = Field(default=0, ge=0, le=2**31 - 1)


@router.post("/books/{book_id}/read", response={204: None})
def read_page(request: HttpRequest, book_id: int, body: PageRead) -> Status[None]:
    """Counts a page towards the owner's reading. Time in which nothing was turned for five
    minutes is left out, and so are pages passed too fast to be read."""
    book = get_object_or_404(Book, pk=book_id)
    books.count_page(book, body.seconds, body.start, body.end, timezone.now())
    return Status(204, None)


class Listened(Schema):
    """What was just read aloud: the seconds it played, the letters of the book that were said,
    and the speed."""

    seconds: int = Field(ge=0, le=4 * 3600)
    start: int = Field(ge=0, le=2**31 - 1)
    end: int = Field(ge=0, le=2**31 - 1)
    speed: float = Field(ge=0.5, le=3)


@router.post("/books/{book_id}/listened", response={204: None})
def listened(request: HttpRequest, book_id: int, body: Listened) -> Status[None]:
    """Counts what was read aloud towards the owner's reading, as sessions of its own."""
    book = get_object_or_404(Book, pk=book_id)
    books.count_listened(book, body.seconds, body.start, body.end, body.speed, timezone.now())
    return Status(204, None)


@router.get("/books/{book_id}/search", response=list[BookFound])
def search_book(request: HttpRequest, book_id: int, q: str) -> list[dict[str, Any]]:
    """Where the words are in the book: the first two hundred places."""
    book = get_object_or_404(Book, pk=book_id)
    words = q.strip()[:200]
    return books.search(book, words) if words else []


@router.post("/books/{book_id}/bookmarks", response=list[BookmarkOut])
def add_bookmark(request: HttpRequest, book_id: int, body: BookPlace) -> list[dict[str, Any]]:
    book = get_object_or_404(Book, pk=book_id)
    unit, char, at, words = books.place_of(book, body.unit, body.char)
    Bookmark.objects.get_or_create(
        book=book, unit=unit, char=char, defaults={"at": at, "words": words}
    )
    return _marks(book)


@router.delete("/books/{book_id}/bookmarks/{bookmark_id}", response=list[BookmarkOut])
def remove_bookmark(request: HttpRequest, book_id: int, bookmark_id: int) -> list[dict[str, Any]]:
    book = get_object_or_404(Book, pk=book_id)
    book.bookmarks.filter(pk=bookmark_id).delete()
    return _marks(book)


def _picture(content: bytes, kind: str) -> HttpResponse:
    response = HttpResponse(content, content_type=kind)
    response["Cache-Control"] = "private, max-age=31536000, immutable"
    # It is from a stranger's file: served only as the picture it claims to be, and inert.
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "default-src 'none'; sandbox"
    return response


# How the pictures a cover may be begin.
_BEGINS = {
    b"\xff\xd8": "image/jpeg",
    b"\x89P": "image/png",
    b"GI": "image/gif",
    b"RI": "image/webp",
}


@router.get("/books/{book_id}/cover/{which}", include_in_schema=False)
def get_cover(request: HttpRequest, book_id: int, which: Literal["file", "found"]) -> HttpResponse:
    book = get_object_or_404(Book, pk=book_id)
    file = books.folder(book) / f"cover-{which}"
    if not file.exists():
        return HttpResponse("There is no such cover.", status=404, content_type="text/plain")
    content = file.read_bytes()
    return _picture(content, _BEGINS.get(content[:2], "image/jpeg"))


@router.get("/books/{book_id}/images/{n}", include_in_schema=False)
def get_picture(request: HttpRequest, book_id: int, n: int) -> HttpResponse:
    try:
        return _picture(*books.picture(get_object_or_404(Book, pk=book_id), n))
    except books.BookProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


@router.get("/books/{book_id}/file", include_in_schema=False)
def get_file(request: HttpRequest, book_id: int) -> FileResponse:
    """The book as the file it came as, to be kept elsewhere."""
    book = get_object_or_404(Book, pk=book_id)
    response = FileResponse(
        (books.folder(book) / "original").open("rb"),
        as_attachment=True,
        filename=book.name,
        content_type="application/octet-stream",
    )
    response["X-Content-Type-Options"] = "nosniff"
    return response


# --- asking about it


class BookAskIn(Schema):
    question: str = Field(min_length=1, max_length=2000)
    # How many letters of the book may be used: as far as the owner has read. Null for all.
    upto: int | None = Field(default=None, ge=0, le=2**31 - 1)
    # The unit they are at, or whose words they ask about.
    unit: int | None = Field(default=None, ge=0, le=2**31 - 1)


class BookCite(Schema):
    """A place in the book that an answer rests on."""

    # Its words, or nothing if the model quoted none that are there.
    quote: str
    unit: int
    char: int
    at: int
    chapter: str


class BookAskOut(Schema):
    """A question about a book and its answer, which cites places by number: [1] is the first."""

    id: int
    question: str
    # How far the book might be used. Null for all of it.
    upto: int | None
    status: Literal["pending", "answered", "failed"]
    answer: str
    problem: str
    cites: list[BookCite]
    asked_at: datetime


MOST_ASKS = 50


def _asks(book: Book) -> list[dict[str, Any]]:
    latest = list(book.asks.order_by("-asked_at", "-id")[:MOST_ASKS])
    return [
        {
            "id": one.pk,
            "question": one.question,
            "upto": one.upto,
            "status": "pending"
            if one.answered_at is None
            else "failed"
            if one.problem
            else "answered",
            "answer": one.answer,
            "problem": one.problem,
            "cites": one.cites,
            "asked_at": one.asked_at,
        }
        for one in latest[::-1]
    ]


@router.get("/books/{book_id}/asks", response=list[BookAskOut])
def list_book_asks(request: HttpRequest, book_id: int) -> list[dict[str, Any]]:
    """What was asked about the book, oldest first."""
    return _asks(get_object_or_404(Book, pk=book_id))


@router.post("/books/{book_id}/asks", response={201: list[BookAskOut]})
def ask_book(request: HttpRequest, book_id: int, body: BookAskIn) -> Status[list[dict[str, Any]]]:
    """Takes a question about the book. The worker answers it, as it does any other."""
    book = get_object_or_404(Book, pk=book_id)
    asked = Ask(
        question=body.question.strip(),
        scope=Ask.Scope.BOOK,
        book=book,
        upto=body.upto,
        unit=body.unit,
        # The questions about one book are one conversation.
        follows=book.asks.order_by("-asked_at", "-id").first(),
    )
    asked.problem = ask.refusal(asked)
    if asked.problem:
        asked.answered_at = timezone.now()
    asked.save()
    if not asked.problem:
        tasks.answer_ask.defer(ask_id=asked.pk)
    return Status(201, _asks(book))


@router.delete("/books/{book_id}/asks", response={204: None})
def forget_book_asks(request: HttpRequest, book_id: int) -> Status[None]:
    """Removes what was asked about the book. What it cost stays on the record of AI use."""
    get_object_or_404(Book, pk=book_id).asks.all().delete()
    return Status(204, None)


# --- looking a word up


@router.post("/books/{book_id}/explain", response={200: FactOut, 422: Error})
def explain_words(
    request: HttpRequest, book_id: int, body: FactIn
) -> dict[str, Any] | Status[Error]:
    """Has a model say some words of the book simply. A book has no Fact check."""
    with transaction.atomic():
        book = get_object_or_404(Book.objects.select_for_update(), pk=book_id)
        return ask_about(FactCheck(book=book, **{**body.model_dump(), "kind": "explain"}), body)


class Meaning(Schema):
    # Its part of speech: "noun".
    kind: str
    meanings: list[str]


class WordOut(Schema):
    word: str
    entries: list[Meaning]


@router.get("/words", response={200: list[WordOut], 502: Error})
def look_up_word(request: HttpRequest, word: str) -> list[dict[str, Any]] | Status[Error]:
    """What a word means, from Wiktionary; then the word it is a form of. Empty if Wiktionary
    does not have it."""
    if not 0 < len(word.strip()) <= 60:
        return []
    try:
        found = wiktionary.look_up(word)
    except feeds.FeedProblem as problem:
        return Status(502, Error(detail=str(problem)))
    return [{"word": one, "entries": list(entries)} for one, entries in found]
