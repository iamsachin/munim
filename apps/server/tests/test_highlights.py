from datetime import UTC, date, datetime
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone

from reader.models import Ask, Digest, Feed, Highlight, Item

QUOTE = "wrong silently"
# A highlight made without a Pencil, and with no note.
PLAIN: dict[str, Any] = {
    "kind": "highlight",
    "strokes": [],
    "note": "",
    "how": "typed",
    "ink": None,
}
LINE = {"points": [0, 1, 1, 1.02], "start": 58, "end": 72, "lines": 1, "broad": False}
INK = {"width": 216, "height": 92, "lines": [[10, 20, 30.5, 22]], "tidy": "strong"}


@pytest.fixture
def article(owner_client: Client) -> Item:
    feed = Feed.objects.create(url="https://wire.example/feed", title="Wire Notes")
    return Item.objects.create(
        feed=feed,
        guid="sync",
        title="The case for boring sync protocols",
        body="Incremental sync is fast until it is wrong, and then it is wrong silently.",
        published_at=datetime(2026, 11, 14, 12, 0, tzinfo=UTC),
    )


def mark(client: Client, item: Item, **place: Any) -> Any:
    body = {"unit": 0, "start": 58, "end": 72, "quote": QUOTE, **place}
    return client.post(f"/api/items/{item.pk}/highlights", body, "application/json")


def test_a_passage_is_marked_and_listed_with_what_it_came_from(
    owner_client: Client, article: Item
) -> None:
    made = mark(owner_client, article)
    assert made.status_code == 201
    highlight = made.json()
    assert highlight == {
        "id": highlight["id"],
        "reply": None,
        "unit": 0,
        "start": 58,
        "end": 72,
        "end_unit": None,
        "quote": QUOTE,
        **PLAIN,
        "created_at": highlight["created_at"],
        "tags": [],
        "item_id": article.pk,
        "ask_id": None,
        "digest_id": None,
        "digest_kind": None,
        "digest_day": None,
        "book_id": None,
        "at": None,
        "colour": "amber",
        "picture": None,
        "source": "RSS",
        "title": "The case for boring sync protocols",
        "origin": "Wire Notes",
        "icon": f"/api/feeds/{article.feed_id}/icon",
    }
    assert owner_client.get("/api/highlights").json() == [highlight]
    assert owner_client.get("/api/counts").json()["highlights"] == 1

    # The item itself says where its highlights are, so they can be marked in its text.
    opened = owner_client.get(f"/api/items/{article.pk}").json()
    assert opened["highlights"] == [
        {
            "id": highlight["id"],
            "reply": None,
            "unit": 0,
            "start": 58,
            "end": 72,
            "end_unit": None,
            "quote": QUOTE,
            **PLAIN,
        }
    ]


def test_the_same_place_is_not_marked_twice_but_another_place_is(
    owner_client: Client, article: Item
) -> None:
    first = mark(owner_client, article).json()
    assert mark(owner_client, article).json()["id"] == first["id"]
    in_a_reply = mark(owner_client, article, reply=2).json()
    assert in_a_reply["id"] != first["id"]
    assert in_a_reply["reply"] == 2
    # Newest first.
    assert [h["id"] for h in owner_client.get("/api/highlights").json()] == [
        in_a_reply["id"],
        first["id"],
    ]


def test_a_note_can_be_set_changed_and_cleared(owner_client: Client, article: Item) -> None:
    highlight = mark(owner_client, article).json()

    def note(text: str) -> Any:
        return owner_client.patch(
            f"/api/highlights/{highlight['id']}", {"note": text}, "application/json"
        )

    assert note("  Good argument for a weekly full check. ").json()["note"] == (
        "Good argument for a weekly full check."
    )
    assert note("").json()["note"] == ""
    assert note("x" * 2001).status_code == 422
    assert (
        owner_client.patch("/api/highlights/0", {"note": "x"}, "application/json").status_code
        == 404
    )


def test_a_highlight_can_be_removed_and_goes_with_its_item(
    owner_client: Client, article: Item
) -> None:
    highlight = mark(owner_client, article).json()
    assert owner_client.delete(f"/api/highlights/{highlight['id']}").status_code == 204
    assert owner_client.get("/api/highlights").json() == []
    # Removing what is not there is not an error.
    assert owner_client.delete(f"/api/highlights/{highlight['id']}").status_code == 204

    mark(owner_client, article)
    article.delete()
    assert Highlight.objects.count() == 0


@pytest.mark.parametrize(
    "place",
    [
        {"start": 10, "end": 10},
        {"start": 10, "end": 5},
        {"quote": "   "},
        {"quote": ""},
        {"unit": -1},
        {"quote": "x" * 5001},
    ],
)
def test_a_highlight_needs_some_text_in_a_real_place(
    owner_client: Client, article: Item, place: dict[str, Any]
) -> None:
    assert mark(owner_client, article, **place).status_code == 422
    assert Highlight.objects.count() == 0


def test_highlights_need_an_open_session_and_a_real_item(
    client: Client, owner_client: Client, article: Item
) -> None:
    assert (
        owner_client.post(
            "/api/items/0/highlights",
            {"unit": 0, "start": 0, "end": 1, "quote": "x"},
            "application/json",
        ).status_code
        == 404
    )
    owner_client.post("/api/sign-out", {}, "application/json")
    assert client.get("/api/highlights").status_code == 401
    assert mark(client, article).status_code == 401


def test_a_passage_of_an_answer_is_marked_once_it_is_finished(
    owner_client: Client, article: Item
) -> None:
    asked = Ask.objects.create(question="Why is sync hard?", scope="item", item=article)
    place = {"unit": 1, "start": 3, "end": 17, "quote": QUOTE}
    address = f"/api/asks/{asked.pk}/highlights"
    # An answer still being written may yet be dropped: nothing in it is kept.
    asked.answer = "It is fast."
    asked.save()
    assert owner_client.post(address, place, "application/json").status_code == 422

    asked.answer, asked.answered_at = "It is fast.\n\nIt wrong silently [1].", timezone.now()
    asked.save()
    made = owner_client.post(address, {**place, "reply": 4}, "application/json")
    assert made.status_code == 201
    highlight = made.json()
    # It is told by its question, and has no source: it is the model's words, not an item's.
    assert {**highlight, "id": 0, "created_at": ""} == {
        "id": 0,
        "reply": None,
        "unit": 1,
        "start": 3,
        "end": 17,
        "end_unit": None,
        "quote": QUOTE,
        **PLAIN,
        "digest_id": None,
        "digest_kind": None,
        "digest_day": None,
        "book_id": None,
        "at": None,
        "colour": "amber",
        "picture": None,
        "created_at": "",
        "tags": [],
        "item_id": None,
        "ask_id": asked.pk,
        "source": None,
        "title": "Why is sync hard?",
        "origin": "Ask",
        "icon": None,
    }
    # The same place again is the same highlight; it is listed, counted and can take a note.
    assert owner_client.post(address, place, "application/json").json()["id"] == highlight["id"]
    assert owner_client.get("/api/highlights").json() == [highlight]
    assert owner_client.get("/api/counts").json()["highlights"] == 1
    noted = owner_client.patch(
        f"/api/highlights/{highlight['id']}", {"note": "Check."}, "application/json"
    )
    assert noted.json()["note"] == "Check."
    # The item asked about has no highlight of its own from this.
    assert owner_client.get(f"/api/items/{article.pk}").json()["highlights"] == []
    assert (
        owner_client.post("/api/asks/99999/highlights", place, "application/json").status_code
        == 404
    )


def test_three_a_day_come_back_the_same_three_all_day(
    owner_client: Client, article: Item, monkeypatch: pytest.MonkeyPatch
) -> None:
    now = datetime(2026, 12, 1, 12, 0, tzinfo=UTC)
    monkeypatch.setattr("reader.highlights.timezone.now", lambda: now)

    def today() -> list[int]:
        return [h["id"] for h in owner_client.get("/api/highlights/today").json()]

    assert today() == []
    made = [mark(owner_client, article, start=n).json()["id"] for n in range(5)]
    assert today() == made[:3]
    # One made or removed meanwhile does not change the others.
    made.append(mark(owner_client, article, start=6).json()["id"])
    assert today() == made[:3]
    owner_client.delete(f"/api/highlights/{made[1]}")
    assert today() == [made[0], made[2], made[3]]
    # The next day it is the turn of those not yet shown, and then of the first again.
    now = now.replace(day=2)
    assert today() == [made[0], made[4], made[5]]


def test_highlights_are_taken_away_as_markdown(owner_client: Client, article: Item) -> None:
    Item.objects.filter(pk=article.pk).update(url="https://wire.example/sync")
    first = mark(owner_client, article).json()["id"]
    asked = Ask.objects.create(
        question="What is wrong\nwith sync?",
        answer="It is wrong silently.",
        asked_at=timezone.now(),
    )
    answer = Highlight.objects.create(ask=asked, unit=0, start=0, end=5, quote="One\n\nTwo")
    last = mark(owner_client, article, start=0, end=9, quote="First").json()["id"]
    owner_client.patch(f"/api/highlights/{first}", {"note": "Check this."}, "application/json")
    owner_client.put(
        f"/api/highlights/{first}/tags", {"tags": ["worth keeping", "design"]}, "application/json"
    )

    def written(ids: list[int] | None = None) -> str:
        said = owner_client.post("/api/highlights/markdown", {"ids": ids}, "application/json")
        assert said.status_code == 200
        return str(said.json()["markdown"])

    assert written() == (
        "# The case for boring sync protocols\n\n"
        "Wire Notes  \nhttps://wire.example/sync\n\n"
        "> wrong silently\n\nCheck this.\n\n#design #worth-keeping\n\n"
        "> First\n\n"
        "# What is wrong with sync?\n\nAn answer written by AI\n\n> One\n>\n> Two\n"
    )
    assert written([last]) == (
        "# The case for boring sync protocols\n\n"
        "Wire Notes  \nhttps://wire.example/sync\n\n> First\n"
    )
    assert written([answer.pk]).startswith("# What is wrong with sync?")
    assert written([]) == ""


def test_what_a_pencil_drew_and_wrote_is_kept_changed_and_taken_away(
    owner_client: Client, article: Item
) -> None:
    made = mark(owner_client, article, kind="underline", strokes=[LINE], ink=INK, how="written")
    assert made.status_code == 201
    ring = mark(owner_client, article, kind="circle", strokes=[LINE]).json()
    # The same words may be underlined and circled: those are two marks.
    assert ring["id"] != made.json()["id"]
    placed = owner_client.get(f"/api/items/{article.pk}").json()["highlights"]
    assert {(h["kind"], h["how"]) for h in placed} == {
        ("underline", "written"),
        ("circle", "typed"),
    }
    assert made.json()["strokes"] == [LINE]
    assert made.json()["ink"] == INK

    def change(**what: Any) -> Any:
        return owner_client.patch(
            f"/api/highlights/{made.json()['id']}", what, "application/json"
        ).json()

    # The words read from the writing, then corrected elsewhere: the ink and how it was made stay.
    assert change(note="check weekly")["how"] == "written"
    corrected = change(note="Check weekly.")
    assert (corrected["note"], corrected["ink"]) == ("Check weekly.", INK)
    # The line goes on under the word before.
    longer = change(strokes=[LINE, LINE], start=52, end=72, quote="it is wrong silently")
    assert (longer["start"], len(longer["strokes"]), longer["ink"]) == (52, 2, INK)
    # One from before each note kept its own tidying is as it was written.
    old = {name: value for name, value in INK.items() if name != "tidy"}
    assert change(ink=old)["ink"] == {**INK, "tidy": "off"}
    assert change(ink={**INK, "lines": []})["ink"] is None
    change(ink=INK)
    gone = change(note="", ink=None)
    assert (gone["note"], gone["ink"], gone["how"]) == ("", None, "typed")


def test_a_picture_is_drawn_on_and_only_one_that_is_there(
    owner_client: Client, article: Item
) -> None:
    article.blocks = [{"type": "image", "src": "https://wire.example/a.png", "alt": ""}]
    article.save()
    drawn = {"kind": "picture", "unit": 0, "start": 0, "end": 1, "quote": "", "strokes": [LINE]}
    first = mark(owner_client, article, **drawn)
    assert first.status_code == 201
    assert first.json()["picture"] == f"/api/items/{article.pk}/images/0"
    # Two drawings on one picture are two, each with its own note.
    assert mark(owner_client, article, **drawn).json()["id"] != first.json()["id"]
    wrongs: list[dict[str, Any]] = [{"unit": 1}, {"strokes": []}, {"reply": 0}]
    for wrong in wrongs:
        assert mark(owner_client, article, **{**drawn, **wrong}).status_code == 422
    # It has no words to bring back on Today.
    assert owner_client.get("/api/highlights/today").json() == []


@pytest.mark.parametrize(
    "wrong",
    [
        {"strokes": [{"points": [1]}]},
        {"strokes": [{"points": [0, 1e9]}]},
        {"strokes": [{"points": [0.0] * 4001}]},
        {"strokes": [LINE] * 301},
        {"ink": {**INK, "lines": [[]]}},
        {"kind": "note", "ink": {**INK, "lines": []}},
        {"ink": {**INK, "width": 0}},
        {"ink": {**INK, "tidy": "very"}},
        {"kind": "scribble"},
        {"kind": "note"},
    ],
)
def test_a_drawing_has_to_be_one(
    owner_client: Client, article: Item, wrong: dict[str, Any]
) -> None:
    assert mark(owner_client, article, **wrong).status_code == 422
    assert Highlight.objects.count() == 0


def test_a_digest_is_marked_once_it_is_written(owner_client: Client) -> None:
    digest = Digest.objects.create(kind="daily", day=date(2026, 12, 26))
    body = {"unit": 0, "start": 0, "end": 8, "quote": "Eighteen", "kind": "circle", "note": "Many"}
    where = "/api/digests/daily/2026-12-26/highlights"
    assert owner_client.post(where, body, "application/json").status_code == 422
    digest.lead = "Eighteen new items."
    digest.save()
    made = owner_client.post(where, body, "application/json").json()
    assert (made["digest_id"], made["digest_kind"], made["digest_day"], made["title"]) == (
        digest.pk,
        "daily",
        "2026-12-26",
        "Digest, Saturday 26 December",
    )
    assert (made["source"], made["origin"]) == (None, "Digest")
    markdown = owner_client.post("/api/highlights/markdown", {}, "application/json").json()
    assert markdown["markdown"] == (
        "# Digest, Saturday 26 December\n\nA digest written by AI\n\n> Eighteen\n\nMany\n"
    )


def test_marks_with_no_words_are_told_in_markdown(owner_client: Client, article: Item) -> None:
    mark(owner_client, article, kind="note", ink=INK, how="written")
    Highlight.objects.create(item=article, kind="picture", unit=0, start=0, end=1, note="The dip")
    markdown = owner_client.post("/api/highlights/markdown", {}, "application/json").json()
    assert markdown["markdown"].endswith(
        "*A handwritten note*\n\n*Drawn on a picture*\n\nThe dip\n"
    )
    assert QUOTE not in markdown["markdown"]
