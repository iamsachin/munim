from datetime import UTC, datetime

import pytest
from django.db import connection
from django.db.migrations.executor import MigrationExecutor


@pytest.mark.django_db(transaction=True)
def test_articles_stored_before_the_rename_are_still_there_as_items() -> None:
    """An install that already has articles must keep them when it upgrades."""
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0001_initial")])
    old = executor.loader.project_state([("reader", "0001_initial")]).apps
    feed = old.get_model("reader", "Feed").objects.create(
        url="https://lowtech.example/feed", title="Low Tech Notes"
    )
    old.get_model("reader", "Article").objects.create(
        feed=feed,
        guid="year-1",
        url="https://lowtech.example/year",
        title="A year of running my own feed reader",
        body="I started the year with 130 feeds.",
        published_at=datetime(2026, 11, 14, 6, 0, tzinfo=UTC),
    )

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0002_items")])
    new = executor.loader.project_state([("reader", "0002_items")]).apps
    (item,) = new.get_model("reader", "Item").objects.all()

    assert item.title == "A year of running my own feed reader"
    assert item.body == "I started the year with 130 feeds."
    assert item.guid == "year-1"
    assert item.feed.title == "Low Tech Notes"
    # What is new starts in the only state that is true of an article nobody has opened.
    assert (item.source, item.read_at, item.saved_at, item.later_at) == ("RSS", None, None, None)

    # The next migration gives the stored text its blocks: one paragraph each.
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0003_blocks")])
    newer = executor.loader.project_state([("reader", "0003_blocks")]).apps
    (item,) = newer.get_model("reader", "Item").objects.all()
    assert item.blocks == [
        {"type": "paragraph", "spans": [{"text": "I started the year with 130 feeds."}]}
    ]
    assert item.body == "I started the year with 130 feeds."

    # The one after makes room for sources that are not feeds; an article is still its feed's.
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0004_hacker_news")])
    newest = executor.loader.project_state([("reader", "0004_hacker_news")]).apps
    (item,) = newest.get_model("reader", "Item").objects.all()
    assert item.feed.title == "Low Tech Notes"
    assert (item.origin, item.replies, item.comments) == ("", 0, [])

    # Leave the database as every other test expects it: fully migrated.
    MigrationExecutor(connection).migrate(MigrationExecutor(connection).loader.graph.leaf_nodes())

    # Fully migrated, the article stored at the very beginning can be found by its words.
    from django.contrib.postgres.search import SearchQuery

    from reader.models import Item

    found = Item.objects.filter(search=SearchQuery("feed", config="english"))
    assert [item.title for item in found] == ["A year of running my own feed reader"]


@pytest.mark.django_db(transaction=True)
def test_replies_stored_before_they_were_searched_are_found_afterwards() -> None:
    """An install that already holds discussions must find their words once it upgrades."""
    from django.contrib.postgres.search import SearchQuery

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0013_match_judged")])
    old = executor.loader.project_state([("reader", "0013_match_judged")]).apps
    reply = {
        "who": "pfk",
        "meta": "3h",
        "depth": 0,
        "blocks": [
            {"type": "paragraph", "spans": [{"text": "Export first is "}, {"text": "right."}]},
            {"type": "list", "ordered": False, "items": [[{"text": "Keep a ledger"}]]},
        ],
    }
    old.get_model("reader", "Item").objects.create(
        source="HN",
        guid="1",
        title="Show HN: an archive",
        comments=[reply],
        published_at=datetime(2026, 11, 14, 6, 0, tzinfo=UTC),
    )
    old.get_model("reader", "Item").objects.create(
        source="HN", guid="2", title="No replies", published_at=datetime(2026, 11, 14, tzinfo=UTC)
    )

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0014_reply_search")])
    new = executor.loader.project_state([("reader", "0014_reply_search")]).apps
    items = new.get_model("reader", "Item").objects
    assert items.get(guid="1").said == "Export first is right.\n\nKeep a ledger"
    assert items.get(guid="2").said == ""
    # The words of the reply are in the search column, and those of the title still are.
    for words in ("ledger", "export", "archive"):
        found = items.filter(search=SearchQuery(words, config="english"))
        assert [item.guid for item in found] == ["1"], words
    # And the column still has its index.
    with connection.cursor() as cursor:
        cursor.execute("SELECT indexdef FROM pg_indexes WHERE indexname = 'item_search'")
        assert "gin" in cursor.fetchone()[0].lower()

    # Leave the database as every other test expects it: fully migrated.
    MigrationExecutor(connection).migrate(MigrationExecutor(connection).loader.graph.leaf_nodes())
    new.get_model("reader", "Item").objects.all().delete()


@pytest.mark.django_db(transaction=True)
def test_highlights_made_before_the_pencil_stay_as_they_were() -> None:
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0035_worth")])
    old = executor.loader.project_state([("reader", "0035_worth")]).apps
    item = old.get_model("reader", "Item").objects.create(
        source="WEB", guid="1", title="A page", published_at=datetime(2026, 12, 1, tzinfo=UTC)
    )
    old.get_model("reader", "Highlight").objects.create(
        item=item, unit=0, start=0, end=3, quote="One", note="Kept"
    )

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0036_pencil_marks")])
    new = executor.loader.project_state([("reader", "0036_pencil_marks")]).apps
    (kept,) = new.get_model("reader", "Highlight").objects.all()
    assert (kept.quote, kept.note, kept.item_id) == ("One", "Kept", item.pk)
    assert (kept.kind, kept.strokes, kept.how, kept.ink, kept.digest) == (
        "highlight",
        [],
        "typed",
        None,
        None,
    )

    # Leave the database as every other test expects it: fully migrated.
    MigrationExecutor(connection).migrate(MigrationExecutor(connection).loader.graph.leaf_nodes())
    new.get_model("reader", "Item").objects.all().delete()


@pytest.mark.django_db(transaction=True)
def test_quotations_in_the_comments_already_kept_become_quotations() -> None:
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0045_listened_sessions")])
    old = executor.loader.project_state([("reader", "0045_listened_sessions")]).apps

    def said(text: str, kind: str = "paragraph") -> dict[str, object]:
        return {"type": kind, "spans": [{"text": text}]}

    reply = {"who": "pfk", "at": "2026-12-01T00:00:00+00:00", "depth": 0}
    kept = [{**reply, "blocks": [said("> Said before"), said("I agree. 3 > 2.")]}]
    new = {"source": "HN", "published_at": datetime(2026, 12, 1, tzinfo=UTC), "comments": kept}
    items = old.get_model("reader", "Item").objects
    items.create(guid="1", title="Free", **new)
    marked = items.create(guid="2", title="Marked", **new)
    old.get_model("reader", "Highlight").objects.create(
        item=marked, reply=0, unit=0, start=2, end=6, quote="Said"
    )

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0046_quotes_in_comments")])
    now = executor.loader.project_state([("reader", "0046_quotes_in_comments")]).apps
    found = {i.title: i.comments for i in now.get_model("reader", "Item").objects.all()}
    assert found["Free"] == [
        {**reply, "blocks": [said("Said before", "quote"), said("I agree. 3 > 2.")]}
    ]
    # A highlight is placed by its characters: what it is in stays as it was.
    assert found["Marked"] == kept


@pytest.mark.django_db(transaction=True)
def test_items_held_before_their_words_were_counted_get_them() -> None:
    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0048_discover")])
    old = executor.loader.project_state([("reader", "0048_discover")]).apps
    picture = {"type": "image", "src": "https://a.example/a.png", "alt": ""}
    at = datetime(2026, 11, 14, tzinfo=UTC)
    make = old.get_model("reader", "Item").objects.create
    make(
        source="HN", guid="1", title="A", body="One two", said="three", blocks=[picture],
        published_at=at,
    )  # fmt: skip
    make(source="HN", guid="2", title="B", blocks=[{**picture, "src": ""}], published_at=at)

    executor = MigrationExecutor(connection)
    executor.migrate([("reader", "0049_item_words")])
    new = executor.loader.project_state([("reader", "0049_item_words")]).apps
    items = new.get_model("reader", "Item").objects
    found = list(items.order_by("guid").values_list("guid", "words", "pictured", "body"))
    assert found == [("1", 3, True, "One two"), ("2", 0, False, "")]

    MigrationExecutor(connection).migrate(MigrationExecutor(connection).loader.graph.leaf_nodes())
    items.all().delete()
