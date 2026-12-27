"""Highlights in a book, asking about it, and looking a word up in it."""

import json
from typing import Any

import httpx
import pytest
from django.db import IntegrityError, connection, transaction
from django.db.migrations.executor import MigrationExecutor
from django.test import Client

from reader import book_ask, wiktionary
from reader.models import Ask, Book, Highlight
from reader.tasks import answer_ask

from .conftest import post
from .test_ask import model, ready  # noqa: F401  `model` is a fixture
from .test_books import epub, send

ENDING = "It was the gardener who had stopped the clock."
WORDS = [
    "The clock in the hall was always eleven minutes slow.",
    "Aunt Ada kept the keys in a blue jar and told nobody.",
    "The gardener walked past the window with a ladder.",
]


def chapter(n: int, *more: str) -> str:
    filler = "Nobody in the house spoke of it, and the day went on as days do. " * 12
    text = "".join(f"<p>{one}</p>" for one in [*more, *[f"{filler}Day {i}." for i in range(8)]])
    return f'<h2 id="c{n}">Chapter {n}</h2>{text}'


@pytest.fixture
def book(owner_client: Client) -> dict[str, Any]:
    """A book of four chapters, whose secret is in the last."""
    body = chapter(1, WORDS[0]) + chapter(2, WORDS[1]) + chapter(3, WORDS[2]) + chapter(4, ENDING)
    nav = "".join(
        f'<li><a href="text/one%20two.xhtml#c{n}">Chapter {n}</a></li>' for n in range(1, 5)
    )
    files = {
        "OEBPS__text__one two.xhtml": f"<html><body>{body}</body></html>",
        "OEBPS__nav.xhtml": f"<html><body><nav><ol>{nav}</ol></nav></body></html>",
        "OEBPS__text__notes.xhtml": "<html><body><p>The end.</p></body></html>",
    }
    got = send(owner_client, epub(**files))
    assert got.status_code == 201, got.content
    return dict(got.json())


def mark(client: Client, book: int, **more: Any) -> Any:
    place = {"unit": 1, "start": 4, "end": 9, "quote": "clock", **more}
    return post(client, f"books/{book}/highlights", place)


# --- highlights


def test_a_passage_of_a_book_is_highlighted_in_a_colour(
    owner_client: Client, book: dict[str, Any]
) -> None:
    made = mark(owner_client, book["id"], colour="blue", note="Which clock?").json()
    assert (made["book_id"], made["colour"], made["note"]) == (book["id"], "blue", "Which clock?")
    assert (made["title"], made["origin"], made["source"]) == ("The Slow Clock", "Ada Finch", None)
    assert made["at"] == len("Chapter 1") + 4
    # The same words again are the same highlight.
    assert mark(owner_client, book["id"]).json()["id"] == made["id"]

    changed = owner_client.patch(
        f"/api/highlights/{made['id']}", {"colour": "red"}, content_type="application/json"
    ).json()
    assert (changed["colour"], changed["note"]) == ("red", "Which clock?")
    bad = owner_client.patch(
        f"/api/highlights/{made['id']}", {"colour": "green"}, content_type="application/json"
    )
    assert bad.status_code == 422


def test_an_app_that_does_not_know_books_is_not_given_their_highlights(
    owner_client: Client, book: dict[str, Any]
) -> None:
    mark(owner_client, book["id"])
    assert owner_client.get("/api/highlights").json() == []
    assert owner_client.get("/api/highlights/today").json() == []
    (one,) = owner_client.get("/api/highlights", {"books": True}).json()
    assert one["book_id"] == book["id"]
    counts = owner_client.get("/api/counts").json()
    assert (counts["highlights"], counts["book_highlights"]) == (0, 1)


def test_a_books_highlights_are_written_out_in_the_order_of_its_pages(
    owner_client: Client, book: dict[str, Any]
) -> None:
    late = book["parts"][3]["first"] + 1
    mark(owner_client, book["id"], unit=late, start=0, end=2, quote="It")
    mark(owner_client, book["id"], note="Early")
    said = post(owner_client, "highlights/markdown").json()["markdown"]
    assert said.startswith("# The Slow Clock\n\nAda Finch\n\n> clock\n\nPage 1\n\nEarly\n\n> It")


def test_highlights_go_with_their_book_and_are_in_one_place(
    owner_client: Client, book: dict[str, Any]
) -> None:
    mark(owner_client, book["id"])
    with pytest.raises(IntegrityError), transaction.atomic():
        Highlight.objects.create(unit=0, start=0, end=1, quote="x")
    owner_client.delete(f"/api/books/{book['id']}")
    assert Highlight.objects.count() == 0


@pytest.mark.django_db(transaction=True)
def test_highlights_made_before_there_were_colours_are_amber() -> None:
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0039_books")])
    old = executor.loader.project_state([("reader", "0039_books")]).apps
    asked = old.get_model("reader", "Ask").objects.create(question="Why?", scope="everything")
    old.get_model("reader", "Highlight").objects.create(
        ask=asked, unit=0, start=0, end=1, quote="x"
    )
    MigrationExecutor(connection).migrate(MigrationExecutor(connection).loader.graph.leaf_nodes())
    kept = Highlight.objects.get()
    assert (kept.colour, kept.book_id, kept.at, kept.quote) == ("amber", None, None, "x")


# --- asking


def asked(client: Client, book: int, question: str, **more: Any) -> Any:
    got = post(client, f"books/{book}/asks", {"question": question, **more})
    assert got.status_code == 201, got.content
    answer_ask(ask_id=Ask.objects.latest("id").pk)
    return client.get(f"/api/books/{book}/asks").json()[-1]


def test_an_answer_rests_on_what_was_read_and_nothing_after_it(
    owner_client: Client,
    book: dict[str, Any],
    model: Any,  # noqa: F811
) -> None:
    ready()
    upto = book["parts"][2]["start"]
    question = "Where are the keys?"
    held = Book.objects.get()
    given = book_ask.chosen(Ask(question=question, scope="book", upto=upto), held)
    n = next(i for i, one in enumerate(given, 1) if any("blue jar" in t for t in one.texts))
    model.said = f'She hid them [{n} "kept the KEYS in a blue jar"]. Not yet known [99].'
    got = asked(owner_client, book["id"], question, upto=upto)
    sent = json.dumps(model.seen[-1][2])
    assert "blue jar" in sent
    # Nothing beyond the owner's place was sent, and the model was told to give nothing away.
    assert "ladder" not in sent and "gardener" not in sent
    assert "never tell, hint at" in sent

    assert (got["status"], got["upto"]) == ("answered", upto)
    (cite,) = got["cites"]
    assert (cite["quote"], cite["chapter"]) == ("kept the keys in a blue jar", "Chapter 2")
    assert got["answer"].endswith("Not yet known.")
    assert held.asks.get().given == []

    asked(owner_client, book["id"], "Who stopped the clock?", upto=None)
    whole = json.dumps(model.seen[-1][2])
    assert ENDING in whole and "never tell, hint at" not in whole
    # It carries on from the question before it.
    assert "Earlier question: Where are the keys?" in whole


def test_a_citation_is_a_place_in_the_book(owner_client: Client, book: dict[str, Any]) -> None:
    held = Book.objects.get()
    given = book_ask.passages(held, None)
    n = next(i for i, one in enumerate(given, 1) if any("blue jar" in t for t in one.texts))
    from reader.ask import _CITED

    text, cites = book_ask.cited(
        f'In a jar [{n} "the keys in a blue"]. Again [{n}]. Made up [{n} "a green jar"].\n'
        f'More [{n} "in a blue jar"].',
        given,
        _CITED,
    )
    assert text == "In a jar [1]. Again. Made up.\nMore [2]."
    unit = book["parts"][1]["first"] + 1
    assert (cites[0]["quote"], cites[0]["unit"], cites[0]["char"]) == (
        "the keys in a blue",
        unit,
        14,
    )
    assert cites[0]["at"] == book["parts"][1]["start"] + len("Chapter 2") + 14
    # Words the passage does not have are not shown as its own.
    _, (other,) = book_ask.cited(f'Said [{n} "a green jar"].', given, _CITED)
    assert (other["quote"], other["chapter"]) == ("", given[n - 1].chapter)


def test_a_passage_is_cut_where_the_reading_stops(book: dict[str, Any]) -> None:
    held = Book.objects.get()
    at = book["parts"][3]["start"] + len("Chapter 4") + 10
    last = book_ask.passages(held, at)[-1]
    assert last.texts[-1] == ENDING[:10]
    assert book_ask.passages(held, 0) == []


def test_a_question_about_all_of_it_is_given_the_ends_of_every_chapter(
    book: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    held = Book.objects.get()
    recap = Ask(question="What has happened so far?", book=held, scope="book")
    assert len(book_ask.chosen(recap, held)) == len(book_ask.passages(held, None))
    monkeypatch.setattr(book_ask, "WIDE", 14_000)
    monkeypatch.setattr(book_ask, "NEAR", 0)
    some = book_ask.chosen(recap, held)
    # What is sent is no more than the screen says it is, but for the page the owner is at.
    assert sum(one.size for one in some[:-1]) <= 14_000
    assert len(some) < len(book_ask.passages(held, None))
    assert {one.chapter for one in some} >= {f"Chapter {n}" for n in range(1, 5)}
    # Any other question gets the passages that match it, however the words are bent.
    one = Ask(question="Which ladders?", book=held, scope="book", unit=0)
    assert any("ladder" in text for p in book_ask.chosen(one, held) for text in p.texts)


def test_questions_about_a_book_stay_in_the_book(
    owner_client: Client,
    book: dict[str, Any],
    model: Any,  # noqa: F811
) -> None:
    # With no model there is no call, and the reason is the answer.
    (none,) = post(owner_client, f"books/{book['id']}/asks", {"question": "Why?"}).json()
    assert (none["status"], "No model is chosen" in none["problem"]) == ("failed", True)
    assert model.seen == []
    assert owner_client.get("/api/asks").json() == []
    # Read to its end, which closes it.
    assert b"".join(owner_client.get("/api/export").streaming_content)  # type: ignore[attr-defined]
    assert owner_client.delete(f"/api/books/{book['id']}/asks").status_code == 204
    assert owner_client.get(f"/api/books/{book['id']}/asks").json() == []


# --- looking up

FORM = (
    '<span>present participle of <span class="form-of-definition-link">'
    '<i><a href="/wiki/eddy">eddy</a></i></span></span>'
)
PAGES: dict[str, Any] = {
    "eddying": {
        "en": [
            {"partOfSpeech": "Symbol", "language": "Translingual", "definitions": []},
            {"partOfSpeech": "Verb", "language": "English", "definitions": [{"definition": FORM}]},
        ]
    },
    "eddy": {
        "en": [
            {
                "partOfSpeech": "Noun",
                "language": "English",
                "definitions": [{"definition": "A <b>whirl</b>.<script>x()</script>"}] * 9,
            }
        ]
    },
}


def test_a_word_is_looked_up_with_the_word_it_is_a_form_of(owner_client: Client, web: Any) -> None:
    wiktionary.look_up.cache_clear()
    asked_for: list[str] = []

    def answer(request: httpx.Request) -> httpx.Response:
        word = request.url.path.rsplit("/", 1)[1]
        asked_for.append(word)
        page = PAGES.get(word)
        return httpx.Response(200, json=page) if page else httpx.Response(404)

    web(answer)
    first, second = owner_client.get("/api/words", {"word": "Eddying"}).json()
    assert first["word"] == "eddying"
    assert first["entries"] == [{"kind": "verb", "meanings": ["present participle of eddy"]}]
    assert (second["word"], second["entries"][0]["meanings"]) == ("eddy", ["A whirl."] * 4)
    # Asked for as printed, then in small letters; and not again.
    assert asked_for == ["Eddying", "eddying", "eddy"]
    owner_client.get("/api/words", {"word": "Eddying"})
    assert len(asked_for) == 3
    assert owner_client.get("/api/words", {"word": "zxqwv"}).json() == []

    web(lambda request: httpx.Response(500))
    assert owner_client.get("/api/words", {"word": "clock"}).status_code == 502
