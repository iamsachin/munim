"""Tags: the words the owner files items and highlights under."""

from datetime import timedelta
from typing import Any

from django.test import Client
from django.utils import timezone

from munim import data
from reader import old, tags
from reader.models import Highlight, Item, Source, Tag


def put(client: Client, path: str, names: list[str]) -> Any:
    return client.put(f"/api/{path}/tags", {"tags": names}, content_type="application/json")


def item(name: str, **fields: Any) -> Item:
    return Item.objects.create(
        source=Source.HACKER_NEWS, guid=name, title=name, published_at=timezone.now(), **fields
    )


def test_a_tag_is_kept_in_lower_case_once_and_without_stray_spaces() -> None:
    assert tags.clean(["Rust", " rust ", "Slow   Web", "", "  "]) == ["rust", "slow web"]
    assert len(tags.clean(["x" * 90])[0]) == tags.LONGEST
    assert len(tags.clean([str(n) for n in range(50)])) == tags.MOST


def test_items_and_highlights_are_tagged_listed_by_tag_and_a_tag_with_nothing_goes(
    owner_client: Client,
) -> None:
    story, other = item("A story"), item("Another")
    marked = Highlight.objects.create(item=other, unit=0, start=0, end=1, quote="words")

    # Setting an item's tags says what they now are; they come back with the item everywhere.
    changed = put(owner_client, f"items/{story.pk}", ["Rust", "to read"])
    assert (changed.status_code, changed.json()["tags"]) == (200, ["rust", "to read"])
    assert owner_client.get(f"/api/items/{story.pk}").json()["tags"] == ["rust", "to read"]
    assert owner_client.get("/api/items").json()[1]["tags"] == ["rust", "to read"]
    # A highlight has tags of its own, apart from its item's.
    assert put(owner_client, f"highlights/{marked.pk}", ["rust"]).json()["tags"] == ["rust"]
    assert owner_client.get(f"/api/items/{other.pk}").json()["tags"] == []

    # Each tag is a view: what is under it, and how much.
    assert owner_client.get("/api/tags").json() == [
        {"name": "rust", "items": 1, "highlights": 1},
        {"name": "to read", "items": 1, "highlights": 0},
    ]
    assert [row["title"] for row in owner_client.get("/api/items?tag=rust").json()] == ["A story"]
    assert [h["tags"] for h in owner_client.get("/api/highlights").json()] == [["rust"]]

    # Leaving a tag out removes it, and a tag nothing has any more is forgotten.
    assert put(owner_client, f"items/{story.pk}", ["rust"]).json()["tags"] == ["rust"]
    assert [tag["name"] for tag in owner_client.get("/api/tags").json()] == ["rust"]
    put(owner_client, f"items/{story.pk}", [])
    put(owner_client, f"highlights/{marked.pk}", [])
    assert Tag.objects.count() == 0

    # Too long a tag, too many, or something that is not there, is refused.
    assert put(owner_client, f"items/{story.pk}", ["x" * 41]).status_code == 422
    assert put(owner_client, f"items/{story.pk}", ["a"] * 21).status_code == 422
    assert put(owner_client, "items/999999", ["rust"]).status_code == 404


def test_a_tagged_item_is_kept_as_a_saved_one_is_and_tags_go_with_everything(
    owner_client: Client,
) -> None:
    long_ago = timezone.now() - timedelta(days=400)
    kept, gone = item("Tagged", added_at=long_ago), item("Untouched", added_at=long_ago)
    put(owner_client, f"items/{kept.pk}", ["keep"])
    assert old.remove() == 1
    assert list(Item.objects.values_list("pk", flat=True)) == [kept.pk]
    assert not Item.objects.filter(pk=gone.pk).exists()

    data.delete_all()
    assert Tag.objects.count() == 0


def test_tags_need_an_open_session(client: Client, db: None) -> None:
    assert client.get("/api/tags").status_code == 401
    assert put(client, "items/1", ["rust"]).status_code == 401
