"""One story, shown once (owner's request, mocked and approved 2026-12-25): in the Stream and
on Today the same story takes one row, however many places it came from."""

from collections import defaultdict
from collections.abc import Collection, Iterable
from datetime import datetime, timedelta
from functools import lru_cache
from typing import Any
from urllib.parse import parse_qsl, unquote, urlsplit

from django.db.models import QuerySet

from reader import links, mutes
from reader.models import Item, Source

# Two items further apart than this are not the same story.
APART = timedelta(days=3)


def address(url: str) -> str:
    """An address without what differs between two links to one page: the scheme, "www.", a
    slash at the end, where in the page, and the marks of a campaign. Empty for a site's front
    page, which is not about any one story."""
    try:
        parts = urlsplit(url)
        host = (parts.hostname or "").removeprefix("www.")
    except ValueError:
        return ""
    query = "&".join(p for p in parts.query.split("&") if p and not p.startswith("utm_"))
    path = parts.path.rstrip("/")
    return f"{host}{path}?{query}" if host and (path or query) else ""


def inside(url: str) -> str:
    """The address a newsletter's counting link carries within itself, which is where it leads;
    or the link's own. Nothing is followed: only what is written in the link is read."""
    try:
        parts = urlsplit(url)
    except ValueError:
        return url
    held = [unquote(part) for part in parts.path.split("/")]
    held += [value for _, value in parse_qsl(parts.query)]
    return next((one for one in held if one.startswith(("https://", "http://"))), url)


@lru_cache(maxsize=500)
def _linked(pk: int) -> frozenset[str]:
    """The pages an email links to. An email does not change, so it is read once."""
    item = Item.objects.only("source", "url", "blocks", "comments").get(pk=pk)
    return frozenset(address(inside(href)) for href in links.hrefs_of(item)) - {""}


_Row = dict[str, Any]


def _place(row: _Row) -> tuple[object, ...]:
    """Where an item is from. A story has one copy from each: two posts of one feed, or two
    discussions on Hacker News, are two things."""
    if row["feed_id"]:
        return ("feed", row["feed_id"])
    return (row["source"], "" if row["source"] == Source.HACKER_NEWS else row["origin"])


def _between(first: datetime, last: datetime) -> tuple[list[_Row], list[_Row]]:
    """What could be a story's copies in this time, the one that would lead first; and the
    newsletters, which hold many stories and are never folded away."""
    # shortcut: every item of the time is looked through for each list, store what each leads
    # to in a column of its own if a list of old unread items becomes slow.
    rows = mutes.visible(Item.objects.order_by()).filter(published_at__range=(first, last))
    fields = ("pk", "source", "feed_id", "origin", "leads_to", "title", "published_at")
    all_rows: list[_Row] = [dict(row) for row in rows.values(*fields, "added_at", "replies")]
    items = [row for row in all_rows if row["source"] != Source.NEWSLETTER]
    items.sort(key=lambda row: (-row["replies"], row["added_at"], row["published_at"], row["pk"]))
    return items, [row for row in all_rows if row["source"] == Source.NEWSLETTER]


def _grouped(items: Iterable[_Row]) -> list[list[_Row]]:
    """Each story's items, the one that leads first. Two are the same if they lead to the same
    page or have the same title: titles that are only alike are left apart, so that nothing is
    folded away by a guess."""
    alike: dict[str, list[_Row]] = defaultdict(list)
    items = list(items)
    for row in items:
        row["keys"] = {
            f"page {address(row['leads_to'])}" if address(row["leads_to"]) else "",
            f"title {' '.join(row['title'].split()).casefold()}",
        } - {"", "title "}
        for key in row["keys"]:
            alike[key].append(row)
    taken: set[int] = set()
    groups = []
    for lead in items:
        if lead["pk"] in taken:
            continue
        group = {_place(lead): lead}
        for key in lead["keys"]:
            for other in alike[key]:
                near = abs(other["published_at"] - lead["published_at"]) <= APART
                if near and other["pk"] not in taken and other is not lead:
                    group.setdefault(_place(other), other)
        taken |= {row["pk"] for row in group.values()}
        groups.append(list(group.values()))
    return groups


def _mentions(lead: _Row, letters: Iterable[_Row]) -> list[int]:
    """The newsletters that link to a story."""
    page = address(lead["leads_to"])
    return [
        letter["pk"]
        for letter in letters
        if page
        and abs(letter["published_at"] - lead["published_at"]) <= APART
        and page in _linked(letter["pk"])
    ]


def _others(lead: _Row, rest: Iterable[_Row], letters: Iterable[_Row]) -> list[int]:
    copies = sorted(rest, key=lambda row: (row["published_at"], row["pk"]))
    return [row["pk"] for row in copies] + _mentions(lead, letters)


def folded(rows: QuerySet[Item], limit: int) -> dict[int, list[int]]:
    """The items a list shows when each story is shown once, in the list's order: each with the
    others of its story. One read already leads its copies still, so that a story that was read
    does not come back with the next place to carry it."""
    # Some of these are folded away, so that more are looked at than are to be shown.
    wanted = list(rows.values_list("pk", "published_at")[: 2 * limit])
    if not wanted:
        return {}
    dates = [at for _, at in wanted]
    items, letters = _between(min(dates) - APART, max(dates) + APART)
    stories = {group[0]["pk"]: group for group in _grouped(items)}
    own = {letter["pk"] for letter in letters}
    shown = [pk for pk, _ in wanted if pk in stories or pk in own][:limit]
    return {
        pk: _others(stories[pk][0], stories[pk][1:], letters) if pk in stories else []
        for pk in shown
    }


def others(item: Item) -> list[int]:
    """The other places an open item's story is in."""
    if item.source == Source.NEWSLETTER:
        return []
    # What leads its story can be as far from it as two of them can be apart, and the rest of
    # the story as far again from that.
    at = item.published_at
    items, letters = _between(at - 2 * APART, at + 2 * APART)
    for group in _grouped(items):
        rest = [row for row in group if row["pk"] != item.pk]
        if len(rest) < len(group):
            return _others(group[0], rest, letters)
    return []


def with_copies(ids: Collection[int]) -> set[int]:
    """These items with the other copies of their stories: read once, a story is read."""
    dates = list(Item.objects.filter(pk__in=ids).values_list("published_at", flat=True))
    if not dates:
        return set()
    items, _ = _between(min(dates) - 2 * APART, max(dates) + 2 * APART)
    found = set(ids)
    for group in _grouped(items):
        own = {row["pk"] for row in group}
        if own & found:
            found |= own
    return found
