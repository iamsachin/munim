"""Tags: the words the owner files items and highlights under (owner's request, 2026-12-07).

A tag is typed, not chosen from a fixed list, and each tag is a view of everything under it.
It is kept in lower case with single spaces, so that "Rust" and "rust " are one tag. Tags are
not managed anywhere: one is made when it is first used and removed when nothing has it.
"""

from django.db.models import Count

from reader.models import Highlight, Item, Tag

# The longest a tag may be, and the most one item or highlight may have.
LONGEST = 40
MOST = 20


def clean(names: list[str]) -> list[str]:
    """The tags as they are kept: lower case, single spaces, each once, in the order given."""
    kept = dict.fromkeys(" ".join(name.lower().split())[:LONGEST].strip() for name in names)
    return [name for name in kept if name][:MOST]


def put(thing: Item | Highlight, names: list[str]) -> None:
    """Sets the tags of an item or a highlight to exactly these, and forgets any tag that
    nothing has any more."""
    thing.tags.set([Tag.objects.get_or_create(name=name)[0] for name in clean(names)])
    Tag.objects.filter(items=None, highlights=None).delete()


def counted() -> list[dict[str, object]]:
    """Every tag by name, with how many items and how many highlights have it."""
    tags = Tag.objects.annotate(
        of_items=Count("items", distinct=True), of_highlights=Count("highlights", distinct=True)
    ).order_by("name")
    return [
        {"name": tag.name, "items": tag.of_items, "highlights": tag.of_highlights} for tag in tags
    ]
