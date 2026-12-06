"""The pages an item links to: what each is called, so that a link can be shown by its title.

A link is looked at once, by the worker, when an item that has it is opened: its page is
fetched through the same checks as a feed and only its title is kept. The publisher sees
Munim's server, never the owner's browser.

The pages a Hacker News post itself links to are the exception (owner's decision, 2026-12-06):
the first five have their article kept too, cleaned as a page the owner saves is, to be read
folded under the post and given to Ask with it. It is the same one fetch, made only when the
post is opened: never for a post nobody reads, never a link in a reply, never a link followed
from the page, and a page with no article to keep (one that needs a sign-in) keeps none.
"""

import hashlib
from datetime import timedelta
from html.parser import HTMLParser
from urllib.parse import urlsplit

from django.utils import timezone

from reader import blocks, feeds
from reader.blocks import Block
from reader.models import Item, Link, Source

# A page larger than this is not read at all, and its link keeps its address for a name.
MAX_PAGE_BYTES = 2_000_000
TITLE_CHARACTERS = 200
# How many links one run looks at: the worker has other work, and a long thread has hundreds.
# The rest are looked at by the next run, which the open item asks for.
MOST_AT_ONCE = 15
# A page that could not be read is tried again after this long, not on every opening.
AGAIN_AFTER = timedelta(days=1)
# How many of the pages a Hacker News post links to have their article kept.
MOST_PAGES = 5


def key_of(href: str) -> str:
    return hashlib.sha256(href.encode()).hexdigest()


def hrefs_of(item: Item) -> list[str]:
    """The addresses an item links to, in its text and in its replies, each once, in the order
    they appear. Only web addresses: nothing else can be fetched or has a site. A link to
    another place in the item's own page is not one: it leads nowhere else."""
    found: dict[str, None] = {}
    parts = [item.blocks, *(reply["blocks"] for reply in item.comments)]
    for part in parts:
        for block in part:
            for spans in blocks.runs_of(block):
                for span in spans:
                    href = span.get("href") or ""
                    if blocks.same_page(href, item.url):
                        continue
                    if urlsplit(href).scheme in ("http", "https") and urlsplit(href).hostname:
                        found[href] = None
    return list(found)


def pages_of(item: Item) -> list[str]:
    """The pages whose article is kept with an item: the first few a Hacker News post links to
    in its own text. Nothing for any other source, and nothing from its replies."""
    if item.source != Source.HACKER_NEWS:
        return []
    return hrefs_of(Item(blocks=item.blocks, comments=[], url=item.url))[:MOST_PAGES]


def kept_of(hrefs: list[str]) -> list[dict[str, object]]:
    """The pages among these whose article is kept, in their order: where each is, what it is
    called, the site it is on and its text."""
    keys = {key_of(href): href for href in hrefs}
    kept = {
        keys[key]: (title, found)
        for key, title, found in Link.objects.filter(key__in=keys).values_list(
            "key", "title", "blocks"
        )
        if found
    }
    return [
        {
            "href": href,
            "title": kept[href][0],
            "site": urlsplit(href).hostname or "",
            "blocks": kept[href][1],
        }
        for href in hrefs
        if href in kept
    ]


def site_of(href: str) -> str:
    """The front page of the site a link is on, where its icon is asked for."""
    parts = urlsplit(href)
    return f"{parts.scheme}://{parts.netloc}/"


def titles_of(hrefs: list[str]) -> dict[str, str]:
    """The titles already known, by address. A page looked at that had none is known as ''."""
    keys = {key_of(href): href for href in hrefs}
    known = Link.objects.filter(key__in=keys).values_list("key", "title")
    return {keys[key]: title for key, title in known}


def unread(hrefs: list[str], pages: list[str] | None = None) -> list[str]:
    """The addresses still to be looked at: never yet, or without success more than a day ago.
    One of `pages`, whose article is wanted, also if it was only ever looked at for its title."""
    keys = {key_of(href): href for href in hrefs}
    wanted = {key_of(href) for href in pages or []}
    settled = Link.objects.filter(key__in=keys).exclude(
        title="", read_at__lt=timezone.now() - AGAIN_AFTER
    )
    done = {
        key
        for key, kept in settled.values_list("key", "blocks")
        if kept is not None or key not in wanted
    }
    return [href for key, href in keys.items() if key not in done]


class _Head(HTMLParser):
    """Finds a page's title: its <title>, or failing that what it says a share should be called."""

    def __init__(self) -> None:
        super().__init__()
        self.title = ""
        self.shared = ""
        self._in_title = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag == "title" and not self.title:
            self._in_title = True
        elif tag == "meta":
            named = dict(attrs)
            if named.get("property") == "og:title" and not self.shared:
                self.shared = named.get("content") or ""

    def handle_endtag(self, tag: str) -> None:
        if tag == "title":
            self._in_title = False

    def handle_data(self, data: str) -> None:
        if self._in_title:
            self.title += data


def title_in(page: bytes) -> str:
    """The page's title as one line, or '' if it has none. Text only: nothing in it is markup
    by the time it is kept."""
    head = _Head()
    head.feed(page.decode("utf-8", errors="replace"))
    return " ".join((head.title or head.shared).split())[:TITLE_CHARACTERS]


def _article(page: bytes, href: str) -> list[Block]:
    """The page's article, cleaned as a page the owner saves is, without its pictures: a
    picture is only ever served as one of an item's own. Nothing if it has no article."""
    # Here, not above: the page cleaner's own imports come back to this module.
    from reader import pages  # noqa: PLC0415

    try:
        found: list[Block] = pages.clean(page, href)["blocks"]  # type: ignore[assignment]
    except feeds.FeedProblem:
        return []
    except Exception:  # noqa: BLE001
        # What comes from outside is not trusted to be well-formed: a page the cleaner cannot
        # read keeps no article, and the links after it are still looked at.
        return []
    return [block for block in found if block["type"] not in ("image", "video")]


def _look(href: str, keep: bool) -> tuple[str, list[Block]]:
    """A page's title, and with `keep` its article: both from the one fetch."""
    try:
        got = feeds.download(href, limit=MAX_PAGE_BYTES, what="page")
    except feeds.FeedProblem:
        return "", []
    if got is None or got.content_type not in ("text/html", "application/xhtml+xml"):
        return "", []
    return title_in(got.content), _article(got.content, href) if keep else []


def read(item_id: int) -> None:
    """Looks at some of the links of an item that have not been looked at, and keeps each
    one's title. Safe to run again: what is known is not fetched twice."""
    item = Item.objects.filter(pk=item_id).first()
    if item is None:
        return
    pages = pages_of(item)
    for href in unread(hrefs_of(item), pages)[:MOST_AT_ONCE]:
        title, article = _look(href, href in pages)
        kept: dict[str, object] = {"url": href, "title": title, "read_at": timezone.now()}
        # Only where it was looked for: a link in a reply does not forget an article kept.
        if href in pages:
            kept["blocks"] = article
        Link.objects.update_or_create(key=key_of(href), defaults=kept)
