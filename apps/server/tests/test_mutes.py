from datetime import timedelta
from typing import Any

import pytest
from django.db import connection
from django.db.migrations.executor import MigrationExecutor
from django.test import Client
from django.utils import timezone

from reader import digest, mutes, old
from reader.models import Digest, Feed, Highlight, Item, Match, Mute, Tag, Watch

from .conftest import post


@pytest.fixture
def held(owner_client: Client) -> Client:
    """What an install might hold, all of the past week, newest first by the order given."""
    wire = Feed.objects.create(
        url="https://feeds.example.net/wire", site_url="https://www.wire.example/", title="The Wire"
    )
    rows: list[dict[str, Any]] = [
        {"source": "HN", "title": "Crypto exchange explains", "by": "promo_bot"},
        {"source": "HN", "title": "On cryptography", "by": "ann"},
        {"source": "HN", "title": "My shortener", "leads_to": "https://go.Links.example/x"},
        {"source": "X", "title": "A post", "origin": "@promo_bot"},
        {"source": "YT", "title": "C++ in ten minutes", "origin": "Ann"},
        {"source": "RSS", "title": "Ten things to buy", "feed": wire},
        {"source": "WEB", "title": "Crypto, a page I saved", "url": "https://links.example/a"},
    ]
    for n, row in enumerate(rows):
        Item.objects.create(
            **{"guid": str(n), "published_at": timezone.now() - timedelta(hours=n), **row}
        )
    return owner_client


def listed(client: Client, query: str = "") -> list[str]:
    return [item["title"].split()[0].strip(",") for item in client.get(f"/api/items{query}").json()]


EVERYTHING = ["Crypto", "On", "My", "A", "C++", "Ten", "Crypto"]


def mute(client: Client, kind: str, name: str) -> dict[str, Any]:
    made = post(client, "mutes", {"kind": kind, "name": name})
    assert made.status_code == 201, made.content
    return dict(made.json())


@pytest.mark.parametrize(
    ("kind", "name", "gone"),
    [
        # Whole words, in any case, in the title: not "cryptography", and never a saved page.
        ("word", "crypto", [0]),
        ("word", "Things  to", [5]),
        ("word", "c++", [4]),
        ("word", ".*", []),
        # Where it leads, a site under the one named included, however the address is typed.
        ("site", "https://www.links.example/about", [2]),
        ("site", "inks.example", []),
        # A feed's own site hides its articles, wherever each of them is.
        ("site", "wire.example", [5]),
        # Who posted it, with or without the @, whole and in any case; a feed by its name.
        ("person", "@promo_bot", [0, 3]),
        ("person", "ann", [1, 4]),
        ("person", "the wire", [5]),
        ("person", "promo", []),
    ],
)
def test_a_mute_hides_what_it_names_and_unmuting_brings_it_back(
    held: Client, kind: str, name: str, gone: list[int]
) -> None:
    trial = held.get("/api/mutes/trial", {"kind": kind, "name": name}).json()
    assert trial == {"week": len(gone)}
    made = mute(held, kind, name)
    assert made["week"] == len(gone)
    left = [title for n, title in enumerate(EVERYTHING) if n not in gone]
    assert listed(held) == left
    assert held.get("/api/counts").json()["stream"] == len(left)
    assert held.delete(f"/api/mutes/{made['id']}").status_code == 204
    assert listed(held) == EVERYTHING


def test_what_the_owner_keeps_is_never_hidden(held: Client) -> None:
    mute(held, "person", "promo_bot")
    assert listed(held, "?q=explains") == []
    story = Item.objects.get(by="promo_bot")
    for kept in ({"saved": True}, {"later": True}, {"unmuted": True}):
        held.patch(f"/api/items/{story.pk}", kept, "application/json")
        assert listed(held)[0] == "Crypto" and len(listed(held)) == 6, kept
        held.patch(f"/api/items/{story.pk}", dict.fromkeys(kept, False), "application/json")
        assert len(listed(held)) == 5
    story.tags.add(Tag.objects.create(name="money"), Tag.objects.create(name="ops"))
    assert listed(held) == ["Crypto", "On", "My", "C++", "Ten", "Crypto"]
    story.tags.clear()
    Highlight.objects.create(item=story, unit=0, start=0, end=4, quote="Cryp")
    assert len(listed(held)) == 6


def test_the_list_of_mutes_says_what_each_hid_and_which_hid_an_item(held: Client) -> None:
    mute(held, "word", "crypto")
    mute(held, "person", "promo_bot")
    old_one = Item.objects.get(origin="@promo_bot")
    Item.objects.filter(pk=old_one.pk).update(published_at=timezone.now() - timedelta(days=9))
    now = held.get("/api/mutes").json()
    assert [(m["name"], m["week"]) for m in now["mutes"]] == [("promo_bot", 1), ("crypto", 1)]
    # Hidden by both, and counted once.
    assert now["week"] == 1
    assert [(i["title"], i["by"]) for i in now["lately"]] == [
        ("Crypto exchange explains", "promo_bot")
    ]


def test_a_mute_that_cannot_be_or_is_already_there_is_refused(held: Client) -> None:
    for kind, name in (
        ("word", "  "),
        ("site", "not a site"),
        ("site", "http://["),
        ("person", "@"),
    ):
        assert post(held, "mutes", {"kind": kind, "name": name}).status_code == 422, name
        assert held.get("/api/mutes/trial", {"kind": kind, "name": name}).status_code == 422
    mute(held, "site", "Links.example")
    again = post(held, "mutes", {"kind": "site", "name": "https://links.example/"})
    assert again.status_code == 409
    assert again.json()["detail"] == "links.example is already muted."


def test_a_mute_beats_a_watch_and_is_kept_out_of_the_digest(held: Client) -> None:
    watch = Watch.objects.create(name="crypto", kind=Watch.Kind.KEYWORD)
    for item in Item.objects.filter(title__startswith="Crypto"):
        Match.objects.create(watch=watch, item=item)
    mute(held, "person", "promo_bot")
    found = held.get("/api/watches").json()
    assert (found["watches"][0]["week"], found["watches"][0]["total"]) == (1, 1)
    assert [match["source"] for match in found["matches"]] == ["WEB"]
    assert len(held.get(f"/api/watches/{watch.pk}/matches").json()) == 1
    assert held.get("/api/counts").json()["watches"] == 1
    today = Digest(kind="daily", day=timezone.now().date(), written_at=timezone.now())
    assert "Crypto exchange explains" not in [item.title for item in digest.chosen(today)]


def test_marking_a_list_read_leaves_what_it_does_not_show(held: Client) -> None:
    mute(held, "person", "promo_bot")
    assert len(post(held, "items/read", {"read": True}).json()["ids"]) == 5
    assert Item.objects.get(by="promo_bot").read_at is None


def test_an_item_says_what_it_can_be_muted_by(held: Client) -> None:
    said = {i["title"].split()[0]: (i["by"], i["site"]) for i in held.get("/api/items").json()}
    assert said["My"] == ("", "go.links.example")
    assert said["A"] == ("@promo_bot", "")
    assert said["C++"] == ("Ann", "")
    assert said["Crypto,"] == ("", "")


def test_an_article_fetched_again_leads_where_it_now_is(held: Client) -> None:
    found, _ = Item.objects.update_or_create(guid="5", defaults={"url": "https://moved.example/a"})
    found.refresh_from_db()
    assert found.leads_to == "https://moved.example/a"


def test_one_asked_to_be_shown_is_not_removed_for_its_age(held: Client) -> None:
    Item.objects.update(added_at=timezone.now() - timedelta(days=400))
    Item.objects.filter(by="ann").update(unmuted=True)
    old.remove()
    assert Item.objects.filter(by="ann").exists() and not Item.objects.filter(source="YT").exists()


def test_nothing_is_asked_of_items_when_nothing_is_muted(owner_client: Client) -> None:
    rows = Item.objects.all()
    assert mutes.visible(rows) is rows and not Mute.objects.exists()


@pytest.mark.django_db(transaction=True)
def test_items_already_held_are_told_what_they_lead_to() -> None:
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0031_small_gaps")])
    before = executor.loader.project_state([("reader", "0031_small_gaps")]).apps
    link = "https://links.example/a"

    def story(guid: str, blocks: list[dict[str, object]]) -> None:
        before.get_model("reader", "Item").objects.create(
            source="HN", guid=guid, title=guid, url=f"https://hn.example/{guid}",
            blocks=blocks, published_at=timezone.now(),
        )  # fmt: skip

    story("a link", [{"type": "paragraph", "spans": [{"text": link, "href": link}]}])
    story(
        "a text", [{"type": "paragraph", "spans": [{"text": "See "}, {"text": link, "href": link}]}]
    )
    story("empty", [])
    before.get_model("reader", "Item").objects.create(
        source="YT", guid="v", title="v", url="https://video.example/v", published_at=timezone.now()
    )
    executor = MigrationExecutor(connection)
    executor.migrate(executor.loader.graph.leaf_nodes())
    assert dict(Item.objects.values_list("title", "leads_to")) == {
        "a link": link,
        "a text": "https://hn.example/a text",
        "empty": "https://hn.example/empty",
        "v": "https://video.example/v",
    }
    Item.objects.all().delete()
