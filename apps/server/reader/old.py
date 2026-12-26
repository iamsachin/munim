"""What was fetched and never touched is removed a year on (owner's decision, 2026-12-06).

Until then nothing fetched was ever removed. An item goes once Munim has held it a year, counted
from when it arrived and not from when it was published, and only if the owner never did
anything with it. Kept for ever: what they saved or put on Read later, what they highlighted
or tagged, what they began and did not finish, what they asked about or had judged, what an
answer or a digest was given or names, and what a watch matched. A page they saved and an email
are never removed here: the owner put the one in, and the other cannot be fetched again.

shortcut: pictures already kept for a removed item stay in the data folder (they are filed by
address, and a kept item may show the same one); sweep them if the folder grows.
"""

from datetime import datetime, timedelta

from django.utils import timezone

from reader.models import FINISHED, STARTED, Ask, Digest, Item, Source, Worth

KEEP = timedelta(days=365)
# The sources Munim follows of its own accord, which is all that is ever removed.
FOLLOWED = (Source.RSS, Source.HACKER_NEWS, Source.YOUTUBE, Source.X)


def past(published_at: datetime) -> bool:
    """Whether something a source still lists was published too long ago to be added now. A
    feed that lists all it ever published would otherwise bring back, as new and unread, what
    was removed the night before."""
    return published_at < timezone.now() - KEEP


def _named() -> set[int]:
    """The items an answer was given or a digest names: each links to them."""
    named: set[int] = set()
    for given in Ask.objects.values_list("given", flat=True):
        named.update(given)
    for sections in Digest.objects.values_list("sections", flat=True):
        named.update(cite["item"] for section in sections for cite in section.get("cites", []))
    return named


def remove() -> int:
    """Removes what has been held a year untouched, and says how many items went."""
    old = (
        Item.objects.filter(
            source__in=FOLLOWED,
            added_at__lt=timezone.now() - KEEP,
            saved_at=None,
            later_at=None,
            highlights=None,
            tags=None,
            asks=None,
            matches=None,
            worth=None,
            unmuted=False,
        )
        .exclude(progress__gt=STARTED, progress__lt=FINISHED)
        .exclude(pk__in=_named())
    )
    # What a model said of a page that was never kept goes after as long.
    Worth.objects.filter(item=None, asked_at__lt=timezone.now() - KEEP).delete()
    return old.delete()[1].get("reader.Item", 0)
