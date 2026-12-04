"""The activity log: what Munim fetched, a line for each run of a source.

A source's run leaves one line however many feeds or channels it checked: when, what was asked
for, how many new items came of it, and what went wrong. A search of X is a line of its own,
with how many posts X returned, since each is charged for. A page the owner saves is a line.
Lines are kept thirty days (owner's decisions, 2026-12-04).
"""

from collections.abc import Callable
from datetime import timedelta

from django.db.models import Max
from django.utils import timezone

from reader.models import Activity, Item

KEEP = timedelta(days=30)


def note(source: str, what: str, *, found: int = 0, problem: str = "") -> None:
    Activity.objects.create(source=source, what=what[:300], found=found, problem=problem)


def noted(source: str, what: str, run: Callable[[], None], problem: Callable[[], str]) -> None:
    """Runs a fetch of a source and leaves its line: how many items of that source are new since
    it began, and what `problem` says once it is over."""
    last = Item.objects.aggregate(last=Max("pk"))["last"] or 0
    try:
        run()
    finally:
        new = Item.objects.filter(source=source, pk__gt=last).count()
        note(source, what, found=new, problem=problem())


def trim() -> None:
    Activity.objects.filter(at__lt=timezone.now() - KEEP).delete()
