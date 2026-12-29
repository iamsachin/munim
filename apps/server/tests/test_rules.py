"""The rules about items that many features rest on (reader/models.py)."""

import re
from pathlib import Path

import pytest
from django.utils import timezone

from reader.models import Highlight, Item, Source, Tag, kept, may_send, not_kept, sendable

READER = Path(__file__).parent.parent / "reader"


@pytest.mark.parametrize("how", ["saved", "later", "highlighted", "tagged", "read"])
def test_what_the_owner_keeps(db: None, how: str) -> None:
    item = Item.objects.create(guid="a", title="A", published_at=timezone.now())
    if how in ("saved", "later", "read"):
        setattr(item, f"{how}_at", timezone.now())
        item.save()
    if how == "highlighted":
        Highlight.objects.create(item=item, unit=0, start=0, end=1, quote="A")
    if how == "tagged":
        item.tags.add(Tag.objects.create(name="t"))
    keeps = how != "read"
    assert Item.objects.filter(kept()).exists() is keeps
    assert Item.objects.filter(not_kept()).exists() is not keeps


def test_what_x_brought_is_not_sent_to_a_model(db: None) -> None:
    for source in Source:
        item = Item.objects.create(
            source=source, guid=source, title="A", published_at=timezone.now()
        )
        Highlight.objects.create(item=item, unit=0, start=0, end=1, quote="A")
    others = {source.value for source in Source} - {"X"}
    assert {source.value for source in Source if may_send(source)} == others
    assert set(sendable(Item.objects.all()).values_list("source", flat=True)) == others
    marked = sendable(Highlight.objects.all(), "item__source")
    assert set(marked.values_list("item__source", flat=True)) == others


def test_whatever_calls_a_model_heeds_it() -> None:
    """A new feature that calls a model must begin from `sendable` or `may_send`, or be named
    here because it is never given an item."""
    calling = {f.name for f in READER.glob("*.py") if "calls.put(" in f.read_text()}
    heeding = {
        f.name for f in READER.glob("*.py") if re.search(r"(sendable|may_send)\(", f.read_text())
    }
    assert calling - heeding == set()
