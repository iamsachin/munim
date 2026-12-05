"""A web page the owner saves by its address: fetched once, cleaned down to its article and
kept as an item. Only ever the page the owner pasted: nothing here follows a link or crawls."""

import re
import warnings
from datetime import UTC, datetime
from html import escape
from typing import Any
from urllib.parse import urldefrag, urljoin, urlsplit

from django.utils import timezone

from . import blocks, feeds, previews
from .models import Item, Source

with warnings.catch_warnings():
    # Its own downloader, which Munim never uses, warns that it has no SOCKS support.
    warnings.simplefilter("ignore")
    # "as": reader/newsletters.py uses it from here, so it is not imported twice.
    import trafilatura as trafilatura

# The parser trafilatura itself is built on, and hands its trees over in. It ships no types.
from lxml.html import fragment_fromstring, tostring  # type: ignore[import-untyped]  # noqa: E402

NOT_A_PAGE = "That address is not a web page."
NO_TEXT = (
    "Munim found too little text on that page to keep. "
    "It may need JavaScript or a sign-in to show it."
)
# Fewer characters than this is a notice ("enable JavaScript", "sign in"), not an article.
FEWEST = 200
# A date is taken only from where a page states it (its head, its address, a time element).
# Left to guess from the text, the date finder turns a bare year, such as a copyright line's,
# into the first of January.
DATES = {"extensive_search": False, "original_date": True, "outputformat": "%Y-%m-%d"}

# trafilatura writes a code block as a <pre> inside a <pre>, indented; the outer one would
# put that indentation into the code.
OUTER_PRE = re.compile(r"<pre>\s*(?=<pre>)|(?<=</pre>)\s*</pre>")

# A tracking pixel. The extractor drops an image's size, so `from_html` could no longer tell.
PIXEL = (
    "//img[" + " or ".join(f"@{side}='{n}'" for side in ("width", "height") for n in "012") + "]"
)


# A writer's small portrait beside their name is the page's furniture, not the article's picture:
# kept, it is drawn across the whole column. Told by the word the web uses for it, on the
# picture or just round it.
AVATAR = "//img[ancestor-or-self::*[position() <= 3][contains(@class, 'avatar')]]"

# Text a page draws with its own line breaks (CSS `white-space: pre-wrap`, by its Tailwind
# class or written on the element: a post of X, a plain-text site). The extractor reads such
# text as one run, so its blank lines are made paragraphs before it sees it.
_KEEPS = " or ".join(
    [
        f"contains(concat(' ', normalize-space(@class), ' '), ' whitespace-{how} ')"
        for how in ("pre-wrap", "pre-line")
    ]
    + [
        f"contains(translate(@style, ' ', ''), 'white-space:{how}')"
        for how in ("pre-wrap", "pre-line")
    ]
)
KEEPS_LINES = f"//*[not(self::pre or self::code or self::textarea)][{_KEEPS}]"
# A line break in the text, not one inside a tag.
LINE = re.compile(r"\n(?![^<]*>)")
BLANK_LINE = re.compile(r"\n(?:[ \t]*\n)+(?![^<]*>)")


def _place(picture: str) -> tuple[str | None, str]:
    """Where a picture is, without the query that says which size or format of it."""
    parts = urlsplit(picture)
    return parts.hostname, parts.path


def _paragraphs(kept: Any) -> None:
    """Rewrites an element whose line breaks are kept as paragraphs, a blank line between each."""
    inner = escape(kept.text or "", quote=False) + "".join(
        tostring(child, encoding="unicode") for child in kept
    )
    if "\n" not in inner.strip():
        return
    parts = [part.strip() for part in BLANK_LINE.split(inner) if part.strip()]
    made = fragment_fromstring(
        "".join(f"<p>{LINE.sub('<br>', part)}</p>" for part in parts), create_parent="div"
    )
    kept.clear(keep_tail=True)
    kept.tag = "div"
    kept.extend(made)


def clean(html: bytes, url: str) -> dict[str, object]:
    """The page's article as an item's fields, without the site's navigation around it."""
    tree = trafilatura.load_html(html)
    if tree is None:
        raise feeds.FeedProblem(NO_TEXT)
    # What a page says to a browser without JavaScript is not its article either.
    for unseen in tree.xpath(PIXEL) + tree.xpath("//noscript"):
        unseen.drop_tree()
    for portrait in tree.xpath(AVATAR):
        portrait.drop_tree()
    for kept in tree.xpath(KEEPS_LINES):
        _paragraphs(kept)
    # Where each picture the page itself shows is, whatever size of it is asked for.
    shown = {_place(urljoin(url, src)) for src in tree.xpath("//img/@src | //img/@data-src") if src}
    # Before the article is taken out: that may change the tree.
    about = trafilatura.extract_metadata(tree, default_url=url, date_config=DATES)
    article = trafilatura.extract(
        tree,
        url=url,
        output_format="html",
        include_links=True,
        include_images=True,
        include_formatting=True,
        include_comments=False,
    )
    found = blocks.from_html(OUTER_PRE.sub("", article or ""), url)
    title = (about.title or url)[:500]
    # The page's own heading is the title again.
    if found and found[0]["type"] == "heading" and blocks.text_of(found[:1]).strip() == title:
        found = found[1:]
    if len(blocks.text_of(found)) < FEWEST:
        raise feeds.FeedProblem(NO_TEXT)
    # An article left with no picture leads with the one its page publishes for link previews,
    # if the page itself shows that picture: then it is the article's own, which the extractor
    # passed over (a post's photo), and not a card drawn for sharing or the site's sign.
    lead = previews.picture_in(html, url)
    if lead and _place(lead) in shown and not any(b["type"] in ("image", "video") for b in found):
        found.insert(0, {"type": "image", "src": lead, "alt": ""})
    try:
        published = datetime.fromisoformat(about.date or "").replace(tzinfo=UTC)
    except ValueError:
        published = timezone.now()
    return {
        "title": title,
        "blocks": found,
        "body": blocks.text_of(found),
        "origin": (about.sitename or urlsplit(url).hostname or "")[:300],
        "sub": (about.author or "")[:100],
        "published_at": published,
    }


def save(address: str, saved: bool = False) -> Item:
    """The page as an item on the Read later list, or among the saved if `saved`. A page already
    here is not fetched again, so its highlights keep their place; it is only put on the list."""
    url = urldefrag(feeds.with_scheme(address)).url
    now = timezone.now()
    item = Item.objects.filter(source=Source.WEB, feed=None, guid=url).first()
    if item is None:
        fetched = feeds.download(url, what="page")
        if fetched is None or "html" not in fetched.content_type:
            raise feeds.FeedProblem(NOT_A_PAGE)
        item = Item(source=Source.WEB, guid=url, url=url, **clean(fetched.content, url))
    if saved:
        item.saved_at = item.saved_at or now
    else:
        item.later_at = item.later_at or now
    item.save()
    return item
