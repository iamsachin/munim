"""Sites worth following (owner's request, designed and approved 2026-12-10, both apps).

Two ways to find one, and neither follows anything by itself. Suggested: the sites of the pages
the owner saved by their address and does not follow yet, counted from what Munim already holds,
so making the list asks nobody anything. Search: a topic the owner types is asked of Hacker
News' search once, for the year's stories about it, and the sites they are on are listed, the
most discussed first. Following a site is the add-a-feed call with the site's own address.
"""

from collections import defaultdict
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib.parse import quote, urlsplit

from django.utils import timezone
from pydantic import BaseModel, ValidationError

from reader import feeds
from reader.models import Feed, Item, PassedSite, Source

SEARCH = (
    "https://hn.algolia.com/api/v1/search?tags=story&hitsPerPage=200"
    "&query={}&numericFilters=created_at_i%3E{}"
)
# How many sites a search lists, and how many of each site's stories.
MOST_SITES = 12
MOST_STORIES = 3
# Where everything is posted: nobody follows the whole of one of these for a topic.
EVERYONES = frozenset(
    "github.com gist.github.com youtube.com youtu.be twitter.com x.com en.wikipedia.org "
    "news.ycombinator.com arxiv.org reddit.com old.reddit.com medium.com linkedin.com "
    "docs.google.com".split()
)


def site_of(address: str) -> str:
    """The site an address is on, as it is counted and shown: its host, without "www"."""
    return (urlsplit(address).hostname or "").lower().removeprefix("www.")


def _followed() -> set[str]:
    """The sites of the feeds the owner follows: where each feed is, and the site it is of."""
    return {
        site_of(address)
        for pair in Feed.objects.values_list("url", "site_url")
        for address in pair
        if address
    }


def suggested() -> list[dict[str, Any]]:
    """The sites the owner saved pages from and neither follows nor passed over: the one with
    the most pages first and, among equals, the one saved from most lately."""
    # Nor the places everything is posted to: a page saved from one is no reason to follow it,
    # and it has no feed (the owner's list began with a post of X's).
    out = _followed() | EVERYONES | set(PassedSite.objects.values_list("host", flat=True))
    sites: dict[str, list[dict[str, Any]]] = defaultdict(list)
    pages = Item.objects.filter(source=Source.WEB).order_by("-added_at", "-pk")
    for pk, title, url, added in pages.values_list("pk", "title", "url", "added_at"):
        host = site_of(url)
        if host and host not in out:
            sites[host].append({"id": pk, "title": title, "at": added})
    return [
        {"host": host, "pages": kept}
        for host, kept in sorted(sites.items(), key=lambda site: -len(site[1]))
    ]


class _Hit(BaseModel):
    title: str | None = None
    url: str | None = None
    points: int | None = None
    created_at_i: int | None = None


class _Hits(BaseModel):
    hits: list[_Hit] = []


def search(topic: str) -> list[dict[str, Any]]:
    """The sites Hacker News discussed for a topic in the past year, by the points their
    stories were given. One request, made because the owner asked."""
    since = int((timezone.now() - timedelta(days=365)).timestamp())
    got = feeds.download(SEARCH.format(quote(topic, safe=""), since), what="search")
    try:
        found = _Hits.model_validate_json(got.content if got else b"{}")
    except ValidationError:
        raise feeds.FeedProblem("Hacker News sent something Munim could not read.") from None
    out = _followed() | EVERYONES
    sites: dict[str, list[_Hit]] = defaultdict(list)
    for hit in found.hits:
        host = site_of(hit.url or "")
        if host and host not in out and hit.title:
            sites[host].append(hit)

    def points(hits: list[_Hit]) -> int:
        return sum(hit.points or 0 for hit in hits)

    ranked = sorted(sites.items(), key=lambda site: -points(site[1]))[:MOST_SITES]
    return [
        {
            "host": host,
            "stories": len(hits),
            "points": points(hits),
            "top": [
                {
                    "title": hit.title,
                    "url": hit.url,
                    "points": hit.points or 0,
                    "at": datetime.fromtimestamp(hit.created_at_i or 0, UTC),
                }
                for hit in sorted(hits, key=lambda hit: -(hit.points or 0))[:MOST_STORIES]
            ],
        }
        for host, hits in ranked
    ]


def pass_over(host: str, passed: bool) -> None:
    """Never suggests a site again, or takes that back."""
    host = site_of(f"//{host}") or host.lower()[:253]
    if passed:
        PassedSite.objects.get_or_create(host=host)
    else:
        PassedSite.objects.filter(host=host).delete()
