"""Discover: pieces to read, found by the owner's own press; every one a page the search really
returned and Munim could open."""

import json
from datetime import timedelta
from typing import Any

import httpx
import pytest
from django.test import Client
from django.utils import timezone

from ai import providers
from ai.models import FeatureModel, Usage
from reader import discover
from reader.models import Discovery, Item
from reader.tasks import look_for
from tests.test_ask import KEY, model, ready  # noqa: F401

ASKED = {"question": "Time before clocks", "kinds": ["Long reads"], "since": "year"}
SITE = "https://almanac.example"


def page(title: str, words: int = 700) -> str:
    return (
        f"<html><head><title>{title}</title><meta property='og:image' content='/cover.png'>"
        "<link rel='alternate' type='application/rss+xml' href='/feed.xml'></head>"
        f"<body><article><h1>{title}</h1><p>{'An hour was a part of the day. ' * (words // 7)}</p>"
        "</article></body></html>"
    )


@pytest.fixture
def internet(web: Any, monkeypatch: pytest.MonkeyPatch) -> Any:
    """Three pages that open and one that refuses; and a model that names those, one that no
    search returned, and a post of X. `calls` is what it was asked, each time."""

    class Stand:
        calls: list[tuple[str, str, int]] = []
        fetched: list[str] = []
        chosen: dict[str, Any] = {
            "lead": "They agree on the tools.",
            "keep": [
                {"n": 1, "group": "start", "why": "The clearest."},
                {"n": 9, "group": "start", "why": "Made up."},
            ],
            "left": [{"n": 2, "why": "Repeats the first."}],
        }
        during: Any = None

    stand = Stand()
    stand.calls, stand.fetched = [], []

    def serve(request: httpx.Request) -> httpx.Response:
        stand.fetched.append(str(request.url))
        if request.url.path == "/closed":
            return httpx.Response(403)
        title = request.url.path.strip("/").title()
        return httpx.Response(200, html=page(title))

    web(serve)

    def answer(*args: Any, searches: int, searched: Any) -> providers.Answer:
        instructions, asked, found = args[3], args[4], args[6]
        stand.calls.append((instructions, asked, searches))
        if found is None:
            return providers.Answer(json.dumps(stand.chosen), 100, 10)
        searched("timekeeping before clocks")
        round_ = len(stand.calls)
        paths = ["hours", "water", "closed"] if round_ < 3 else ["hours", "newer"]
        found({f"{SITE}/{path}?utm_source=openai": "" for path in paths})
        found({"https://x.com/someone/1": "A post"})
        if stand.during:
            stand.during()
        named = [f"{SITE}/{path}" for path in paths]
        named += ["https://made-up.example/", "https://x.com/someone/1", "not an address"]
        return providers.Answer(json.dumps({"pages": [{"url": url} for url in named]}), 50, 5)

    monkeypatch.setattr(providers, "answer", answer)
    return stand


def on() -> None:
    ready("openai")
    FeatureModel.objects.create(feature="discover", provider="openai", model="gpt-example")


def post(client: Client, path: str, body: dict[str, Any]) -> Any:
    return client.post(f"/api/discoveries{path}", body, content_type="application/json")


def told(client: Client, pk: int) -> Any:
    return client.get(f"/api/discoveries/{pk}").json()


def test_only_pages_the_search_returned_and_that_open_are_brought(
    owner_client: Client, internet: Any
) -> None:
    refused = post(owner_client, "", ASKED).json()
    assert (refused["id"], refused["needs"]) == (0, "model") and not Discovery.objects.exists()
    on()
    asked = post(owner_client, "", ASKED).json()
    assert asked["status"] == "asked" and internet.calls == []
    look_for(discovery_id=asked["id"])
    look_for(discovery_id=asked["id"])

    (_, wanted, searches), (_, given, none) = internet.calls
    assert "Long reads" in wanted and "last year" in wanted and (searches, none) == (8, 0)
    assert "[1] Hours" in given and "An hour was a part of the day" in given
    assert all(SITE in url for url in internet.fetched) and len(internet.fetched) == 3
    got = told(owner_client, asked["id"])
    [piece] = got["pieces"]
    assert (piece["title"], piece["group"], piece["why"]) == ("Hours", "start", "The clearest.")
    assert piece["minutes"] == 4 and piece["date"] == ""
    assert piece["feed"] == f"{SITE}/feed.xml"
    assert piece["picture"] == f"/api/discoveries/{asked['id']}/pictures/0"
    assert (got["status"], got["looked"], got["steps"]) == ("done", 3, [])
    assert {(one["title"], one["why"]) for one in got["left"]} == {
        ("almanac.example", "The page's server answered 403."),
        ("Water", "Repeats the first."),
    }
    assert [row.feature for row in Usage.objects.all()] == ["discover", "discover"]


def test_more_is_looked_for_beside_what_was_found(owner_client: Client, internet: Any) -> None:
    on()
    pk = post(owner_client, "", ASKED).json()["id"]
    look_for(discovery_id=pk)
    first = told(owner_client, pk)["pieces"][0]["url"]
    Item.objects.create(
        source="WEB", guid=first, url=first, title="Hours", published_at=timezone.now()
    )
    assert told(owner_client, pk)["pieces"][0]["item_id"] is not None
    assert post(owner_client, f"/{pk}/again", {"wants": " "}).status_code == 422
    post(owner_client, f"/{pk}/again", {"wants": "Newer"})
    # What was found stays in view while more is looked for.
    assert told(owner_client, pk)["status"] == "asked" and told(owner_client, pk)["pieces"]
    look_for(discovery_id=pk)
    assert "now want: Newer" in internet.calls[2][1] and first in internet.calls[2][1]
    pieces = told(owner_client, pk)["pieces"]
    assert [(one["title"], one["group"], one["asked"]) for one in pieces] == [
        ("Newer", "more", "Newer"),
        ("Hours", "start", ""),
    ]
    # One that is not for the owner is out of sight, and said so the next time.
    change = {"gone": pieces[0]["url"], "keep": True}
    path = f"/api/discoveries/{pk}"
    left = owner_client.patch(path, change, content_type="application/json").json()
    assert [one["title"] for one in left["pieces"]] == ["Hours"] and left["keep"] is True
    # Its number, and so its picture, is still its own.
    assert left["pieces"][0]["picture"].endswith("/1")
    back = owner_client.patch(path, {"back": change["gone"]}, content_type="application/json")
    assert len(back.json()["pieces"]) == 2


def test_stopped_it_brings_nothing_and_is_not_kept(owner_client: Client, internet: Any) -> None:
    on()
    pk = post(owner_client, "", ASKED).json()["id"]

    def stop() -> None:
        assert told(owner_client, pk)["steps"] == [
            {"did": "searched", "what": "timekeeping before clocks"}
        ]
        assert post(owner_client, f"/{pk}/stop", {}).status_code == 204

    internet.during = stop
    look_for(discovery_id=pk)
    assert not Discovery.objects.exists() and len(internet.calls) == 1


def test_only_what_was_switched_on_is_looked_for_each_week(
    owner_client: Client, internet: Any
) -> None:
    on()
    pks = [post(owner_client, "", ASKED).json()["id"] for _ in range(3)]
    Discovery.objects.update(done_at=timezone.now(), asked_at=timezone.now() - timedelta(days=7))
    Discovery.objects.filter(pk__in=pks[:2]).update(keep=True)
    Discovery.objects.filter(pk=pks[1]).update(asked_at=timezone.now())
    assert discover.due() == [pks[0]] and discover.due() == []
    look_for(discovery_id=pks[0])
    assert "last two weeks" in internet.calls[0][1]
    assert told(owner_client, pks[0])["pieces"][0]["group"] == "week"


def test_nothing_good_is_said_and_no_page_is_a_reason_to_make_one_up(
    owner_client: Client, internet: Any
) -> None:
    on()
    internet.chosen = {"lead": "", "keep": [], "left": []}
    pk = post(owner_client, "", ASKED).json()["id"]
    look_for(discovery_id=pk)
    got = told(owner_client, pk)
    assert got["status"] == "done" and got["pieces"] == [] and got["looked"] == 3
    listed = owner_client.get("/api/discoveries").json()
    assert [row["question"] for row in listed["earlier"]] == ["Time before clocks"]
    assert owner_client.delete(f"/api/discoveries/{pk}").status_code == 204
