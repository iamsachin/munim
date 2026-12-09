"""Sites worth following (owner's request, designed and approved 2026-12-10, both apps).

Two ways to find one, and neither follows anything by itself. Suggested: the sites of the pages
the owner saved by their address and does not follow yet, counted from what Munim already holds,
so making the list asks nobody anything. Search: a topic the owner types is asked once of
Feedly's directory of feeds, which lists the feeds about it. Following is the add-a-feed call:
with a suggested site's own address, or with the address of a feed the search found.

The search first asked Hacker News' search for stories about the topic and listed the sites
they were on. That found sites one story of which happened to hold the word: "travel" gave a
news site for a story about an airline (the owner's finding, 2026-12-10). A directory of feeds
answers what was asked: which feeds are about this.
"""

from collections import defaultdict
from typing import Any
from urllib.parse import quote, urlsplit

from pydantic import BaseModel, ValidationError

from reader import feeds
from reader.models import Feed, Item, PassedSite, Source

SEARCH = "https://cloud.feedly.com/v3/search/feeds?count=20&query={}"
# How many feeds a search lists.
MOST_FEEDS = 12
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


class _Found(BaseModel):
    """One feed of the directory's answer, as far as Munim uses it."""

    feedId: str = ""  # noqa: N815  the directory's own spelling
    title: str | None = None
    website: str | None = None
    description: str | None = None
    subscribers: int | None = None


class _Answer(BaseModel):
    results: list[_Found] = []


def _same(address: str) -> str:
    """An address without what does not tell two feeds apart: its scheme, "www", a last slash."""
    return address.lower().split("://", 1)[-1].removeprefix("www.").rstrip("/")


def search(topic: str) -> list[dict[str, Any]]:
    """The feeds about a topic that Feedly's directory lists, in the order it gives them, which
    is by how many follow each there. One request, made because the owner asked. Each comes
    with its own address, so following one asks its site for exactly that feed."""
    got = feeds.download(SEARCH.format(quote(topic, safe="")), what="search")
    try:
        answer = _Answer.model_validate_json(got.content if got else b"{}")
    except ValidationError:
        raise feeds.FeedProblem("Feedly sent something Munim could not read.") from None
    followed = {_same(address) for address in Feed.objects.values_list("url", flat=True)}
    found = []
    for one in answer.results:
        address = one.feedId.removeprefix("feed/")
        if not address.startswith(("http://", "https://")) or _same(address) in followed:
            continue
        host = site_of(one.website or address)
        found.append(
            {
                "feed": address[:1000],
                "title": " ".join((one.title or host).split())[:300],
                "host": host,
                "about": " ".join((one.description or "").split())[:500],
                "followers": one.subscribers or 0,
            }
        )
    return found[:MOST_FEEDS]


def pass_over(host: str, passed: bool) -> None:
    """Never suggests a site again, or takes that back."""
    host = site_of(f"//{host}") or host.lower()[:253]
    if passed:
        PassedSite.objects.get_or_create(host=host)
    else:
        PassedSite.objects.filter(host=host).delete()
