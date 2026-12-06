"""What was fetched a year ago and never touched is removed; everything else stays."""

from datetime import date, timedelta
from typing import Any

from django.utils import timezone

from reader import feeds, old, youtube
from reader.feeds import Download, Entry, Parsed
from reader.models import Ask, Digest, Feed, Highlight, Item, Match, Source, Watch
from reader.tasks import remove_old
from tests.test_youtube import video

LONG_AGO = timedelta(days=366)


def held(name: str, source: str = Source.HACKER_NEWS, **fields: Any) -> Item:
    """An item Munim has held for over a year."""
    return Item.objects.create(
        source=source,
        guid=name,
        title=name,
        published_at=timezone.now() - LONG_AGO,
        added_at=timezone.now() - LONG_AGO,
        **fields,
    )


def test_what_was_held_a_year_untouched_goes_and_nothing_else(db: None) -> None:
    now = timezone.now()
    held("untouched")
    held("finished", progress=1)
    # Its age is counted from when it arrived, not from when it was published.
    Item.objects.create(source=Source.RSS, guid="new here", published_at=now - LONG_AGO)

    held("saved", saved_at=now)
    held("queued", later_at=now)
    held("begun", progress=0.4)
    held("a page the owner saved", source=Source.WEB)
    held("an email", source=Source.NEWSLETTER)
    Highlight.objects.create(item=held("highlighted"), unit=0, start=0, end=1, quote="a")
    Ask.objects.create(question="?", scope=Ask.Scope.ITEM, item=held("asked about"))
    Ask.objects.create(
        question="?", scope=Ask.Scope.EVERYTHING, given=[held("given to an answer").pk]
    )
    Digest.objects.create(
        kind=Digest.Kind.DAILY,
        day=date(2025, 1, 1),
        sections=[{"head": "", "text": "", "cites": [{"item": held("in a digest").pk}]}],
    )
    watch = Watch.objects.create(name="rust", kind=Watch.Kind.KEYWORD)
    Match.objects.create(watch=watch, item=held("matched"))

    remove_old(timestamp=0)

    assert not Item.objects.filter(guid__in=["untouched", "finished"]).exists()
    assert Item.objects.count() == 11
    # Run again, it finds nothing more.
    assert old.remove() == 0


def test_a_feed_does_not_bring_back_what_was_removed_for_its_age(db: None) -> None:
    def fetched(*names: str) -> Parsed:
        long_ago = timezone.now() - LONG_AGO
        return Parsed("Essays", "", [Entry(name, "", name, [], long_ago) for name in names])

    feed = Feed.objects.create(url="https://essays.example/feed")
    # A feed added now brings all it lists, however old.
    feeds.store(feed, fetched("an old essay"), Download(b"", "", "", ""))
    assert feed.items.count() == 1

    # Fetched again, an old entry it still lists and Munim no longer holds is not added.
    feeds.store(feed, fetched("an old essay", "one removed last night"), Download(b"", "", "", ""))
    assert [item.guid for item in feed.items.all()] == ["an old essay"]


def test_a_channel_does_not_bring_back_a_video_removed_for_its_age(db: None) -> None:
    def stored(number: int, days: int) -> None:
        youtube._store(youtube._Video.model_validate(video(number, "Studio Kiln", days=days)))

    stored(1, days=400)
    stored(2, days=3)
    assert [item.guid for item in Item.objects.all()] == ["vid2"]
    # One that is held is still written afresh, however old.
    Item.objects.update(published_at=timezone.now() - LONG_AGO)
    stored(2, days=400)
    assert Item.objects.get().title == "Video 2"
