"""What is known of a book, from Open Library (the Internet Archive's free catalogue, by its own
API, with no key). It is asked when the owner adds a book or looks for another match, never of
Munim's own accord, and it is sent the book's ISBN or its title and author, and nothing else.
"""

import json
import re
from concurrent.futures import ThreadPoolExecutor
from typing import Any
from urllib.parse import urlencode

from pydantic import BaseModel, Field, ValidationError

from reader import activity, books, feeds
from reader.models import Book, Source

SITE = "https://openlibrary.org"
COVERS = "https://covers.openlibrary.org"
WHAT = "book catalogue"
MOST = 8
# A cover this small is their way of saying there is none.
LEAST_COVER = 1000
MAX_COVER = 5_000_000


class Match(BaseModel):
    """A book Open Library knows."""

    key: str = Field(pattern=r"^/works/OL\d{1,15}W$")
    title: str = Field(max_length=1000)
    author_name: list[str] = []
    first_publish_year: int | None = Field(default=None, ge=-3000, le=3000)
    cover_i: int | None = None

    @property
    def author(self) -> str:
        return ", ".join(self.author_name[:3])


def _ask(path: str) -> Any:
    got = feeds.download(f"{SITE}{path}", limit=2_000_000, what=WHAT)
    try:
        return json.loads(got.content) if got else {}
    except ValueError:
        raise feeds.FeedProblem("The book catalogue gave an answer that cannot be read.") from None


def _search(**asked: str) -> list[Match]:
    fields = "key,title,author_name,first_publish_year,cover_i"
    said = _ask(f"/search.json?{urlencode({**asked, 'limit': MOST, 'fields': fields})}")
    found = []
    for one in said.get("docs", []) if isinstance(said, dict) else []:
        try:
            found.append(Match.model_validate(one))
        except ValidationError:
            continue
    return found


def _bare(words: str) -> str:
    return " ".join(re.findall(r"\w+", words.lower()))


def _is(match: Match, book: Book) -> bool:
    """Whether a match is surely the book: the same title, but for a subtitle, and an author
    in common if both have one."""
    one, other = _bare(match.title), _bare(book.title)
    # "Frankenstein; or, the modern Prometheus" and "Frankenstein".
    short, long = sorted((one, other), key=len)
    if not short or not (long + " ").startswith(short + " "):
        return False
    theirs = set(_bare(" ".join(match.author_name)).split())
    ours = {word for word in _bare(book.author).split() if len(word) > 2}
    return not theirs or not ours or bool(theirs & ours)


def matches(words: str) -> list[Match]:
    """What Open Library has for words the owner typed."""
    return _search(q=words)


def find(book: Book) -> Match | None:
    """The book itself there, or nothing if no match is sure."""
    # A number in the file may only look like an ISBN, so its match must be the book as well.
    if book.isbn and (sure := [one for one in _search(isbn=book.isbn) if _is(one, book)]):
        return sure[0]
    author = {"author": book.author} if book.author else {}
    found = _search(title=book.title, **author)
    return next((one for one in found if _is(one, book)), None)


def fill(book: Book, key: str = "") -> bool:
    """Takes the book's year, description and cover from Open Library. With `key` it is the one
    the owner chose, whose title and author are taken too. False if nothing was found."""
    problem = ""
    try:
        return _fill(book, key)
    except feeds.FeedProblem as failed:
        problem = str(failed)
        raise
    finally:
        activity.note(Source.WEB, f"Open Library: {book.title}", problem=problem)


def _fill(book: Book, key: str) -> bool:
    # One found before is asked for by its number: the owner may have changed its title since.
    known = key or book.work
    if known:
        match = next((one for one in _search(q=f"key:{known}") if one.key == known), None)
    else:
        match = find(book)
    if match is None:
        return False
    if key:
        book.title, book.author = match.title[:500], match.author[:300]
    book.work, book.year = match.key, match.first_publish_year
    # Both at once: the owner is waiting, and either can take some seconds.
    with ThreadPoolExecutor(max_workers=1) as beside:
        covered = beside.submit(_cover, book, match.cover_i or 0)
        about = _ask(f"{match.key}.json")
    about = about if isinstance(about, dict) else {}
    said = about.get("description", "")
    said = said.get("value", "") if isinstance(said, dict) else said
    # What follows a rule of dashes is their editors' own notes and links.
    said = re.split(r"\n\s*-{4,}|\(\[source\]", str(said))[0]
    if words := said.replace("\x00", "").strip()[:5000]:
        book.about, book.about_in_file = words, False
    subjects = about.get("subjects")
    if not book.genres and isinstance(subjects, list):
        book.genres = books.genres_of([str(one) for one in subjects])
    if covered.result() and (key or not book.cover):
        book.cover = Book.Cover.FOUND
    changed = ["title", "author", "work", "year", "about", "about_in_file", "genres", "cover"]
    book.save(update_fields=changed)
    return True


def _cover(book: Book, number: int) -> bool:
    """Fetches a cover once, to be kept beside the book. A book without one is still found."""
    if number <= 0:
        return False
    try:
        got = feeds.download(f"{COVERS}/b/id/{number}-L.jpg", limit=MAX_COVER, what="cover")
    except feeds.FeedProblem:
        return False
    if got is None or got.content_type != "image/jpeg" or len(got.content) < LEAST_COVER:
        return False
    (books.folder(book) / "cover-found").write_bytes(got.content)
    return True
