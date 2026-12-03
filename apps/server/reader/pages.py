"""A web page the owner saves by its address: fetched once, cleaned down to its article and
kept as an item. Only ever the page the owner pasted: nothing here follows a link or crawls."""

import re
import warnings
from datetime import UTC, datetime
from urllib.parse import urldefrag, urlsplit

from django.utils import timezone

from . import blocks, feeds
from .models import Item, Source

with warnings.catch_warnings():
    # Its own downloader, which Munim never uses, warns that it has no SOCKS support.
    warnings.simplefilter("ignore")
    # "as": reader/newsletters.py uses it from here, so it is not imported twice.
    import trafilatura as trafilatura

NOT_A_PAGE = "That address is not a web page."
NO_TEXT = "Munim found no text on that page. It may need JavaScript or a sign-in to show it."

# trafilatura writes a code block as a <pre> inside a <pre>, indented; the outer one would
# put that indentation into the code.
OUTER_PRE = re.compile(r"<pre>\s*(?=<pre>)|(?<=</pre>)\s*</pre>")

# A tracking pixel. The extractor drops an image's size, so `from_html` could no longer tell.
PIXEL = (
    "//img[" + " or ".join(f"@{side}='{n}'" for side in ("width", "height") for n in "012") + "]"
)


def clean(html: bytes, url: str) -> dict[str, object]:
    """The page's article as an item's fields, without the site's navigation around it."""
    tree = trafilatura.load_html(html)
    if tree is None:
        raise feeds.FeedProblem(NO_TEXT)
    for pixel in tree.xpath(PIXEL):
        pixel.drop_tree()
    # Before the article is taken out: that may change the tree.
    about = trafilatura.extract_metadata(tree, default_url=url)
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
    if not found:
        raise feeds.FeedProblem(NO_TEXT)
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


def save(address: str) -> Item:
    """The page as an item on the Read later list. A page already here is not fetched again,
    so its highlights keep their place; it is only put back on the list."""
    url = urldefrag(address.strip()).url
    now = timezone.now()
    item = Item.objects.filter(source=Source.WEB, feed=None, guid=url).first()
    if item is None:
        fetched = feeds.download(url, what="page")
        if fetched is None or "html" not in fetched.content_type:
            raise feeds.FeedProblem(NOT_A_PAGE)
        item = Item(source=Source.WEB, guid=url, url=url, **clean(fetched.content, url))
    item.later_at = item.later_at or now
    item.save()
    return item
