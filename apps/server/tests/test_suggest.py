import json
from collections.abc import Callable
from typing import Any

import httpx
from django.test import Client
from django.utils import timezone

from reader.models import Activity, Feed, Item, PassedSite

Handler = Callable[[httpx.Request], httpx.Response]


def page(address: str, title: str) -> None:
    Item.objects.create(
        source="WEB", guid=address, url=address, title=title, published_at=timezone.now()
    )


def hosts(client: Client) -> list[str]:
    return [site["host"] for site in client.get("/api/suggestions").json()]


def test_sites_of_saved_pages_are_suggested_unless_followed_or_passed(
    owner_client: Client,
) -> None:
    page("https://notes.example/one", "One")
    page("https://www.essays.example/a", "A")
    page("https://essays.example/b", "B")
    page("https://wire.example/post", "Already followed")
    page("https://blog.example/x", "Followed by its site")
    page("https://x.com/someone/status/1", "A post, from where everything is posted")
    Feed.objects.create(url="https://wire.example/feed", title="Wire")
    Feed.objects.create(
        url="https://feeds.example/blog.xml", title="Blog", site_url="https://www.blog.example/"
    )
    # A post is no reason to follow the place it was posted to.
    Item.objects.create(
        source="HN",
        guid="1",
        url="https://news.example/item",
        title="Post",
        published_at=timezone.now(),
    )

    found = owner_client.get("/api/suggestions").json()
    # The site with the most pages first, "www" or not; its pages the latest first.
    assert [site["host"] for site in found] == ["essays.example", "notes.example"]
    assert [saved["title"] for saved in found[0]["pages"]] == ["B", "A"]

    def passed(host: str, passed: bool) -> list[str]:
        body = {"host": host, "passed": passed}
        response = owner_client.put("/api/suggestions/passed", body, "application/json")
        return [site["host"] for site in response.json()]

    assert passed("essays.example", True) == ["notes.example"]
    assert hosts(owner_client) == ["notes.example"]
    # Asked twice, it is passed over once; taken back, it is suggested again.
    assert passed("essays.example", True) == ["notes.example"]
    assert PassedSite.objects.count() == 1
    assert passed("essays.example", False) == ["essays.example", "notes.example"]


def test_a_topic_is_searched_on_hacker_news_once_and_its_sites_ranked(
    owner_client: Client, web: Callable[[Handler], None]
) -> None:
    asked: list[httpx.URL] = []
    hits = [
        {"title": "Index choice", "url": "https://pg.example/index", "points": 600},
        {"title": "Vacuum", "url": "https://www.pg.example/vacuum", "points": 400},
        {"title": "Queues", "url": "https://queue.example/a", "points": 900, "created_at_i": 1},
        {"title": "A repository", "url": "https://github.com/some/thing", "points": 5000},
        {"title": "Followed already", "url": "https://wire.example/pg", "points": 4000},
        {"title": "Ask HN: which Postgres book?", "url": None, "points": 3000},
        {"title": None, "url": "https://odd.example/", "points": 1},
    ]

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url)
        return httpx.Response(200, content=json.dumps({"hits": hits}).encode())

    web(handler)
    Feed.objects.create(url="https://wire.example/feed", title="Wire")

    def search(topic: str) -> Any:
        return owner_client.post("/api/suggestions/search", {"q": topic}, "application/json")

    found = search("  postgres   queues ").json()
    assert [(site["host"], site["stories"], site["points"]) for site in found] == [
        ("pg.example", 2, 1000),
        ("queue.example", 1, 900),
    ]
    assert [story["title"] for story in found[0]["top"]] == ["Index choice", "Vacuum"]
    # One request, to Hacker News' search, for stories of the past year about those words.
    assert len(asked) == 1 and asked[0].host == "hn.algolia.com"
    assert asked[0].params["query"] == "postgres queues" and asked[0].params["tags"] == "story"
    assert asked[0].params["numericFilters"].startswith("created_at_i>")
    assert Activity.objects.get().what == "Sites about postgres queues: 2 found"

    # Nothing typed asks nobody; an answer that cannot be read says so, and is logged.
    assert search("   ").status_code == 422 and len(asked) == 1
    web(lambda request: httpx.Response(200, content=b"<html>not json</html>"))
    refused = search("rust")
    assert refused.status_code == 422
    assert refused.json()["detail"] == "Hacker News sent something Munim could not read."
    assert Activity.objects.order_by("-pk")[0].problem == refused.json()["detail"]


def test_suggestions_need_an_open_session(client: Client, db: None) -> None:
    assert client.get("/api/suggestions").status_code == 401
    assert client.post("/api/suggestions/search", {"q": "x"}, "application/json").status_code == 401
