"""How long the owner reads, and how much of a book in each session."""

from datetime import timedelta
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone

from reader.models import Book, BookSession

from .conftest import post
from .test_book_marks import book  # noqa: F401  a fixture


def test_pages_read_one_after_another_are_one_session(
    owner_client: Client,
    book: dict[str, Any],  # noqa: F811
) -> None:
    def left(seconds: int, start: int = 0, end: int = 0) -> int:
        page = {"seconds": seconds, "start": start, "end": end}
        return int(post(owner_client, f"books/{book['id']}/read", page).status_code)

    # A look at the cover begins nothing.
    assert left(5) == 204
    assert not BookSession.objects.exists()

    left(60, 0, 1200)
    left(70, 1200, 2400)
    # Leafed through: neither its time nor its letters count.
    left(2, 2400, 5000)
    # Went elsewhere from this one, then read there, and read one page again.
    left(20)
    left(60, 6000, 7000)
    left(30, 1200, 2400)
    one = BookSession.objects.get()
    assert (one.seconds, one.letters) == (240, 3400)
    assert one.pieces == [[0, 2400], [6000, 7000]]

    # Left open for an hour: that page counts for the time it usually takes, and is the first
    # of another session.
    left(3600, 7000, 8311)
    assert [s.seconds for s in BookSession.objects.all()] == [240, 60]
    # Left open and closed: nothing.
    left(3600)
    # No more is read than the book has.
    left(40, book["letters"] - 1000, 2**31 - 1)
    last = BookSession.objects.all()[1]
    assert (last.letters, last.pieces[-1][1]) == (2311, book["letters"])


def test_a_pause_ends_a_session(
    owner_client: Client,
    book: dict[str, Any],  # noqa: F811
) -> None:
    page = {"seconds": 40, "start": 0, "end": 1000}
    post(owner_client, f"books/{book['id']}/read", page)
    BookSession.objects.update(ended_at=timezone.now() - timedelta(minutes=4))
    post(owner_client, f"books/{book['id']}/read", page)
    assert BookSession.objects.get().seconds == 80
    BookSession.objects.update(ended_at=timezone.now() - timedelta(minutes=9))
    post(owner_client, f"books/{book['id']}/read", page)
    assert BookSession.objects.count() == 2


def test_the_figures_of_each_book_and_the_one_being_read(
    owner_client: Client,
    book: dict[str, Any],  # noqa: F811
) -> None:
    def told() -> dict[str, Any]:
        return dict(owner_client.get("/api/books/reading").json())

    assert told() == {"books": [], "current": None, "sessions": []}
    # Begun, but not yet timed.
    owner_client.put(
        f"/api/books/{book['id']}/place", {"unit": 5, "char": 0}, content_type="application/json"
    )
    assert (told()["current"], told()["books"][0]["sessions"]) == (book["id"], 0)

    now = timezone.now()
    other = Book.objects.create(
        key="x", title="Flatland", format="EPUB", size=1, letters=9000, shelf="done"
    )
    for held, times in ((Book.objects.get(pk=book["id"]), 3), (other, 2)):
        for n in range(times):
            began = now - timedelta(days=n)
            BookSession.objects.create(
                book=held,
                began_at=began,
                ended_at=began,
                seconds=100,
                letters=1500,
                pieces=[[n, n + 1500]],
            )
    got = told()
    first, last = got["books"]
    assert (first["sessions"], first["seconds"], first["read"]) == (3, 300, 4500)
    assert (last["title"], last["seconds"], last["shelf"]) == ("Flatland", 200, "done")
    assert [s["pieces"] for s in got["sessions"]] == [[[2, 1502]], [[1, 1501]], [[0, 1500]]]
    # Finished, it is no longer the one being read.
    Book.objects.update(shelf="done")
    assert (told()["current"], told()["sessions"]) == (None, [])


@pytest.mark.parametrize("page", [{"seconds": -1}, {"seconds": 1, "end": 2**40}])
def test_a_page_that_cannot_be_is_refused(
    owner_client: Client,
    book: dict[str, Any],  # noqa: F811
    page: dict[str, int],
) -> None:
    assert post(owner_client, f"books/{book['id']}/read", page).status_code == 422


def test_what_is_read_aloud_is_counted_apart(
    owner_client: Client,
    book: dict[str, Any],  # noqa: F811
) -> None:
    def tell(way: str, **page: Any) -> int:
        return int(post(owner_client, f"books/{book['id']}/{way}", page).status_code)

    def figures() -> dict[str, Any]:
        return dict(owner_client.get("/api/books/reading").json()["books"][0])

    tell("read", seconds=60, start=0, end=1200)
    # Going on by ear is another session, whose minutes add up at whatever speed they had.
    assert tell("listened", seconds=60, start=1200, end=2600, speed=1.5) == 204
    tell("listened", seconds=30, start=2600, end=3100, speed=1)
    # And going on by eye is another again.
    tell("read", seconds=60, start=3100, end=4300)
    assert [(s.seconds, s.plain) for s in BookSession.objects.all()] == [
        (60, None),
        (90, 120),
        (60, None),
    ]
    told = figures()
    assert (told["sessions"], told["seconds"], told["read"]) == (3, 120, 2400)
    assert (told["listened"], told["heard"], told["plain"]) == (90, 1900, 120)

    # Nothing was said, or nothing was played: nothing is counted.
    tell("listened", seconds=20, start=500, end=500, speed=1)
    tell("listened", seconds=0, start=0, end=900, speed=1)
    assert BookSession.objects.count() == 3
    assert tell("listened", seconds=9, start=0, end=9, speed=40) == 422
    # No more was said than the book has.
    tell("listened", seconds=9, start=book["letters"] - 100, end=2**31 - 1, speed=1)
    assert BookSession.objects.last().letters == 100  # type: ignore[union-attr]
