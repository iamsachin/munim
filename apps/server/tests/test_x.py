import json
from datetime import UTC, datetime
from typing import Any

import httpx
import pytest
from django.test import Client
from django.utils import timezone

from reader import ask, x
from reader.models import Ask, Connection, Item, Match, Watch

TOKEN = "AAAA" + "b" * 40 + "WXYZ"  # made up, built from parts
# Two posts, as X's search returns them: who wrote each is told beside them.
FOUND = {
    "data": [
        {
            "id": "1990000000000000000",
            "text": "Sync protocols should be boring.\nA thread.",
            "author_id": "7",
        },
        {"id": "1990000000000000001", "text": "x" * 200, "author_id": "8"},
    ],
    "includes": {"users": [{"id": "7", "username": "lena_builds", "name": "Lena"}]},
    "meta": {"result_count": 2},
}


@pytest.fixture
def asked(web: Any) -> list[httpx.Request]:
    """Stands in for X: notes every request and answers with the two posts."""
    seen: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(200, json=FOUND)

    web(handler)
    return seen


def save_token(client: Client) -> Any:
    return client.put("/api/sources/x", {"token": f"  {TOKEN} "}, "application/json")


def watch(client: Client, name: str, kind: str = "keyword", on_x: bool = True) -> int:
    made = client.post("/api/watches", {"name": name, "kind": kind}, "application/json").json()
    number = int(made["watches"][-1]["id"])
    if on_x:
        switched = client.patch(f"/api/watches/{number}", {"on_x": True}, "application/json")
        assert switched.status_code == 200
    return number


def test_the_token_is_kept_sealed_and_only_its_last_characters_are_told(
    owner_client: Client, asked: list[httpx.Request]
) -> None:
    none = {"connected": False, "tail": "", "synced_at": None, "problem": ""}
    assert owner_client.get("/api/sources/x").json() == none
    saved = save_token(owner_client)
    assert saved.json() == {"connected": True, "tail": "WXYZ", "synced_at": None, "problem": ""}
    kept = Connection.objects.get(source="X")
    assert TOKEN not in kept.sealed and TOKEN not in saved.content.decode()
    # Saving it asks X nothing: X charges for what it returns.
    assert asked == []
    # Forgotten, it is gone, and nothing more is asked.
    watch(owner_client, "sync protocols")
    assert owner_client.delete("/api/sources/x").json() == none
    x.look_all()
    assert asked == []


def test_a_watch_switched_on_for_x_is_searched_once_a_day_and_its_posts_become_matches(
    owner_client: Client, asked: list[httpx.Request]
) -> None:
    save_token(owner_client)
    number = watch(owner_client, 'sync "protocols"')
    watch(owner_client, "not on x", on_x=False)
    x.look_all()

    # One request, for the watch that is on for X: its words together, the best ten of the
    # past day, with the token the owner gave.
    (request,) = asked
    assert request.headers["Authorization"] == f"Bearer {TOKEN}"
    assert request.url.host == "api.x.com"
    params = dict(request.url.params)
    # Only posts worth paying for: liked by fifty, in English, not a reply or an advertisement.
    assert params["query"] == (
        '"sync protocols" -is:retweet -is:reply -is:nullcast min_likes:50 lang:en'
    )
    assert (params["max_results"], params["sort_order"]) == ("10", "relevancy")
    # Who wrote each, and its pictures, beside the posts; never another post.
    assert params["expansions"] == "author_id,attachments.media_keys"
    assert params["tweet.fields"] == "entities,note_tweet,attachments,public_metrics"
    since = datetime.strptime(params["start_time"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=UTC)
    assert 86_300 < (timezone.now() - since).total_seconds() < 86_500

    first, second = Item.objects.filter(source="X").order_by("guid")
    assert (first.title, first.origin) == ("Sync protocols should be boring.", "@lena_builds")
    assert first.url == "https://x.com/lena_builds/status/1990000000000000000"
    assert first.body == "Sync protocols should be boring.\nA thread."
    # The first line is the title, so the text goes on after it and is not read twice.
    assert first.blocks == [{"type": "paragraph", "spans": [{"text": "A thread."}]}]
    # When it was made is read from its number.
    assert first.published_at == x.made_at("1990000000000000000")
    assert 2025 <= first.published_at.year <= 2027
    # A long post is cut for its title; one whose writer X did not name still has an address.
    assert (len(second.title), second.title[-1], second.origin) == (141, "…", "X")
    assert second.url == "https://x.com/i/web/status/1990000000000000001"

    told = owner_client.get("/api/watches").json()
    assert (told["watches"][0]["on_x"], told["watches"][1]["on_x"]) == (True, False)
    assert {m["source"] for m in told["matches"]} == {"X"}
    assert Match.objects.filter(watch_id=number, judged=False).count() == 2
    assert owner_client.get("/api/sources/x").json()["synced_at"] is not None
    # The search is a line of the activity log, with how many posts X returned: what it charged for.
    (line,) = owner_client.get("/api/activity?show=x").json()
    assert (line["what"], line["found"], line["problem"]) == ('sync "protocols"', 2, "")

    # Not again that day, however often the hourly run comes round. The day after, once more,
    # and a post already held is not made twice.
    x.look_all()
    assert len(asked) == 1
    Watch.objects.filter(pk=number).update(x_looked_at=timezone.now() - x.EVERY)
    x.look_all()
    assert (len(asked), Item.objects.filter(source="X").count()) == (2, 2)
    # Off, or off for X, it is not searched.
    Watch.objects.filter(pk=number).update(x_looked_at=None, on=False)
    x.look_all()
    owner_client.patch(f"/api/watches/{number}", {"on": True, "on_x": False}, "application/json")
    x.look_all()
    assert len(asked) == 2


def test_a_post_is_kept_with_its_links_its_pictures_and_how_many_replied(
    owner_client: Client, web: Any
) -> None:
    long = "Trust &amp; travel: a long post. " + "More of it. " * 30
    found = {
        "data": [
            {
                "id": "1990000000000000002",
                "text": "Tours &amp; trains &lt;3 https://t.co/aaa111\n\nThe route https://t.co/bbb222",
                "author_id": "7",
                "entities": {
                    "urls": [
                        {"url": "https://t.co/aaa111", "expanded_url": "https://rail.example/map"},
                        {"url": "https://t.co/bbb222", "media_key": "3_1", "expanded_url": "x"},
                    ]
                },
                "attachments": {"media_keys": ["3_1", "7_2", "gone"]},
                "public_metrics": {"reply_count": 12, "like_count": 340, "retweet_count": 5},
            },
            {
                "id": "1990000000000000003",
                "text": "Trust &amp; travel: a long post. More of it… https://t.co/ccc333",
                "note_tweet": {"text": long},
                "public_metrics": {"reply_count": 0, "like_count": 1},
            },
            {"id": "1990000000000000004", "text": "https://t.co/ddd444"},
        ],
        "includes": {
            "users": [{"id": "7", "username": "lena_builds"}],
            "media": [
                {"media_key": "3_1", "type": "photo", "url": "https://pbs.example/a.jpg"},
                {
                    "media_key": "7_2",
                    "type": "video",
                    "preview_image_url": "https://pbs.example/still.jpg",
                },
            ],
        },
    }
    web(lambda request: httpx.Response(200, json=found))
    save_token(owner_client)
    watch(owner_client, "travel")
    x.look_all()

    post, noted, bare = Item.objects.filter(source="X").order_by("guid")
    # X writes &, < and > as HTML does: they are read back. The first line is the title.
    assert post.title == "Tours & trains <3 https://rail.example/map"
    # Each short address is the address it stands for, shown as any bare address is; the one
    # that stood for the post's own picture is gone, and the picture is there. A video is its
    # still. The first line is not said twice.
    assert post.blocks == [
        {"type": "paragraph", "spans": [{"text": "The route"}]},
        {"type": "image", "src": "https://pbs.example/a.jpg", "alt": ""},
        {"type": "image", "src": "https://pbs.example/still.jpg", "alt": "A video's still"},
    ]
    assert post.body == "Tours & trains <3 https://rail.example/map\n\nThe route"
    # How many replied and liked is told; the replies themselves are not fetched.
    assert (post.replies, post.sub, post.media, post.comments) == (12, "340 likes", "Image", [])
    row = next(
        row for row in owner_client.get("/api/items?source=X").json() if row["id"] == post.pk
    )
    assert (row["replies"], row["thumb"]) == (12, f"/api/items/{post.pk}/images/0?size=small")

    # A long post is kept whole, not as X cuts it. Its title is cut, so its text starts from
    # the beginning.
    assert noted.body == long.replace("&amp;", "&").strip()
    assert noted.title.endswith("…") and noted.blocks[0]["spans"][0]["text"].startswith("Trust & ")
    assert (noted.sub, noted.media) == ("1 like", "")
    # A post that is only an address X did not explain keeps it, as a link.
    assert (bare.title, bare.blocks) == ("https://t.co/ddd444", [])


def test_a_person_is_asked_for_by_account_and_a_topic_is_never_looked_for_on_x(
    owner_client: Client, asked: list[httpx.Request]
) -> None:
    save_token(owner_client)
    watch(owner_client, "@lena_builds", "person")
    watch(owner_client, "not an account!", "person")
    topic = watch(owner_client, "local-first", "topic", on_x=False)
    refused = owner_client.patch(f"/api/watches/{topic}", {"on_x": True}, "application/json")
    assert refused.status_code == 422
    x.look_all()
    # Only the one that is an account name is asked for; the other says why not.
    assert [dict(r.url.params)["query"] for r in asked] == ["from:lena_builds -is:retweet"]
    assert "is not an X account name" in owner_client.get("/api/sources/x").json()["problem"]


@pytest.mark.parametrize(
    ("status", "problem"),
    [
        (401, x.REJECTED),
        (402, "X answered 402, so nothing was fetched."),
        # X will not take the search as written: said as that, not as a token or credits fault.
        (400, "X would not take the search for “sync”, so nothing was fetched."),
        (200, x.UNREADABLE),
    ],
)
def test_when_x_gives_nothing_the_connection_says_why_and_the_watch_is_tried_again(
    owner_client: Client, web: Any, status: int, problem: str
) -> None:
    calls = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request)
        return httpx.Response(status, content=json.dumps({"data": "no"}).encode())

    web(handler)
    save_token(owner_client)
    watch(owner_client, "sync")
    x.look_all()
    told = owner_client.get("/api/sources/x").json()
    assert told["problem"].startswith(problem)
    # The log says the same of that search, and that nothing was returned.
    (line,) = owner_client.get("/api/activity?show=problems").json()
    assert (line["source"], line["found"]) == ("X", 0) and line["problem"].startswith(problem)
    # Neither the token nor anything of it is in what the owner is told.
    assert TOKEN not in json.dumps(told)
    assert Item.objects.filter(source="X").count() == 0
    # It was not looked for, so the next hour tries again: asking costs nothing.
    x.look_all()
    assert len(calls) == 2


def test_a_post_from_x_goes_to_a_model_only_when_the_owner_asks_about_it(
    owner_client: Client, asked: list[httpx.Request]
) -> None:
    save_token(owner_client)
    watch(owner_client, "sync protocols")
    x.look_all()
    # A question across everything is answered without X's posts, whatever its words.
    question = Ask.objects.create(question="What about sync protocols?", scope="everything")
    assert ask.chosen(question) == []
    # Asked about one post, that post is what is sent, and nothing else.
    post = Item.objects.filter(source="X").first()
    about = Ask.objects.create(question="Summarize", scope="item", item=post)
    assert ask.chosen(about) == [post]


def test_x_needs_an_open_session(client: Client, db: None) -> None:
    assert client.get("/api/sources/x").status_code == 401
