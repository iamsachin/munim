from datetime import timedelta
from typing import Any

import httpx
from django.test import Client
from django.utils import timezone

from reader import previews
from reader.models import Digest, Item, Mute
from reader.tasks import picture_today, write_digests

PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64


def page(head: str) -> bytes:
    return f"<html><head><title>A page</title>{head}</head><body>Words.</body></html>".encode()


def linked(href: str) -> dict[str, Any]:
    return {"type": "paragraph", "spans": [{"text": href, "href": href}]}


def test_a_pages_preview_picture_is_the_one_it_names_for_a_share() -> None:
    at = "https://a.example/posts/one"
    shared = '<meta property="og:image" content="https://cdn.example/one.png">'
    assert previews.picture_in(page(shared), at) == "https://cdn.example/one.png"
    # An address written from the page is made whole; the first one named is the one kept.
    both = '<meta name="twitter:image" content="/img/two.jpg">' + shared
    assert previews.picture_in(page(both), at) == "https://a.example/img/two.jpg"
    assert previews.picture_in(page(""), at) == ""
    # Only a web address can be fetched.
    assert (
        previews.picture_in(page('<meta property="og:image" content="data:image/png,x">'), at) == ""
    )


def test_the_page_an_item_is_about(db: None) -> None:
    reply = {"who": "pfk", "depth": 0, "blocks": [linked("https://reply.example/other")]}
    story = Item(source="HN", url="https://news.ycombinator.com/item?id=1", comments=[reply])
    # A story is about what its own text links to, not its discussion or a reply's link.
    assert previews.page_of(story) == ""
    story.blocks = [linked("https://a.example/post")]
    assert previews.page_of(story) == "https://a.example/post"
    assert (
        previews.page_of(Item(source="RSS", url="https://b.example/article"))
        == "https://b.example/article"
    )
    assert previews.page_of(Item(source="NL", url="")) == ""
    # X is never asked for a page.
    assert previews.page_of(Item(source="X", url="https://x.com/someone/status/1")) == ""


def test_a_digests_items_get_their_pages_preview_picture_once(
    owner_client: Client, web: Any
) -> None:
    now = timezone.now()

    def item(guid: str, **more: Any) -> Item:
        return Item.objects.create(guid=guid, title=guid, published_at=now, **more)

    story = item("story", source="HN", blocks=[linked("https://a.example/post")])
    plain = item("plain", source="RSS", url="https://b.example/plain")
    broken = item("broken", source="RSS", url="https://c.example/gone")
    still = {"type": "video", "src": "https://d.example/still.jpg", "alt": "", "video": "abc"}
    video = item("video", source="YT", media="Video", url="https://d.example/watch", blocks=[still])
    unnamed = item("unnamed", source="RSS", url="https://e.example/not-in-a-digest")
    cites = [{"item": one.pk, "source": one.source, "title": one.title, "origin": "", "icon": None}
             for one in (story, plain, broken, video)]  # fmt: skip
    Digest.objects.create(kind="daily", day=now.date(), lead="Four things.",
                          sections=[{"head": "All", "text": "Four.", "cites": cites}])  # fmt: skip
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        html = {"Content-Type": "text/html"}
        if request.url.host == "a.example":
            shared = '<meta property="og:image" content="https://cdn.example/a.png">'
            return httpx.Response(200, content=page(shared), headers=html)
        if request.url.host == "b.example":
            return httpx.Response(200, content=page(""), headers=html)
        if request.url.host == "cdn.example":
            return httpx.Response(200, content=PNG, headers={"Content-Type": "image/png"})
        return httpx.Response(500)

    web(handler)
    # The hourly digest task looks for them; nothing is due to be written, Digest being off.
    write_digests(timestamp=0)
    assert sorted(asked) == [
        "https://a.example/post",
        "https://b.example/plain",
        "https://c.example/gone",
    ]
    kept = {one.guid: one.preview for one in Item.objects.all()}
    # Found, none named, could not be read: each is settled. One with a picture of its own, and
    # one no digest names, are not looked at.
    assert kept == {
        "story": "https://cdn.example/a.png",
        "plain": "",
        "broken": "",
        "video": None,
        "unnamed": None,
    }
    assert unnamed.pk  # never fetched: it is in no digest

    # Run again, no page is fetched twice.
    write_digests(timestamp=0)
    assert len(asked) == 3

    told = owner_client.get("/api/digests").json()["daily"]["sections"][0]["cites"]
    # A card with no picture names the site its page is on; a story's is what it links to.
    assert [(cite["site"], cite["site_icon"]) for cite in told] == [
        ("a.example", f"/api/items/{story.pk}/links/0/icon"),
        ("b.example", None),
        ("c.example", None),
        ("d.example", None),
    ]
    assert [cite["thumb"] for cite in told] == [
        f"/api/items/{story.pk}/preview?size=small",
        None,
        None,
        f"/api/items/{video.pk}/images/0?size=small",
    ]
    # A list says the same picture of each, for Today.
    pictures = {row["id"]: row["picture"] for row in owner_client.get("/api/items").json()}
    assert pictures[story.pk] == f"/api/items/{story.pk}/preview?size=small"
    assert pictures[video.pk] == f"/api/items/{video.pk}/images/0?size=small"
    # The picture comes through this server, like any picture; one that was not found cannot
    # be asked for.
    got = owner_client.get(f"/api/items/{story.pk}/preview")
    assert (got.status_code, got["Content-Type"], got.content) == (200, "image/png", PNG)
    assert asked[-1] == "https://cdn.example/a.png"
    assert owner_client.get(f"/api/items/{plain.pk}/preview").status_code == 404
    assert Client().get(f"/api/items/{story.pk}/preview").status_code == 401


def test_what_today_can_offer_gets_its_pages_picture_once(db: None, web: Any) -> None:
    now = timezone.now()

    def item(guid: str, hours: int = 1, **more: Any) -> Item:
        more = {"source": "RSS", "url": f"https://{guid}.example/post", **more}
        when = now - timedelta(hours=hours)
        return Item.objects.create(guid=guid, title=guid, published_at=when, **more)

    item("new")
    item("story", source="HN", blocks=[linked("https://story.example/post")])
    item("queued", 900, later_at=now, read_at=now)
    item("begun", 900, progress=0.4, read_at=now)
    # None of these is Today's to show, or may be asked for.
    item("read", read_at=now)
    item("old", 900)
    item("letter", source="NL")
    item("post", source="X")
    item("muted")
    Mute.objects.create(kind="word", name="muted")
    item("own", blocks=[{"type": "image", "src": "https://own.example/a.png", "alt": ""}])
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.host)
        shared = '<meta property="og:image" content="/a.png">'
        return httpx.Response(200, content=page(shared), headers={"Content-Type": "text/html"})

    web(handler)
    picture_today(timestamp=0)
    assert sorted(asked) == ["begun.example", "new.example", "queued.example", "story.example"]
    assert Item.objects.get(guid="new").preview == "https://new.example/a.png"
    picture_today(timestamp=0)
    assert len(asked) == 4


def test_a_busy_day_does_not_send_munim_to_every_page(db: None, web: Any, monkeypatch: Any) -> None:
    monkeypatch.setattr(previews, "MOST_NEW", 2)
    for n in range(5):
        Item.objects.create(
            source="HN", guid=str(n), title=str(n), replies=n, published_at=timezone.now(),
            blocks=[linked(f"https://s{n}.example/")],
        )  # fmt: skip
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.host)
        return httpx.Response(500)

    web(handler)
    for _ in range(3):
        picture_today(timestamp=0)
    # The most discussed, and no more of them on the next pass.
    assert sorted(asked) == ["s3.example", "s4.example"]
