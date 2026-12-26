"""A web page the owner saves by its address: fetched once, cleaned down to its article and
kept as an item. Only ever the page the owner pasted: nothing here follows a link or crawls."""

import re
import secrets
import time
import warnings
from datetime import UTC, datetime
from functools import lru_cache
from html import escape
from pathlib import Path
from typing import Any
from urllib.parse import urldefrag, urljoin, urlsplit

from django.conf import settings
from django.utils import timezone

from . import blocks, feeds, images, previews
from .models import Item, Source, Worth

with warnings.catch_warnings():
    # Its own downloader, which Munim never uses, warns that it has no SOCKS support.
    warnings.simplefilter("ignore")
    # "as": reader/newsletters.py uses it from here, so it is not imported twice.
    import trafilatura as trafilatura

# The parser trafilatura itself is built on, and hands its trees over in. It ships no types.
from lxml.html import fragment_fromstring, tostring  # type: ignore[import-untyped]  # noqa: E402

NOT_A_PAGE = "That address is not a web page."
NO_TEXT = (
    "Munim found too little text on that page. It may need JavaScript or a sign-in to show it."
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
# It writes code in the middle of a sentence as a <pre> too, which would stand as a block of
# its own and cut the sentence in pieces (found 2026-12-07 on a page that names its fields).
# A paragraph or a list item, what it holds of such code, and the code: one line, no markup.
IN_A_LINE = re.compile(r"<(p|li)>((?:(?!</?(?:p|li)>).)*)</\1>", re.DOTALL)
CODE_IN_A_LINE = re.compile(r"<pre>([^<\n]*)</pre>")


# A footnote's mark that the extractor left outside the paragraph it stands in, which it does
# when the page sets the mark in a colour of its own: a link of a character or three, with the
# words after it up to the next paragraph. It is put back at the paragraph's end, so the mark
# is not a line by itself (found in a preview, 2026-12-08).
STRANDED = re.compile(r"</p>\s*(<a\b[^>]*>[^<]{1,3}</a>[^<]*)")


def _code_in_lines(article: str) -> str:
    """The article with code that is part of a sentence marked as such, not set out as a block.
    Code that is the whole of its paragraph is a block, and stays one."""

    def line(found: re.Match[str]) -> str:
        tag, inside = found.group(1), found.group(2)
        if not CODE_IN_A_LINE.sub("", inside).strip():
            return found.group(0)
        return f"<{tag}>{CODE_IN_A_LINE.sub(r'<code>\1</code>', inside)}</{tag}>"

    return IN_A_LINE.sub(line, article)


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


# How a list's item begins when it is written as plain text: "1. " or "2) ", or a dash, a
# bullet or a star.
BULLET = re.compile(r"[-\u2022*]\s+")
MARKED = re.compile(r"(?:\d{1,3}[.)]|[-\u2022*])\s+")


def _numbered(n: int) -> re.Pattern[str]:
    return re.compile(rf"{n}[.)]\s+")


def _split(part: str) -> list[str]:
    """A paragraph, or its lines apart if two or more of them begin as a list's items do: a
    list written on lines that follow one another. A line that does not begin so stays with
    the item above it."""
    lines = [line.strip() for line in LINE.split(part.strip())]
    if sum(1 for line in lines if MARKED.match(line)) < 2:
        return [part.strip()]
    parts: list[str] = []
    for line in lines:
        if MARKED.match(line) or not parts:
            parts.append(line)
        else:
            parts[-1] += "\n" + line
    return parts


# How many plain paragraphs a numbered item may have under it before the next number.
MOST_UNDER = 3


def _items(parts: list[str], at: int) -> tuple[str, list[str], int]:
    """The list that begins at a paragraph, if one does: its tag, its items without the numbers
    or bullets they were written with, and how many paragraphs it takes up. A list is two or
    more paragraphs numbered from one, or each begun with a bullet. A plain paragraph between
    one number and the next belongs to the item above it, and is kept in it."""
    items: list[str] = []
    end = at
    while end < len(parts) and (begun := BULLET.match(parts[end])):
        items.append(parts[end][begun.end() :])
        end += 1
    if len(items) > 1:
        return "ul", items, end - at
    items, end = [], at
    while True:
        # The next number, here or a few paragraphs on.
        ahead = range(end, min(end + (MOST_UNDER + 1 if items else 1), len(parts)))
        found = next((k for k in ahead if _numbered(len(items) + 1).match(parts[k])), None)
        if found is None:
            break
        if items:
            # On lines of its own: the extractor keeps one line break in an item, never two.
            items[-1] = "\n".join([items[-1], *parts[end:found]])
        items.append(_numbered(len(items) + 1).sub("", parts[found], count=1))
        end = found + 1
    return "ol", items, end - at


def _written(parts: list[str]) -> str:
    """The paragraphs as HTML, with the lists among them as lists."""
    made: list[str] = []
    at = 0
    while at < len(parts):
        tag, items, taken = _items(parts, at)
        if len(items) > 1:
            listed = "".join(f"<li>{LINE.sub('<br>', item)}</li>" for item in items)
            made.append(f"<{tag}>{listed}</{tag}>")
            at += taken
        else:
            made.append(f"<p>{LINE.sub('<br>', parts[at])}</p>")
            at += 1
    return "".join(made)


def _paragraphs(kept: Any) -> None:
    """Rewrites an element whose line breaks are kept as paragraphs, a blank line between each,
    and as lists where it writes them."""
    inner = escape(kept.text or "", quote=False) + "".join(
        tostring(child, encoding="unicode") for child in kept
    )
    if "\n" not in inner.strip():
        return
    parts = [one for part in BLANK_LINE.split(inner) if part.strip() for one in _split(part)]
    made = fragment_fromstring(_written(parts), create_parent="div")
    kept.clear(keep_tail=True)
    kept.tag = "div"
    kept.extend(made)


def _hold_tables(tree: Any, url: str, leave: frozenset[int]) -> dict[str, tuple[int, list[Any]]]:
    """Takes each table of words out of the page and leaves a paragraph of one made-up word
    where it stood. The extractor gives a table's cells back as loose paragraphs on many
    pages, so the table is read here and put back in that word's place afterwards. Returns
    the tables by their words: which table of the page it is, and its blocks."""
    held: dict[str, tuple[int, list[Any]]] = {}
    for n, table in enumerate(tree.xpath("//table[not(ancestor::table)]")):
        if n in leave or table.getparent() is None:
            continue
        made = blocks.from_html(tostring(table, encoding="unicode", with_tail=False), url)
        if sum(1 for block in made if block["type"] == "table") != 1:
            # It lays the page out: the extractor reads it as it reads the rest.
            continue
        word = f"munimtable{n}x{secrets.token_hex(6)}"
        place = fragment_fromstring(f"<p>{word}</p>")
        place.tail = table.tail
        table.getparent().replace(table, place)
        held[word] = (n, made)
    return held


def _written_out(article: str) -> str:
    """The extractor's article with what it gets wrong put right, before it is made blocks."""
    return _code_in_lines(STRANDED.sub(r"\1</p>", OUTER_PRE.sub("", article)))


def clean(html: bytes, url: str, leave: frozenset[int] = frozenset()) -> dict[str, object]:
    """The page's article as an item's fields, without the site's navigation around it. `leave`
    is the tables of the page not to keep as tables (see below)."""
    tree = trafilatura.load_html(html)
    if tree is None:
        raise feeds.FeedProblem(NO_TEXT)
    # What a page says to a browser without JavaScript is not its article either.
    # Nor is a picture with places in it to press: that is the site's menu, drawn.
    for unseen in tree.xpath(PIXEL) + tree.xpath("//noscript") + tree.xpath("//img[@usemap]"):
        unseen.drop_tree()
    for portrait in tree.xpath(AVATAR):
        portrait.drop_tree()
    for kept in tree.xpath(KEEPS_LINES):
        _paragraphs(kept)
    tables = _hold_tables(tree, url, leave)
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
    found = []
    lost = set(tables)
    for block in blocks.from_html(_written_out(article or ""), url):
        word = blocks.text_of([block]).strip() if block["type"] == "paragraph" else ""
        if word in tables:
            lost.discard(word)
            found.extend(tables[word][1])
        else:
            found.append(block)
    if lost:
        # A table whose place did not come back whole is outside the article, or was run into
        # the words round it. The page is read again with those left to the extractor, so that
        # a table in the article is at worst what it was before, and never missing.
        return clean(html, url, leave | {tables[word][0] for word in lost})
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


# How long a page that was only previewed is held, so that keeping it fetches nothing again.
HELD_SECONDS = 24 * 60 * 60


def _held(url: str) -> Path:
    # Under images/, so that deleting everything removes these too.
    return Path(settings.DATA_DIR) / "images" / "previews" / images.name_of(url)


def held(url: str) -> bool:
    """Whether the page at this address was previewed within the day, and is still held."""
    place = _held(url)
    return place.exists() and time.time() - place.stat().st_mtime < HELD_SECONDS


def forget() -> None:
    """Drops the previewed pages nobody kept within the day."""
    for place in (Path(settings.DATA_DIR) / "images" / "previews").glob("*/*"):
        if time.time() - place.stat().st_mtime >= HELD_SECONDS:
            place.unlink(missing_ok=True)


def _page(url: str, hold: bool) -> bytes:
    """The page at this address: as it was fetched for a preview, if that is still held, or
    fetched now, and held if this is a preview."""
    if held(url):
        return _held(url).read_bytes()
    fetched = feeds.download(url, what="page")
    if fetched is None or "html" not in fetched.content_type:
        raise feeds.FeedProblem(NOT_A_PAGE)
    if hold:
        images.put(_held(url), fetched.content)
    return fetched.content


def address_of(address: str) -> str:
    """The address a page is known by: with its scheme, without the place in it."""
    return urldefrag(feeds.with_scheme(address)).url


def kept(url: str) -> Item | None:
    """The page at this address as the item it was kept as, if it was."""
    return Item.objects.filter(source=Source.WEB, feed=None, guid=url).first()


@lru_cache(maxsize=16)
def _pictures(url: str, written: float) -> tuple[str, ...]:
    # By when the page was written, so that one previewed afresh is read afresh.
    try:
        found: Any = clean(_held(url).read_bytes(), url)["blocks"]
    except feeds.FeedProblem:
        return ()
    return tuple(str(block["src"]) for block in found if block["type"] in ("image", "video"))


def pictures(url: str) -> tuple[str, ...]:
    """Where the pictures of a previewed page are, in their order. Only of a page that is held:
    a picture of it is served for as long as the page is, and of no other page."""
    return _pictures(url, _held(url).stat().st_mtime) if held(url) else ()


def read(address: str, hold: bool = False) -> Item:
    """The page as an item: the one already here, which is not fetched again, so its highlights
    keep their place, or a new one that is not stored yet. `hold` is a preview (owner's request,
    2026-12-07): the page is shown before it is kept or not, and what was fetched is held for a
    day, so that keeping it afterwards asks its site for nothing more."""
    url = address_of(address)
    return kept(url) or Item(source=Source.WEB, guid=url, url=url, **clean(_page(url, hold), url))


def save(address: str, saved: bool = False) -> Item:
    """The page as an item on the Read later list, or among the saved if `saved`. A page already
    here is only put on the list."""
    now = timezone.now()
    item = read(address)
    if saved:
        item.saved_at = item.saved_at or now
    else:
        item.later_at = item.later_at or now
    item.save()
    if not Worth.objects.filter(item=item).exists():
        # What a model said of it in its preview was paid for once, and stays with it.
        Worth.objects.filter(url=item.guid, item=None).update(item=item)
    return item
