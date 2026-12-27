"""Books on Today: the part of one that a sitting may hold, and its highlights."""

from datetime import timedelta
from typing import Any

from django.test import Client
from django.utils import timezone

from reader import books
from reader.models import Ask, Book, BookPart, Highlight

MINUTE = 1311


def made(chapters: list[int], at: int = 0, paragraph: int = MINUTE) -> Book:
    """A book whose chapters take so many minutes, in paragraphs of one."""
    book = Book.objects.create(
        key=f"k{Book.objects.count()}",
        title="The Slow Clock",
        format="EPUB",
        size=1,
        letters=sum(chapters) * MINUTE,
        shelf="reading",
        at=at,
        read_at=timezone.now(),
    )
    start = first = 0
    for n, minutes in enumerate(chapters):
        count = minutes * MINUTE // paragraph
        blocks = [
            {"type": "paragraph", "spans": [{"text": "x" * paragraph, "marks": [], "href": None}]}
        ] * count
        BookPart.objects.create(
            book=book,
            n=n,
            title=f"Chapter {n + 1}",
            begins=True,
            first=first,
            start=start,
            blocks=blocks,
        )
        start, first = start + minutes * MINUTE, first + count
    return book


def test_a_sitting_goes_to_the_end_of_a_chapter_or_of_a_paragraph(db: None) -> None:
    book = made([2, 6, 30, 4])
    got = dict(zip([round(h * 2) for h in books.HALVES], books.stops(book), strict=True))
    # Half of ten: the first chapter ends too soon and the second too late.
    assert (got[10].ends, got[10].minutes, got[10].to) == ("page", 5, 5 * MINUTE)
    # Half of fifteen is seven and a half, and the second ends after eight.
    assert (got[15].ends, got[15].minutes, got[15].chapter) == ("chapter", 8, "Chapter 2")
    # It stops there though there is time for more: the next is far from its end.
    assert (got[40].minutes, got[60].minutes) == (8, 8)

    # Near its end, the book is read to it, however little is left.
    book.at = 41 * MINUTE
    assert {(s.ends, s.minutes, s.to) for s in books.stops(book)} == {("book", 1, book.letters)}
    book.at = 36 * MINUTE
    ends = [(s.ends, s.minutes) for s in books.stops(book)]
    assert ends[0] == ("page", 5) and ends[-1] == ("book", 6)


def test_a_paragraph_longer_than_the_time_is_left_in_the_middle(db: None) -> None:
    got = books.stops(made([40], paragraph=40 * MINUTE))[0]
    assert (got.ends, got.minutes, got.to) == ("page", 5, 5 * MINUTE)


def test_the_book_read_last_is_the_one_offered(owner_client: Client) -> None:
    def offered() -> Any:
        return owner_client.get("/api/books/sitting").json()

    assert offered() is None
    old, new = made([20]), made([20], at=3)
    Book.objects.filter(pk=old.pk).update(read_at=timezone.now() - timedelta(days=1))
    got = offered()
    assert (got["id"], got["at"], len(got["stops"])) == (new.pk, 3, 11)
    assert [s["sitting"] for s in got["stops"]] == list(range(10, 61, 5))
    # Read to its end, or finished, it is not.
    Book.objects.filter(pk=new.pk).update(at=20 * MINUTE)
    assert offered()["id"] == old.pk
    Book.objects.update(shelf="done")
    assert offered() is None


def test_highlights_in_books_come_back_only_to_an_app_that_knows_them(
    owner_client: Client,
) -> None:
    book = made([5])
    place = {"unit": 0, "start": 0, "quote": "x"}
    ask = Ask.objects.create(question="Why?")
    for n in range(6):
        where = {"book": book, "at": n} if n % 2 == 0 else {"ask": ask}
        Highlight.objects.create(end=n + 1, **place, **where)

    def today(books: str = "") -> list[int]:
        got = owner_client.get(f"/api/highlights/today{books}").json()
        return [h["id"] for h in got]

    every = list(Highlight.objects.order_by("pk").values_list("pk", flat=True))
    assert today("?books=true") == every[:3]
    # The phone gets the one of those it can show, and others in the place of the rest.
    assert today() == [every[1], every[3], every[5]]
    # And neither changes the other's for the day.
    assert today("?books=true") == every[:3]
    assert today() == [every[1], every[3], every[5]]
