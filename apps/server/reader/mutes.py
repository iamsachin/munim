"""What the owner never wants to see: words in a title, sites, and people who post (owner's
request, mocked and approved 2026-12-25).

What a mute matches is hidden, not deleted, and nothing is written on the items: every list
leaves them out as it is read, so a mute works on what is already here and taking it back
brings all of it back. It never hides what the owner keeps (saved, on Read later, tagged,
highlighted, or a page they saved), nor one they asked to see again (`Item.unmuted`).
"""

import re
from collections import defaultdict
from collections.abc import Iterable
from datetime import timedelta
from typing import Any
from urllib.parse import urlsplit

from django.db.models import Exists, Model, OuterRef, Q, QuerySet
from django.utils import timezone

from reader import feeds
from reader.models import Feed, Item, Mute, Source
from reader.suggest import site_of

WEEK = timedelta(days=7)
# How many of the hidden are listed, newest first.
LATELY = 20
_SITE = re.compile(r"[a-z0-9-]+(\.[a-z0-9-]+)+")


def tidied(kind: str, typed: str) -> str:
    """What a mute is kept as, or '' if what was typed cannot be one."""
    name = " ".join(typed.replace("\x00", "").split())
    if kind == Mute.Kind.SITE:
        try:
            host = site_of(feeds.with_scheme(name))
        except ValueError:
            return ""
        return host if _SITE.fullmatch(host) else ""
    return name if name.strip("@") else ""


def _either(names: Iterable[str]) -> str:
    return "|".join(r"\s+".join(map(re.escape, name.split())) for name in names)


def _matching(mutes: Iterable[Mute]) -> Q:
    """The items any of these mutes is about."""
    names: dict[str, list[str]] = defaultdict(list)
    for mute in mutes:
        names[mute.kind].append(mute.name)
    found = Q(pk__in=[])
    if words := names[Mute.Kind.WORD]:
        # Whole words, in any case. Titles only: in a long text or a reply they would hide far
        # too much. (Not Postgres's own word edges, which "C++" has none of at its end.)
        found |= Q(title__iregex=rf"(?<!\w)(?:{_either(words)})(?!\w)")
    if sites := names[Mute.Kind.SITE]:
        # The site and whatever is under it, by where an item leads or the feed it is from.
        on = re.compile(rf"(?:.*\.)?(?:{_either(sites)})")
        ours = [
            feed.pk
            for feed in Feed.objects.only("pk", "url", "site_url")
            if any(on.fullmatch(site_of(at)) for at in (feed.url, feed.site_url) if at)
        ]
        found |= Q(leads_to__iregex=rf"^https?://([^/?#]*[.@])?(?:{_either(sites)})([:/?#]|$)")
        found |= Q(feed_id__in=ours)
    if people := names[Mute.Kind.PERSON]:
        one = rf"^@?(?:{_either(name.removeprefix('@') for name in people)})$"
        called = list(Feed.objects.filter(title__iregex=one).values_list("pk", flat=True))
        found |= Q(by__iregex=one) | Q(origin__iregex=one) | Q(feed_id__in=called)
    return found


def _hides(mutes: list[Mute]) -> QuerySet[Item]:
    return Item.objects.filter(
        _matching(mutes), unmuted=False, saved_at=None, later_at=None, tags=None, highlights=None
    ).exclude(source=Source.WEB)


def visible[M: Model](rows: QuerySet[M], item: str = "pk") -> QuerySet[M]:
    """These rows without the ones whose item is muted. `item` is where a row's item is."""
    mutes = list(Mute.objects.all())
    if not mutes:
        return rows
    return rows.filter(~Exists(_hides(mutes).filter(pk=OuterRef(item))))


def _lately() -> QuerySet[Item]:
    return Item.objects.filter(published_at__gte=timezone.now() - WEEK)


def trial(kind: str, name: str) -> int:
    """How many items of the past week a mute would have hidden."""
    return _hides([Mute(kind=kind, name=name)]).filter(pk__in=_lately()).distinct().count()


def summary() -> dict[str, Any]:
    """The mutes with how many each hid of the past week, how many they hid between them, and
    the newest of those, each with the mute that hid it."""
    mutes = list(Mute.objects.all())
    by: dict[int, Mute] = {}
    week: dict[int, int] = {}
    for mute in mutes:
        hidden = set(_hides([mute]).filter(pk__in=_lately()).values_list("pk", flat=True))
        week[mute.pk] = len(hidden)
        for pk in hidden:
            by.setdefault(pk, mute)
    newest = Item.objects.filter(pk__in=by).select_related("feed").defer("comments", "search")
    return {
        "mutes": [(mute, week[mute.pk]) for mute in mutes],
        "week": len(by),
        "lately": [(item, by[item.pk].name) for item in newest[:LATELY]],
    }


def by_of(item: Item) -> str:
    """Who posted an item, where that is a person or a channel to be muted, or ''."""
    if item.source == Source.HACKER_NEWS:
        return item.by
    return item.origin if item.source in (Source.X, Source.YOUTUBE, Source.NEWSLETTER) else ""


def site_for(item: Item) -> str:
    """The site an item can be muted by, or ''. Not a source as a whole: a video's is all of
    YouTube, and a discussion with no link is on Hacker News itself."""
    if item.source not in (Source.RSS, Source.HACKER_NEWS):
        return ""
    if urlsplit(item.leads_to).hostname == "news.ycombinator.com":
        return ""
    return site_of(item.leads_to)
