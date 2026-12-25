from datetime import datetime, timedelta
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone

from reader import stories
from reader.models import Feed, Item, Mute

PAGE = "https://pg.example/news/19"


@pytest.fixture
def now(owner_client: Client) -> datetime:
    stories._linked.cache_clear()
    return timezone.now()


def make(now: datetime, source: str, title: str, hours: float, **more: Any) -> Item:
    at = now - timedelta(hours=hours)
    leads = more.pop("leads_to", None)
    item = Item.objects.create(
        **{"guid": f"{title}{hours}", "source": source, "title": title, "published_at": at, **more},
        added_at=at,
    )
    if leads:
        Item.objects.filter(pk=item.pk).update(leads_to=leads)
    return item


def feed(name: str) -> Feed:
    return Feed.objects.create(url=f"https://{name}.example/feed", title=name)


def letter(now: datetime, href: str, hours: float = 2) -> Item:
    text = [{"text": "the release", "marks": [], "href": href}]
    return make(
        now,
        "NL",
        "Database Letter 88",
        hours,
        origin="DB Letter",
        blocks=[{"type": "paragraph", "spans": text}],
    )


def stream(client: Client, **params: Any) -> dict[int, list[int]]:
    rows = client.get("/api/items", params).json()
    return {row["id"]: [one["id"] for one in row["also"] or []] for row in rows}


@pytest.mark.parametrize(
    ("one", "other", "same"),
    [
        (PAGE, "http://www.pg.example/news/19/?utm_source=rss&utm_medium=x#top", True),
        ("https://a.example/?id=1", "https://a.example?id=1", True),
        ("https://a.example/?id=1", "https://a.example/?id=2", False),
        (PAGE, "https://pg.example/news/18", False),
    ],
)
def test_two_links_to_one_page_are_one_address(one: str, other: str, same: bool) -> None:
    assert (stories.address(one) == stories.address(other)) is same


def test_a_front_page_and_a_broken_address_are_about_no_story() -> None:
    assert stories.address("https://www.a.example/") == ""
    assert stories.address("http://[broken") == "" and stories.address("") == ""


@pytest.mark.parametrize(
    "link",
    [
        "https://t.example/CL0/https:%2F%2Fpg.example%2Fnews%2F19%3Futm_source=tldr/1/0100/abc=9",
        "https://t.example/click?u=https%3A%2F%2Fpg.example%2Fnews%2F19&id=4",
        PAGE,
    ],
)
def test_a_counting_link_says_where_it_leads(link: str) -> None:
    assert stories.address(stories.inside(link)) == stories.address(PAGE)


def test_a_story_takes_one_row_led_by_the_most_replies(owner_client: Client, now: datetime) -> None:
    planet = make(now, "RSS", "What is new in 19", 5, feed=feed("planet"), url=PAGE + "/")
    post = make(now, "HN", "Postgres 19 is out", 4, leads_to=PAGE, replies=684)
    links = make(
        now, "RSS", "postgres 19  is out", 3, feed=feed("links"), url="https://b.example/9"
    )
    other = make(now, "RSS", "Postgres 19 is nearly out", 2, feed=feed("near"))
    email = letter(now, f"https://t.example/CL0/{PAGE.replace('/', '%2F')}/1/x", 1)

    # The email keeps its own row, and says it mentioned the story.
    assert stream(owner_client) == {
        email.pk: [],
        other.pk: [],
        post.pk: [planet.pk, links.pk, email.pk],
    }
    # One source, one feed, a search and the saved show everything they have.
    assert set(stream(owner_client, source="RSS")) == {planet.pk, links.pk, other.pk}
    assert set(stream(owner_client, q="postgres")) == {post.pk, links.pk, other.pk}
    # Whichever is open says where else its story is.
    opened = owner_client.get(f"/api/items/{links.pk}").json()["also"]
    assert [one["id"] for one in opened] == [planet.pk, post.pk, email.pk]
    assert opened[0]["origin"] == "planet" and opened[1]["source"] == "HN"
    assert owner_client.get(f"/api/items/{email.pk}").json()["also"] == []


def test_the_first_to_arrive_leads_when_none_has_replies(
    owner_client: Client, now: datetime
) -> None:
    first = make(now, "RSS", "Same", 5, feed=feed("a"))
    second = make(now, "RSS", "Same", 3, feed=feed("b"))
    assert stream(owner_client) == {first.pk: [second.pk]}


def test_what_is_apart_in_time_or_from_one_place_stays_apart(
    owner_client: Client, now: datetime
) -> None:
    one = feed("daily")
    make(now, "RSS", "Picture of the day", 30, feed=one)
    make(now, "RSS", "Picture of the day", 6, feed=one)
    make(now, "RSS", "Picture of the day", 24 * 5, feed=feed("other"))
    # Two discussions of one page are two discussions.
    make(now, "HN", "A", 1, leads_to=PAGE, replies=3)
    make(now, "HN", "B", 2, leads_to=PAGE, replies=2)
    # Nor does a site's front page make a story of everything that leads to it.
    make(now, "RSS", "C", 3, feed=feed("c"), url="https://pg.example/")
    make(now, "RSS", "D", 4, feed=feed("d"), url="https://pg.example")
    shown = stream(owner_client)
    assert len(shown) == 7 and not any(shown.values())


def test_a_story_is_read_once_and_saved_once(owner_client: Client, now: datetime) -> None:
    post = make(now, "HN", "Same", 4, replies=9)
    copy = make(now, "RSS", "Same", 3, feed=feed("a"))
    email = letter(now, PAGE)
    owner_client.patch(f"/api/items/{post.pk}", {"read": True, "saved": True}, "application/json")
    for one in (post, copy, email):
        one.refresh_from_db()
    assert post.read_at and copy.read_at and email.read_at is None
    assert post.saved_at and copy.saved_at is None
    # One more place that carries it later does not bring it back.
    late = make(now, "RSS", "Same", 1, feed=feed("b"))
    assert set(stream(owner_client, show="unread")) == {email.pk}
    assert stream(owner_client)[post.pk] == [copy.pk, late.pk]


def test_marking_rows_reads_their_copies_and_taking_it_back_names_them(
    owner_client: Client, now: datetime
) -> None:
    post = make(now, "HN", "Same", 4, replies=9)
    copy = make(now, "RSS", "Same", 3, feed=feed("a"))

    def mark(ids: list[int], read: bool) -> list[int]:
        body = {"ids": ids, "read": read}
        return sorted(owner_client.post("/api/items/read", body, "application/json").json()["ids"])

    assert mark([post.pk], True) == [post.pk, copy.pk]
    assert mark([post.pk], False) == [post.pk]


def test_a_muted_copy_is_not_counted(owner_client: Client, now: datetime) -> None:
    post = make(now, "HN", "Same", 4, replies=9)
    make(now, "RSS", "Same", 3, feed=feed("a"), url="https://loud.example/1")
    Mute.objects.create(kind="site", name="loud.example")
    assert stream(owner_client) == {post.pk: []}


def test_folding_leaves_a_list_as_long_as_was_asked_for(
    owner_client: Client, now: datetime
) -> None:
    a, b = feed("a"), feed("b")
    for n in range(4):
        make(now, "RSS", f"Story {n}", n + 1, feed=a)
        make(now, "RSS", f"Story {n}", n + 1.5, feed=b)
    shown = stream(owner_client, limit=3)
    assert len(shown) == 3 and all(len(others) == 1 for others in shown.values())
