"""Explain: some words said simply, once, by the owner's own press; and what they are in the
middle of reading."""

import json
from datetime import timedelta
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone

from ai.models import FeatureModel, Usage
from reader.models import Book, BookPart, FactCheck, Item
from reader.tasks import check_fact
from tests.test_ask import KEY, model, ready  # noqa: F401

QUOTE = "Clock skew discards data."
PLACE = {"kind": "explain", "unit": 1, "start": 0, "end": len(QUOTE), "quote": QUOTE}
SAID = json.dumps(
    {
        "plain": "A wrong clock loses edits.",
        "terms": [{"term": "Clock skew", "means": "Clocks apart"}],
    }
)


def said(text: str) -> dict[str, Any]:
    return {"type": "paragraph", "spans": [{"text": text}]}


@pytest.fixture
def item(owner_client: Client) -> Item:
    return Item.objects.create(
        source="NL",
        guid="a",
        title="Sync notes",
        blocks=[said("Not sent."), said(f"{QUOTE} Nobody notices.")],
        published_at=timezone.now(),
    )


def on() -> None:
    ready("openai")
    FeatureModel.objects.create(feature="explain", provider="openai", model="gpt-example")


def test_explained_once_from_the_words_and_their_paragraph_then_simpler(
    owner_client: Client,
    item: Item,
    model: Any,  # noqa: F811
) -> None:
    where = f"/api/items/{item.pk}/facts"

    def ask(**more: Any) -> Any:
        return owner_client.post(where, {**PLACE, **more}, content_type="application/json").json()

    refused = ask()
    assert refused["needs"] == "model" and "Explain" in refused["problem"]
    on()
    model.said = SAID
    first = ask()
    assert first["status"] == "asked" and ask()["id"] == first["id"]
    check_fact(check_id=first["id"])
    sent = model.seen[0][2]
    assert not sent.get("tools")
    assert "Nobody notices." in sent["input"] and "Not sent." not in sent["input"]
    done = owner_client.get(f"/api/facts/{first['id']}").json()
    assert (done["status"], done["why"]) == ("done", "A wrong clock loses edits.")
    assert done["terms"] == [{"term": "Clock skew", "means": "Clocks apart"}]

    simpler = ask(level=1)
    check_fact(check_id=simpler["id"])
    assert "Before:\nA wrong clock loses edits." in model.seen[1][2]["input"]
    # Both are kept, and the same words checked for facts are another matter.
    assert ask()["id"] == first["id"] and ask(level=1)["id"] == simpler["id"]
    assert len(model.seen) == 2
    assert {row.feature for row in Usage.objects.all()} == {"explain"}
    assert ask(kind="fact")["needs"] == "model"


def test_words_of_a_book_are_explained_and_a_post_of_x_is_not(
    owner_client: Client,
    item: Item,
    model: Any,  # noqa: F811
) -> None:
    on()
    book = Book.objects.create(key="k", title="The Slow Clock", format="EPUB", size=1, letters=99)
    BookPart.objects.create(book=book, n=0, first=0, start=0, blocks=[said("Before it.")])
    BookPart.objects.create(book=book, n=1, first=1, start=10, blocks=[said(f"He sat. {QUOTE}")])
    model.said = SAID
    where = f"/api/books/{book.pk}/explain"
    got = owner_client.post(where, PLACE, content_type="application/json").json()
    check_fact(check_id=got["id"])
    asked = model.seen[0][2]["input"]
    assert "He sat." in asked and "The Slow Clock" in asked and "Before it." not in asked
    assert owner_client.get(f"/api/facts/{got['id']}").json()["status"] == "done"
    Item.objects.filter(pk=item.pk).update(source="X")
    refused = owner_client.post(
        f"/api/items/{item.pk}/facts", PLACE, content_type="application/json"
    )
    assert refused.status_code == 422 and FactCheck.objects.count() == 1


def test_what_is_begun_is_listed_with_the_last_read_first(owner_client: Client) -> None:
    now = timezone.now()

    def begun(title: str, progress: float, days: int) -> Item:
        read = now - timedelta(days=days)
        return Item.objects.create(
            source="WEB", guid=title, title=title, progress=progress, read_at=read,
            published_at=read,
        )  # fmt: skip

    old, new = begun("Old", 0.4, 5), begun("New", 0.2, 1)
    begun("Finished", 1, 1)
    # Its notes and links are left, which is done; of a long one, minutes of reading are.
    begun("Notes", 0.96, 1)
    long = begun("Long", 0.96, 9)
    Item.objects.filter(pk=long.pk).update(body="word " * 9000)
    begun("Opened", 0, 1)
    Book.objects.create(key="k", title="A book", format="EPUB", size=1, letters=9, shelf="reading")

    def listed() -> list[str]:
        return [row["title"] for row in owner_client.get("/api/items?show=begun").json()]

    def reach(item: Item, progress: float) -> None:
        owner_client.patch(
            f"/api/items/{item.pk}", {"progress": progress}, content_type="application/json"
        )

    assert listed() == ["New", "Old", "Long"]
    assert owner_client.get("/api/counts").json()["begun"] == 4
    long.delete()
    reach(old, 0.6)
    assert listed() == ["Old", "New"]
    # Marked finished and taken back, it is where it was.
    reach(new, 1)
    assert listed() == ["Old"]
    reach(new, 0.2)
    assert listed() == ["Old", "New"]
