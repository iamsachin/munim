from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from django.db import connection
from django.test import Client
from django.test.utils import CaptureQueriesContext
from django.utils import timezone

from reader import blocks
from reader.blocks import from_text
from reader.models import Feed, Item

from .conftest import post

BASE = datetime(2026, 11, 14, 12, 0, tzinfo=UTC)


@pytest.fixture
def stream(owner_client: Client) -> Client:
    """Two feeds with three items, the newest first: Sync, Encryption, Reading."""
    wire = Feed.objects.create(url="https://wire.example/feed", title="Wire Notes")
    crypto = Feed.objects.create(url="https://crypto.example/feed", title="Plain Crypto")

    def item(feed: Feed, title: str, hours_ago: int, body: str = "Some text.") -> None:
        Item.objects.create(
            feed=feed,
            guid=title,
            title=title,
            body=body,
            blocks=from_text(body),
            url=f"https://example.com/{title.split()[0].lower()}",
            published_at=BASE - timedelta(hours=hours_ago),
        )

    item(wire, "Sync protocols, the boring kind", 1, "First paragraph.\n\nSecond paragraph.")
    item(crypto, "Encryption for small apps", 2)
    item(wire, "Reading in the evening", 3)
    return owner_client


def titles(client: Client, query: str = "") -> list[str]:
    return [i["title"].split()[0] for i in client.get(f"/api/items{query}").json()]


def the(client: Client, word: str) -> dict[str, Any]:
    return next(i for i in client.get("/api/items").json() if i["title"].startswith(word))


def change(client: Client, item: dict[str, Any], **body: bool | float) -> dict[str, Any]:
    response = client.patch(f"/api/items/{item['id']}", body, "application/json")
    assert response.status_code == 200
    return dict(response.json())


def test_the_stream_lists_items_newest_first(stream: Client) -> None:
    assert titles(stream) == ["Sync", "Encryption", "Reading"]
    first = stream.get("/api/items").json()[0]
    assert first == {
        "id": first["id"],
        "source": "RSS",
        "title": "Sync protocols, the boring kind",
        "origin": "Wire Notes",
        "sub": "",
        # What is read says how it begins, for the line under its title.
        "opening": "First paragraph. Second paragraph.",
        "replies": 0,
        "published_at": "2026-11-14T11:00:00Z",
        "words": first["words"],
        "minutes": 1,
        "progress": 0.0,
        "reached_at": None,
        "match": None,
        "unread": True,
        "saved_at": None,
        "later_at": None,
        "media": None,
        "thumb": None,
        "picture": None,
        "tags": [],
        "icon": first["icon"],
        "by": "",
        "site": "example.com",
        "also": [],
        "verdict": "",
    }
    assert first["icon"].startswith("/api/feeds/")
    # A post has its replies to say, and a video its still: neither has the line.
    Item.objects.create(
        source="HN", guid="hn-9", title="Ask HN", body="A long question.", published_at=BASE
    )
    assert stream.get("/api/items?source=HN").json()[0]["opening"] == ""


def test_an_opened_item_has_its_text_and_address(stream: Client) -> None:
    opened = stream.get(f"/api/items/{the(stream, 'Sync')['id']}").json()
    assert opened["blocks"] == [
        {
            "type": "paragraph",
            "spans": [{"text": "First paragraph.", "marks": [], "href": None, "to": None}],
        },
        {
            "type": "paragraph",
            "spans": [{"text": "Second paragraph.", "marks": [], "href": None, "to": None}],
        },
    ]
    assert opened["url"] == "https://example.com/sync"
    assert opened["comments"] == []
    assert stream.get("/api/items/999999").status_code == 404


def test_search_looks_inside_the_text_and_understands_word_forms(stream: Client) -> None:
    # "Sync" has the text "First paragraph. Second paragraph."; nothing else says "paragraph".
    assert titles(stream, "?q=paragraph") == ["Sync"]
    assert titles(stream, "?q=paragraphs") == ["Sync"]
    assert titles(stream, "?q=protocol") == ["Sync"]
    assert titles(stream, "?q=reads") == ["Reading"]
    assert titles(stream, "?q=nothing-says-this") == []


def test_words_typed_together_are_looked_for_together_first(stream: Client) -> None:
    feed = Feed.objects.first()

    def article(title: str, body: str) -> None:
        Item.objects.create(feed=feed, guid=title, title=title, body=body, published_at=BASE)

    article("Pipelines", "A note on the movement of data between systems.")
    article("Warehouses", "Data is kept here. There is little movement.")
    article("Queues", "Data arrives; its movement is tracked.")

    # Three articles have both words. One says them together, and that is the one meant.
    assert titles(stream, "?q=movement of data") == ["Pipelines"]
    assert titles(stream, "?q=movements of data") == ["Pipelines"]
    assert titles(stream, "?q=movement of da") == ["Pipelines"]
    # No article says these together, so the ones with all of them are shown.
    assert sorted(titles(stream, "?q=data movement")) == ["Pipelines", "Queues", "Warehouses"]
    assert sorted(titles(stream, "?q=tracked data")) == ["Queues"]
    # A feed is still found by its name, even when an article's text has the word too.
    article("Radio", "A wireless set, repaired.")
    assert titles(stream, "?q=wire") == ["Radio", "Sync", "Reading"]


def test_an_item_opened_from_a_search_says_which_of_its_words_matched(stream: Client) -> None:
    item = Item.objects.create(
        feed=Feed.objects.first(),
        guid="pipelines",
        title="Pipelines",
        body="The movements of data between systems. Databases move too.",
        published_at=BASE,
    )

    def found(typed: str) -> Any:
        return stream.get(f"/api/items/{item.pk}", {"q": typed}).json()["found"]

    # One list per word searched for, in order: the forms it takes in this article. The last
    # word may be unfinished, so it also stands for words it starts.
    assert found("movement of data") == [["movements"], ["of"], ["data", "databases"]]
    assert found("movement of da") == [["movements"], ["of"], ["data", "databases"]]
    assert found("PIPELINE") == [["pipelines"]]
    # A written query means what it says: whole words, and nothing for what is excluded.
    assert found('"movement of data"') == [["movements"], ["of"], ["data"]]
    assert found("data -systems") == [["data"]]
    assert found("systems or nothing") == [["systems"], []]
    # No search, no words.
    assert found("") == []
    assert found("(((") == []
    assert stream.get(f"/api/items/{item.pk}").json()["found"] == []


def test_search_finds_what_was_said_in_reply_and_follows_the_replies(stream: Client) -> None:
    def reply(text: str) -> dict[str, object]:
        blocks = [{"type": "paragraph", "spans": [{"text": text}]}]
        return {"who": "pfk", "at": timezone.now().isoformat(), "depth": 0, "blocks": blocks}

    story = Item.objects.create(
        source="HN",
        guid="hn-1",
        title="Show HN: an offline archive",
        comments=[reply("Keep a ledger of every export.")],
        published_at=timezone.now(),
    )

    def found(q: str) -> list[str]:
        return [item["title"] for item in stream.get(f"/api/items?q={q}").json()]

    # A word only a reply has finds the story, in any form; the story's own words still do.
    assert found("ledgers") == ["Show HN: an offline archive"]
    assert found("archive") == ["Show HN: an offline archive"]
    # Opened from that search, the item says which of its words matched, replies included.
    opened = stream.get(f"/api/items/{story.pk}?q=ledgers+exports").json()
    assert opened["found"] == [["ledger"], ["export"]]
    # When the discussion changes, so does what is found: nothing has to remember to.
    story.comments = [reply("Tomatoes want sun.")]
    story.save()
    assert found("ledger") == []
    assert found("tomato") == ["Show HN: an offline archive"]


def test_search_takes_phrases_alternatives_and_exclusions(stream: Client) -> None:
    assert titles(stream, '?q="second paragraph"') == ["Sync"]
    assert titles(stream, '?q="second first"') == []
    assert titles(stream, "?q=encryption or evening") == ["Encryption", "Reading"]
    assert titles(stream, "?q=text -encryption") == ["Reading"]


def test_the_start_of_a_word_finds_it_while_typing_but_its_middle_does_not(
    stream: Client,
) -> None:
    for typed in ("en", "encr", "encrypti", "encryption"):
        assert titles(stream, f"?q={typed}") == ["Encryption"], typed
    assert titles(stream, "?q=eveni") == ["Reading"]
    # In the text too: "para" is the start of "paragraph".
    assert titles(stream, "?q=second para") == ["Sync"]
    # Not the middle or the end of a word, in a title, a text or a feed's name.
    assert titles(stream, "?q=ncrypt") == []
    assert titles(stream, "?q=ading") == []
    assert titles(stream, "?q=ire") == []
    assert titles(stream, "?q=graph") == []
    # Every word must be there, not any one of them.
    assert titles(stream, "?q=encryption evening") == []


@pytest.mark.parametrize("typed", ['"unclosed', "a & | ! b", "(((", "-", ":*", "'", "%", "\\"])
def test_anything_typed_into_search_is_safe(stream: Client, typed: str) -> None:
    response = stream.get("/api/items", {"q": typed})
    assert response.status_code == 200


def test_an_enormous_article_is_stored_and_its_start_is_searchable(stream: Client) -> None:
    feed = Feed.objects.first()
    words = " ".join(f"w{n}" for n in range(200_000))
    Item.objects.create(
        feed=feed,
        guid="huge",
        title="Enormous",
        body=f"needle {words} haystackend",
        published_at=BASE,
    )
    assert titles(stream, "?q=needle") == ["Enormous"]
    assert titles(stream, "?q=haystackend") == []


def test_a_search_says_where_it_matched_when_the_title_does_not(stream: Client) -> None:
    long = (
        "Filler words come before it. " * 6
        + "The archive keeps its index on disk. "
        + "And more after. " * 8
    )
    Item.objects.create(
        guid="in-text", title="A plain title", body=long, published_at=timezone.now()
    )
    said = Item.objects.create(guid="in-reply", title="Another title", published_at=timezone.now())
    said.comments = [
        {
            "who": "ana",
            "meta": "1h",
            "depth": 0,
            "blocks": blocks.from_html("<p>Only the indexes matter.</p>"),
        }
    ]
    said.save()
    Item.objects.create(guid="in-title", title="An index of things", published_at=timezone.now())

    found = {row["title"]: row["match"] for row in stream.get("/api/items?q=index").json()}
    # In the text: some words each side, cut at whole words, with the match's place in them.
    match = found["A plain title"]
    assert match["reply"] is False and match["text"].startswith("…") and match["text"].endswith("…")
    assert match["text"][match["start"] : match["end"]] == "index"
    assert "keeps its index on disk" in match["text"] and len(match["text"]) < 180
    # In a reply, and a word of another form is still the match.
    match = found["Another title"]
    assert match["reply"] is True
    assert match["text"][match["start"] : match["end"]] == "indexes"
    # A match in the title is already in view; and with no search there is nothing to say.
    assert found["An index of things"] is None
    assert all(row["match"] is None for row in stream.get("/api/items").json())


def test_a_list_says_no_more_than_was_asked_for_and_the_started_come_nearest_done_first(
    stream: Client,
) -> None:
    for n in range(5):
        Item.objects.create(guid=f"more-{n}", title=f"More {n}", published_at=timezone.now())
    everything = stream.get("/api/items").json()
    assert len(stream.get("/api/items?limit=3").json()) == 3
    assert [row["id"] for row in stream.get("/api/items?limit=3").json()] == [
        row["id"] for row in everything[:3]
    ]
    # Never fewer than one, nor more than the most a list holds.
    assert len(stream.get("/api/items?limit=0").json()) == 1
    assert len(stream.get("/api/items?limit=99999").json()) == len(everything)

    # Begun and not finished, the nearest to its end first; what is untouched or done is left out.
    for guid, progress in (("more-0", 0.4), ("more-1", 0.9), ("more-2", 0.0), ("more-3", 1.0)):
        Item.objects.filter(guid=guid).update(progress=progress)
    assert [row["title"] for row in stream.get("/api/items?show=started").json()] == [
        "More 1",
        "More 0",
    ]


def test_items_narrow_by_source_feed_and_search(stream: Client) -> None:
    wire = Feed.objects.get(title="Wire Notes").pk
    assert titles(stream, f"?feed={wire}") == ["Sync", "Reading"]
    assert titles(stream, "?source=RSS") == ["Sync", "Encryption", "Reading"]
    assert titles(stream, "?source=HN") == []
    # Search looks at the title and at where the item came from, ignoring case.
    assert titles(stream, "?q=ENCRYPT") == ["Encryption"]
    assert titles(stream, "?q=wire") == ["Sync", "Reading"]
    assert titles(stream, "?q=%20%20") == ["Sync", "Encryption", "Reading"]
    assert titles(stream, f"?q=evening&feed={wire}") == ["Reading"]
    assert stream.get("/api/items?source=nope").status_code == 422
    assert stream.get("/api/items?show=everything").status_code == 422


def test_reading_saving_and_queueing_are_separate_and_reversible(stream: Client) -> None:
    sync = the(stream, "Sync")
    assert change(stream, sync, read=True)["unread"] is False
    assert titles(stream, "?show=unread") == ["Encryption", "Reading"]

    saved = change(stream, sync, saved=True)
    assert saved["saved_at"] is not None and saved["later_at"] is None and saved["unread"] is False
    assert titles(stream, "?show=saved") == ["Sync"]

    assert change(stream, sync, later=True)["later_at"] is not None
    assert titles(stream, "?show=later") == ["Sync"]

    undone = change(stream, sync, read=False, saved=False, later=False)
    assert (undone["unread"], undone["saved_at"], undone["later_at"]) == (True, None, None)
    assert titles(stream, "?show=saved") == []


def test_how_far_the_owner_has_read_is_kept_and_its_length_is_told(stream: Client) -> None:
    sync = the(stream, "Sync")
    # Its length is its words, and the minutes they take: the same words are counted for both.
    words = len(Item.objects.get(pk=sync["id"]).body.split())
    assert (sync["words"], sync["progress"]) == (words, 0.0) and words > 0
    assert change(stream, sync, progress=0.64)["progress"] == 0.64
    # Kept beside the other marks, which it does not touch; and it is what a list says too.
    assert change(stream, sync, saved=True)["progress"] == 0.64
    assert the(stream, "Sync")["progress"] == 0.64
    assert stream.get(f"/api/items/{sync['id']}").json()["progress"] == 0.64
    # It is a part of the way down: nothing below the top or past the end.
    for wrong in (-0.1, 1.5, "half"):
        refused = stream.patch(f"/api/items/{sync['id']}", {"progress": wrong}, "application/json")
        assert refused.status_code == 422
    assert the(stream, "Sync")["progress"] == 0.64


def test_saving_again_keeps_the_time_it_was_first_saved(stream: Client) -> None:
    sync = the(stream, "Sync")
    first = change(stream, sync, saved=True)["saved_at"]
    Item.objects.filter(pk=sync["id"]).update(saved_at=timezone.now() - timedelta(days=2))
    kept = change(stream, sync, saved=True)["saved_at"]
    assert kept != first
    assert datetime.fromisoformat(kept) < timezone.now() - timedelta(days=1)


def test_saved_and_queued_lists_are_ordered_by_when_that_was_done(stream: Client) -> None:
    for word in ("Reading", "Sync", "Encryption"):
        change(stream, the(stream, word), saved=True, later=True)
    assert titles(stream, "?show=saved") == ["Encryption", "Sync", "Reading"]
    assert titles(stream, "?show=later") == ["Encryption", "Sync", "Reading"]


def test_counts_cover_every_source_and_follow_changes(stream: Client) -> None:
    empty = {"X": 0, "HN": 0, "YT": 0, "WEB": 0, "NL": 0}
    assert stream.get("/api/counts").json() == {
        "stream": 3,
        "later": 0,
        "saved": 0,
        "highlights": 0,
        "watches": 0,
        "sources": {**empty, "RSS": 3},
        "fresh": {**empty, "RSS": 0},
        "problems": 0,
        "books": 0,
        "begun": 0,
        "book_highlights": 0,
    }
    change(stream, the(stream, "Sync"), saved=True, later=True)
    change(stream, the(stream, "Reading"), later=True)
    after = stream.get("/api/counts").json()
    assert (after["stream"], after["saved"], after["later"]) == (3, 1, 2)


def test_a_refetch_keeps_what_the_owner_did_with_an_item(owner_client: Client, web: Any) -> None:
    from reader.tasks import poll_feeds

    from .test_feeds import RSS, ok

    web(ok(RSS))
    post(owner_client, "feeds", {"url": "https://lowtech.example/feed"})
    year = the(owner_client, "A year")
    change(owner_client, year, read=True, saved=True)

    web(ok(RSS.replace(b"130 feeds", b"131 feeds")))
    poll_feeds(timestamp=0)

    again = owner_client.get(f"/api/items/{year['id']}").json()
    assert again["blocks"][0]["spans"][1]["text"] == "131 feeds"
    assert again["unread"] is False and again["saved_at"] is not None


def test_items_need_an_open_session(stream: Client) -> None:
    item = the(stream, "Sync")
    path = f"/api/items/{item['id']}"
    stranger = Client()
    assert stranger.get("/api/items").status_code == 401
    assert stranger.get("/api/counts").status_code == 401
    assert stranger.patch(path, {"saved": True}, "application/json").status_code == 401
    post(stream, "lock")
    assert stream.get(path).status_code == 423
    assert stream.patch(path, {"saved": True}, "application/json").status_code == 423
    assert Item.objects.filter(saved_at__isnull=False).count() == 0


def test_a_folded_reply_stays_folded_when_the_thread_is_fetched_again(owner_client: Client) -> None:
    def reply(who: str, minute: int, depth: int = 0) -> dict[str, Any]:
        at = f"2026-12-01T10:{minute:02d}:00+00:00"
        return {"who": who, "at": at, "depth": depth, "blocks": []}

    item = Item.objects.create(
        source="HN",
        guid="1",
        title="A story",
        published_at=timezone.now(),
        comments=[reply("ana", 1), reply("ben", 2, 1), reply("cy", 3)],
    )

    def fold(index: int, folded: bool) -> int:
        path = f"/api/items/{item.pk}/replies/{index}"
        return owner_client.patch(
            path, {"folded": folded}, content_type="application/json"
        ).status_code

    def folded() -> list[str]:
        opened = owner_client.get(f"/api/items/{item.pk}").json()
        return [c["who"] for c in opened["comments"] if c["folded"]]

    assert folded() == []
    assert fold(1, True) == 204 and fold(2, True) == 204
    assert folded() == ["ben", "cy"]
    assert fold(3, True) == 404

    # The discussion grew and one reply went: the folds follow their replies, not their places.
    item.refresh_from_db()
    item.comments = [reply("new", 0), reply("ana", 1), reply("ben", 2, 1)]
    item.save()
    assert folded() == ["ben"]
    assert fold(2, False) == 204
    assert folded() == []
    item.refresh_from_db()
    # The fold of the reply that went was dropped with it.
    assert item.folded == []


def test_a_list_does_not_read_the_replies_it_does_not_show(stream: Client) -> None:
    with CaptureQueriesContext(connection) as asked:
        assert stream.get("/api/items").status_code == 200
    rows = [q["sql"] for q in asked if 'FROM "reader_item"' in q["sql"]]
    assert any('"reader_item"."title"' in sql for sql in rows)
    assert not any(
        f'"reader_item"."{big}"' in sql for sql in rows for big in ("comments", "search")
    )


def test_many_items_are_marked_read_at_once_and_that_is_taken_back(stream: Client) -> None:
    def mark(**body: Any) -> list[int]:
        response = stream.post("/api/items/read", body, "application/json")
        assert response.status_code == 200
        return list(response.json()["ids"])

    sync, encryption, reading = (the(stream, word) for word in ("Sync", "Encryption", "Reading"))
    change(stream, reading, read=True)

    # The ones named: what was read already is not counted, so it is not taken back either.
    assert mark(ids=[sync["id"], reading["id"]]) == [sync["id"]]
    assert titles(stream, "?show=unread") == ["Encryption"]
    assert mark(ids=[sync["id"]], read=False) == [sync["id"]]
    assert titles(stream, "?show=unread") == ["Sync", "Encryption"]

    # A whole list: one feed's, and no other's.
    wire = Feed.objects.get(title="Wire Notes")
    assert mark(feed=wire.pk) == [sync["id"]]
    assert titles(stream, "?show=unread") == ["Encryption"]
    # Everything, whatever the list has shown.
    done = mark()
    assert done == [encryption["id"]] and titles(stream, "?show=unread") == []
    assert mark(source="HN") == []
    # Taking it back leaves what was read before as it was.
    mark(ids=done, read=False)
    assert titles(stream, "?show=unread") == ["Encryption"]


def test_an_opened_item_lists_its_headings_to_move_by(owner_client: Client) -> None:
    def keep(guid: str, html: str) -> dict[str, Any]:
        from reader.blocks import from_html, text_of

        text = from_html(html)
        item = Item.objects.create(
            source="WEB", guid=guid, title=guid, blocks=text, body=text_of(text), published_at=BASE
        )
        return dict(owner_client.get(f"/api/items/{item.pk}").json())

    long = keep(
        "long",
        "<p>Before anything.</p><h2>Why</h2><p>Because.</p><ul><li>One</li><li>Two</li></ul>"
        "<h3>A  detail</h3><p>Small.</p><h2></h2><h2>How</h2><p>Like so, at some length.</p>",
    )
    # Each by the unit it is (a list's items are units too), under its chapter or not, and
    # how far down it is by the letters before it. A heading with no words is not one.
    assert [(h["text"], h["sub"], h["unit"]) for h in long["contents"]] == [
        ("Why", False, 1),
        ("A detail", True, 5),
        ("How", False, 7),
    ]
    places = [h["at"] for h in long["contents"]]
    assert places == sorted(places) and 0 < places[0] < places[-1] < 1
    # Two headings are seen at a glance, and have no list.
    assert keep("short", "<h2>One</h2><p>A.</p><h2>Two</h2><p>B.</p>")["contents"] == []


def test_a_row_says_its_length_and_picture_from_what_was_kept_with_the_item(
    stream: Client, django_assert_max_num_queries: Any
) -> None:
    item = Item.objects.get(title__startswith="Sync")
    assert (item.words, item.pictured) == (4, False)

    # Fetched again with other text, a picture and a reply, as its source's update writes it.
    reply = {"who": "pfk", "at": BASE.isoformat(), "depth": 0, "blocks": from_text("Two words")}
    Item.objects.update_or_create(
        pk=item.pk,
        defaults={
            "body": "Now these are five words",
            "blocks": [{"type": "image", "src": "https://wire.example/a.png", "alt": ""}],
            "comments": [reply],
        },
    )
    item.refresh_from_db()
    assert (item.words, item.pictured, item.said) == (7, True, "Two words")
    assert the(stream, "Sync")["words"] == 7
    assert the(stream, "Sync")["picture"] == f"/api/items/{item.pk}/images/0?size=small"

    # A list never goes back for a text, not even for items that have none.
    for n in range(20):
        Item.objects.create(feed=item.feed, guid=f"{n}", title=f"Bare {n}", published_at=BASE)
    with django_assert_max_num_queries(12):
        assert len(stream.get("/api/items").json()) == 23
