"""A page's own preview picture, for an item that has no picture of its own.

Only for the items a digest names (owner's decision, 2026-12-04): each such item's page is
fetched once, through `download()`, and the address of the picture it publishes for link
previews is kept. The picture itself is then served like any other, through this server. A
screenshot of the page is not possible: that needs a headless browser in the install.
"""

import logging
from html.parser import HTMLParser
from urllib.parse import urljoin, urlsplit

from reader import feeds, links
from reader.models import Digest, Item, Source

logger = logging.getLogger(__name__)


class _Shared(HTMLParser):
    """Finds the picture a page says a share of it should carry."""

    def __init__(self) -> None:
        super().__init__()
        self.picture = ""

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag != "meta" or self.picture:
            return
        named = dict(attrs)
        if (named.get("property") or named.get("name")) in ("og:image", "twitter:image"):
            self.picture = (named.get("content") or "").strip()


def picture_in(page: bytes, address: str) -> str:
    """The address of the picture a page publishes for link previews, or '' if it names none.
    Only a web address: nothing else can be fetched."""
    head = _Shared()
    head.feed(page.decode("utf-8", errors="replace"))
    picture = urljoin(address, head.picture) if head.picture else ""
    return picture if urlsplit(picture).scheme in ("http", "https") else ""


def page_of(item: Item) -> str:
    """The page an item is about. A Hacker News story is about what its own text links to
    first, not its discussion; anything else is its own address. X is not asked for pages."""
    if item.source == Source.X:
        return ""
    if item.source == Source.HACKER_NEWS:
        # Not a reply's link: only the story's own text says what it is about.
        return next(iter(links.hrefs_of(Item(blocks=item.blocks, comments=[]))), "")
    return item.url if urlsplit(item.url).scheme in ("http", "https") else ""


def has_picture(item: Item) -> bool:
    return any(b["type"] in ("image", "video") and b.get("src") for b in item.blocks)


def look(item: Item) -> None:
    """Looks for the item's preview picture, once: what is found is kept, and so is finding
    nothing, so a page is never fetched twice for it."""
    found = ""
    page = page_of(item)
    if page:
        try:
            got = feeds.download(page, limit=links.MAX_PAGE_BYTES, what="page")
        except feeds.FeedProblem:
            got = None
        if got is not None and got.content_type in ("text/html", "application/xhtml+xml"):
            found = picture_in(got.content, page)
    # An address too long to keep is as good as none.
    Item.objects.filter(pk=item.pk).update(preview=found if len(found) <= 2000 else "")


def fill() -> None:
    """Looks for a preview picture for each item the latest digests name that has no picture
    of its own and has not been looked at. Safe to run again: each is looked at once."""
    latest = [Digest.objects.filter(kind=kind).first() for kind in Digest.Kind.values]
    named = {
        cite["item"]
        for digest in latest
        if digest
        for section in digest.sections
        for cite in section["cites"]
    }
    waiting = Item.objects.filter(pk__in=named, preview__isnull=True)
    for item in waiting.defer("comments", "search", "folded"):
        if has_picture(item):
            continue
        try:
            look(item)
        except Exception:
            # What a page sends is not trusted to be well-formed: the rest are still looked at.
            logger.exception("Looking for the preview picture of item %s failed", item.pk)
