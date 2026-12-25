from datetime import timedelta
from decimal import Decimal
from typing import Any

import httpx
import pytest
from django.test import Client
from django.utils import timezone

from ai.models import Usage
from reader import activity
from reader.models import Activity, Connection, Feed, Item, Source
from reader.tasks import poll_feeds, poll_hacker_news, trim_activity
from tests.conftest import post
from tests.test_pages import PAGE, page


def lines() -> list[tuple[str, str, int, str]]:
    return [(a.source, a.what, a.found, a.problem) for a in Activity.objects.order_by("id")]


def test_a_run_leaves_one_line_with_what_is_new_of_its_source(db: None) -> None:
    def one(source: str) -> None:
        Item.objects.create(
            source=source, guid=f"{source} {Item.objects.count()}", published_at=timezone.now()
        )

    one("RSS")

    def run() -> None:
        one("RSS")
        one("RSS")
        # Another source's item made meanwhile is not this run's.
        one("HN")

    activity.noted("RSS", "3 feeds", run, lambda: "")
    assert lines() == [("RSS", "3 feeds", 2, "")]

    # A run that breaks still leaves its line, with what it had fetched and what went wrong.
    def broken() -> None:
        one("HN")
        raise RuntimeError

    with pytest.raises(RuntimeError):
        activity.noted("HN", "Front page", broken, lambda: "Hacker News did not answer.")
    assert lines()[1] == ("HN", "Front page", 1, "Hacker News did not answer.")


def test_a_source_that_is_off_leaves_no_line_and_a_failing_one_says_why(
    owner_client: Client, web: Any
) -> None:
    web(lambda request: httpx.Response(500))
    # Nothing is followed and nothing is switched on: nothing is fetched, and nothing is said.
    poll_feeds(timestamp=0)
    poll_hacker_news(timestamp=0)
    assert lines() == []

    Feed.objects.create(url="https://slow.example/feed", title="The Slow Server")
    Feed.objects.create(url="https://wire.example/feed", title="Wire Notes")
    Connection.objects.create(source=Source.HACKER_NEWS, enabled=True)
    poll_feeds(timestamp=0)
    poll_hacker_news(timestamp=0)
    feeds, front = lines()
    # One line for the run however many feeds it checked, each failing feed by its name.
    assert feeds[:3] == ("RSS", "2 feeds", 0)
    assert feeds[3].startswith("The Slow Server: ") and "; Wire Notes: " in feeds[3]
    assert front[:3] == ("HN", "Front page", 0) and front[3] != ""


def test_a_page_saved_is_a_line_whether_kept_or_refused(owner_client: Client, web: Any) -> None:
    web(page())
    assert post(owner_client, "pages", {"url": "lowtech.example/notebook"}).status_code == 201
    web(page(b"<html><body><p>Too short.</p></body></html>"))
    # The address is logged whole, as the one kept is, however it was typed.
    refused = post(owner_client, "pages", {"url": "thin.example/"})
    assert refused.status_code == 422
    assert lines() == [
        ("WEB", "https://lowtech.example/notebook", 1, ""),
        ("WEB", "https://thin.example/", 0, refused.json()["detail"]),
    ]
    assert PAGE  # the page kept above is the one test_pages reads


def test_the_log_lists_runs_and_calls_to_a_model_newest_first(owner_client: Client) -> None:
    now = timezone.now()

    def at(minutes: int) -> Any:
        return now - timedelta(minutes=minutes)

    Activity.objects.create(source="RSS", what="12 feeds", found=2, at=at(30))
    Activity.objects.create(source="X", what="travel", found=3, at=at(20))
    Activity.objects.create(source="HN", what="Front page", problem="No answer.", at=at(10))
    # Older than thirty days: no longer part of the log.
    Activity.objects.create(source="RSS", what="12 feeds", at=now - timedelta(days=31))
    Usage.objects.create(
        feature="ask", provider="openai", model="m-1", tokens_in=900, tokens_out=120,
        cost=Decimal("0.0042"), at=at(15),
    )  # fmt: skip
    Usage.objects.create(
        feature="watch", provider="openai", model="m-2", tokens_in=50, tokens_out=5, at=at(5)
    )

    def told(show: str = "all") -> list[tuple[str, str]]:
        return [
            (line["source"], line["what"])
            for line in owner_client.get(f"/api/activity?show={show}").json()
        ]

    assert told() == [
        ("AI", "Watch matching · m-2"),
        ("HN", "Front page"),
        ("AI", "Ask · m-1"),
        ("X", "travel"),
        ("RSS", "12 feeds"),
    ]
    assert told("problems") == [("HN", "Front page")]
    assert told("x") == [("X", "travel")]
    assert told("ai") == [("AI", "Watch matching · m-2"), ("AI", "Ask · m-1")]

    newest, _, asked, searched, _ = owner_client.get("/api/activity").json()
    # A call says its tokens, and its cost if its model had a price; one without says none.
    assert (asked["tokens_in"], asked["tokens_out"], asked["cost"]) == (900, 120, 0.0042)
    assert (newest["tokens_in"], newest["cost"]) == (50, None)
    # A search of X says how many posts X returned, which is what it charged for.
    assert (searched["found"], searched["tokens_in"]) == (3, None)

    # The daily trim removes the line that is past thirty days, and no other.
    trim_activity(timestamp=0)
    assert Activity.objects.count() == 3


def test_the_log_needs_an_open_session(client: Client, db: None) -> None:
    assert client.get("/api/activity").status_code == 401


def test_older_lines_come_when_more_are_asked_for(owner_client: Client) -> None:
    Activity.objects.bulk_create(Activity(source="RSS", what=str(n)) for n in range(302))
    assert len(owner_client.get("/api/activity").json()) == 300
    assert len(owner_client.get("/api/activity?limit=600").json()) == 302


def test_the_counts_say_what_is_fresh_and_which_sources_have_a_problem(
    owner_client: Client,
) -> None:
    now = timezone.now()
    for hours, source in ((1, "RSS"), (2, "RSS"), (3, "HN"), (30, "HN")):
        Item.objects.create(
            source=source, guid=str(hours), published_at=now - timedelta(hours=hours)
        )
    activity.note("RSS", "2 feeds", problem="Wire Notes: 404")
    activity.note("HN", "Front page", problem="It did not answer.")
    # Put right since; and a page that was refused is no source's trouble.
    activity.note("HN", "Front page", found=1)
    activity.note("WEB", "https://thin.example", problem="Too little text.")
    counts = owner_client.get("/api/counts").json()
    assert (counts["fresh"]["RSS"], counts["fresh"]["HN"], counts["fresh"]["YT"]) == (2, 1, 0)
    assert counts["problems"] == 1


def test_a_source_is_checked_now_once_in_five_minutes(owner_client: Client) -> None:
    assert owner_client.get("/api/sources/checks").json() == {"checking": []}
    told = post(owner_client, "sources/HN/check")
    assert (told.status_code, told.json()) == (200, {"checking": ["HN"]})
    # Nothing is fetched in the request: the worker has a job to do.
    assert lines() == []
    again = post(owner_client, "sources/HN/check")
    assert (again.status_code, "in 5 min" in again.json()["detail"]) == (429, True)
    # Each source has its own five minutes; one already waiting its turn is not queued twice.
    assert post(owner_client, "sources/RSS/check").json()["checking"] == ["HN", "RSS"]
    Connection.objects.update(asked_at=timezone.now() - timedelta(minutes=5))
    assert post(owner_client, "sources/HN/check").status_code == 200
    # Checking switches nothing on, and X, which charges for each search, cannot be.
    assert not Connection.objects.filter(enabled=True).exists()
    assert post(owner_client, "sources/X/check").status_code == 422
