"""Books: an EPUB read into the same blocks as every other text, and a Kindle file turned into
an EPUB first.

A book is a stranger's file. Nothing in it is run or drawn as markup, no address in it is ever
fetched, and what it unpacks to is limited. A file sold with copy protection cannot be read, and
is refused with the reason.
"""

import hashlib
import os
import posixpath
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unicodedata
import zipfile
import zlib
from collections.abc import Iterator
from dataclasses import asdict, dataclass, field
from datetime import datetime, timedelta
from itertools import pairwise
from pathlib import Path
from typing import IO, Any, Literal
from urllib.parse import quote, unquote, urldefrag, urljoin, urlsplit

from django.conf import settings
from django.db import transaction
from lxml import etree, html  # type: ignore[import-untyped]

from reader import blocks
from reader.images import ALLOWED_TYPES
from reader.models import Book, BookPart, BookSession

MAX_BYTES = 100_000_000
# What a file may unpack to: a few kilobytes can be made to unpack to any size.
MAX_UNPACKED = 400_000_000
MAX_FILES = 20_000
# One chapter or stylesheet, and one picture.
MAX_TEXT = 20_000_000
MAX_PICTURE = 20_000_000
CONVERT_SECONDS = 120

LOCKED = (
    "This file is copy-protected. It can only be opened by the shop it was bought from, "
    "so Munim cannot read it."
)
NOT_A_BOOK = "This file is not a book Munim can read. It takes EPUB, MOBI and AZW3 files."
BROKEN = "This file is damaged, or is not made as a book of its kind should be."
NO_WORDS = "There is no text in this book. It may be made of pictures of its pages."
TOO_LARGE = "This file is larger than 100 MB."

# A font may be scrambled without the book being protected: these two ways are the format's own.
FONT_ONLY = ("http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC")
PICTURES = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".gif": "image/gif",
    ".webp": "image/webp",
}
# The made-up site a book's own files are at while it is read.
SITE = "https://book.invalid/"
# Chapters are told from smaller headings of the contents by their length: with fewer letters
# than this between two lines of it, those are sections of a chapter.
CHAPTER = 4000
# shortcut: a part longer than this is cut at a paragraph, which then begins a page. Only a book
# in one file with no contents is.
LONGEST_PART = 200_000


class BookProblem(Exception):
    """Why a file cannot be read as a book, in words for the owner."""


def length(text: str) -> int:
    """How long a text is as the browser counts it: places are in UTF-16 units everywhere."""
    return len(text.encode("utf-16-le", "surrogatepass")) // 2


def folder(book: Book) -> Path:
    return Path(settings.DATA_DIR) / "books" / str(book.pk)


# --- the file


def _open(path: Path) -> zipfile.ZipFile:
    """The book's archive, once it is known to be one that may be unpacked."""
    try:
        archive = zipfile.ZipFile(path)
    except (zipfile.BadZipFile, OSError):
        raise BookProblem(BROKEN) from None
    held = archive.infolist()
    if len(held) > MAX_FILES or sum(one.file_size for one in held) > MAX_UNPACKED:
        archive.close()
        raise BookProblem(BROKEN)
    return archive


def _get(archive: zipfile.ZipFile, name: str, limit: int = MAX_TEXT) -> bytes:
    """One file of the book. What it says its size is, is not believed."""
    try:
        with archive.open(name) as file:
            data = file.read(limit + 1)
    # A damaged entry fails in as many ways as there are to pack one.
    except (
        KeyError,
        RuntimeError,
        NotImplementedError,
        OSError,
        EOFError,
        ValueError,
        zlib.error,
        zipfile.BadZipFile,
    ):
        raise BookProblem(BROKEN) from None
    if len(data) > limit:
        raise BookProblem(BROKEN)
    return data


def _xml(data: bytes) -> Any:
    """A file of the book's description. It may name no other file, here or on the web."""
    parser = etree.XMLParser(resolve_entities=False, no_network=True, load_dtd=False, recover=True)
    try:
        tree = etree.fromstring(data, parser)
    except (etree.XMLSyntaxError, ValueError):
        tree = None
    if tree is None:
        raise BookProblem(BROKEN)
    return tree


def _all(tree: Any, name: str) -> list[Any]:
    """The elements of a name, whatever namespace they were put in."""
    return list(tree.xpath("//*[local-name()=$name]", name=name))


def _words(element: Any) -> str:
    return " ".join("".join(element.itertext()).split())


def _protected(archive: zipfile.ZipFile) -> bool:
    names = set(archive.namelist())
    if "META-INF/rights.xml" in names or "META-INF/sinf.xml" in names:
        return True
    if "META-INF/encryption.xml" not in names:
        return False
    tree = _xml(_get(archive, "META-INF/encryption.xml"))
    ways = [one.get("Algorithm") for one in tree.xpath("//*[local-name()='EncryptedData']/*")]
    return any(way and way not in FONT_ONLY for way in ways)


# --- Kindle files

# Run by itself, so that what a damaged or hostile file does to it ends with it.
_CONVERT = "import sys, mobi; print('at:' + mobi.extract(sys.argv[1])[1])"


def _kindle(path: Path, work: Path) -> Path:
    """A Kindle file as an EPUB in `work`."""
    with path.open("rb") as file:
        head = file.read(82)
        if len(head) == 82:
            file.seek(struct.unpack(">L", head[78:82])[0])
        first = file.read(14)
    if len(first) < 14:
        raise BookProblem(BROKEN)
    # Its first record says how it is locked: 0 is not at all.
    if struct.unpack(">H", first[12:14])[0]:
        raise BookProblem(LOCKED)
    try:
        done = subprocess.run(  # noqa: S603  our own words; the file's name is one we made
            [sys.executable, "-c", _CONVERT, str(path)],
            capture_output=True,
            timeout=CONVERT_SECONDS,
            env={**os.environ, "TMPDIR": str(work)},
            check=False,
        )
    except subprocess.TimeoutExpired:
        raise BookProblem(BROKEN) from None
    said = done.stdout.decode(errors="replace").splitlines()
    made = next((Path(line[3:]) for line in said if line.startswith("at:")), None)
    if done.returncode or made is None or not made.is_file():
        raise BookProblem(BROKEN)
    if made.suffix == ".epub":
        return made
    if made.suffix != ".html":
        raise BookProblem(NOT_A_BOOK)
    # An old one comes out as a page with a description beside it: an EPUB but for its wrapping.
    whole = work / "made.epub"
    with zipfile.ZipFile(whole, "w", zipfile.ZIP_DEFLATED) as out:
        out.writestr(
            "META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>',
        )
        for file_ in made.parent.rglob("*"):
            if file_.is_file():
                out.write(file_, file_.relative_to(made.parent).as_posix())
    return whole


# --- the text

# Where a place that is linked to stands in the text, until its unit is known. Letters no text
# may use, and taken out of it first.
_MARK = re.compile("( ?)(?:\ue000[0-9]+\ue001)+( ?)")
_ONE = re.compile("\ue000([0-9]+)\ue001")


class _Pages(blocks._Reader):
    """The same reader as for articles, with what only a book has: places its other pages link
    to, scene breaks, and slanted or bold letters that are set by a stylesheet."""

    def __init__(self, base: str, wanted: dict[str, int], styles: dict[str, str]) -> None:
        super().__init__(base)
        self.wanted = wanted
        self.styles = styles
        self.spans_open: list[str | None] = []

    def _room(self) -> bool:
        return True

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        super().handle_starttag(tag, attrs)
        # Inside a table everything is kept and met again once it has ended.
        if self.held is not None or self.skipping or self.code is not None:
            return
        given = dict(attrs)
        if tag == "span":
            named = (given.get("class") or "").split()
            mark = next((self.styles[name] for name in named if name in self.styles), None)
            if mark:
                self.marks[mark] += 1
            self.spans_open.append(mark)
        elif tag == "hr" and not self.in_cell:
            self.blocks.append({"type": "break"})
        for name in {given.get("id"), given.get("name") if tag == "a" else None}:
            if name and name in self.wanted:
                self._add(f"\ue000{self.wanted[name]}\ue001")

    def handle_endtag(self, tag: str) -> None:
        super().handle_endtag(tag)
        if self.held is not None or self.skipping or self.code is not None:
            return
        if tag == "span" and self.spans_open and (mark := self.spans_open.pop()):
            self.marks[mark] = max(0, self.marks[mark] - 1)


_RULE = re.compile(r"([^{}]+)\{([^{}]*)\}")
_CLASS = re.compile(r"(?:span)?\.([\w-]+)")


def _styles(archive: zipfile.ZipFile) -> dict[str, str]:
    """The classes that make letters slanted or bold: many books set them no other way."""
    found: dict[str, str] = {}
    for name in archive.namelist():
        if not name.lower().endswith(".css"):
            continue
        sheet = re.sub(r"/\*.*?\*/", "", _get(archive, name).decode(errors="replace"), flags=re.S)
        for selectors, rules in _RULE.findall(sheet):
            mark = (
                "italic"
                if re.search(r"font-style\s*:\s*(italic|oblique)", rules)
                else "bold"
                if re.search(r"font-weight\s*:\s*(bold|[6-9]00)", rules)
                else None
            )
            for selector in selectors.split(",") if mark else ():
                if one := _CLASS.fullmatch(selector.strip()):
                    found[one[1]] = str(mark)
    return found


@dataclass
class Line:
    """A line of the contents: its words, its depth, and the place it leads to."""

    text: str
    depth: int
    where: str


@dataclass
class Part:
    blocks: list[dict[str, Any]]
    first: int
    start: int
    title: str = ""
    begins: bool = False


@dataclass
class Read:
    """What a file holds."""

    title: str
    author: str
    isbn: str
    language: str
    parts: list[Part] = field(default_factory=list)
    contents: list[dict[str, Any]] = field(default_factory=list)
    images: list[str] = field(default_factory=list)
    letters: int = 0
    cover: bytes = b""
    told: "Told" = field(default_factory=lambda: Told())


@dataclass
class Told:
    """What a file says of itself beside its title and author. Any of it may be missing."""

    about: str = ""
    series: str = ""
    series_number: str = ""
    publisher: str = ""
    translator: str = ""
    genres: list[str] = field(default_factory=list)


def units_of(found: list[dict[str, Any]]) -> Iterator[str]:
    """The text of each unit of a part, in order."""
    for block in found:
        for run in blocks.runs_of(block):
            yield "".join(span["text"] for span in run)


def _isbn(tree: Any) -> str:
    """Its ISBN, if one of its names is one: the last digit of an ISBN checks the others."""
    for one in _all(tree, "identifier"):
        found = re.sub(r"^urn:isbn:|[\s-]", "", _words(one), flags=re.I).upper()
        if re.fullmatch(r"97[89]\d{10}", found):
            if sum(int(d) * (3 if n % 2 else 1) for n, d in enumerate(found)) % 10 == 0:
                return found
        elif re.fullmatch(r"\d{9}[\dX]", found):
            if sum((10 - n) * (10 if d == "X" else int(d)) for n, d in enumerate(found)) % 11 == 0:
                return found
    return ""


MOST_GENRES = 5
# Said of so many books that it tells nothing.
VAGUE = frozenset(["fiction", "general", "literature", "books", "classic", "classics", "ebook"])


def genres_of(subjects: list[str]) -> list[str]:
    """A few kinds of book out of what a library files it under: "Time travel -- Fiction" is
    "Time travel", and "FICTION / Science Fiction / General" is "Science fiction"."""
    found: dict[str, str] = {}
    for subject in subjects:
        pieces = [one.strip() for one in re.split(r"\s*(?:--|/|;)\s*", subject)]
        shop = "/" in subject
        said = [one for one in pieces if one and not (shop and one.lower() == "general")]
        # A shop goes from the wide to the narrow, and a library from the narrow to the wide.
        word = (said[-1] if shop else said[0]) if said else ""
        if not 2 < len(word) <= 40 or re.search(r"[\d:=()]", word) or word.lower() in VAGUE:
            continue
        found.setdefault(word.lower(), word[0].upper() + word[1:].lower())
    return list(found.values())[:MOST_GENRES]


def _role(opf: Any, one: Any) -> str:
    """What someone did for the book ("aut", "trl"), as either version of the format says it."""
    for name, value in one.attrib.items():
        if etree.QName(name).localname == "role":
            return str(value).lower()
    return _refined(opf, one, "role").lower()


def _refined(opf: Any, one: Any, what: str) -> str:
    """What the description adds about one of its own lines, by that line's id."""
    mine = f"#{one.get('id')}"
    lines = _all(opf, "meta") if one.get("id") else []
    return next(
        (_words(m) for m in lines if m.get("refines") == mine and m.get("property") == what), ""
    )


def _told(opf: Any) -> Told:
    def first(name: str) -> str:
        return next((words for one in _all(opf, name) if (words := _words(one))), "")

    named = {m.get("name"): (m.get("content") or "").strip() for m in _all(opf, "meta")}
    series, number = named.get("calibre:series", ""), named.get("calibre:series_index", "")
    for one in _all(opf, "meta") if not series else ():
        if one.get("property") != "belongs-to-collection":
            continue
        # A set is a box of books; one that does not say which it is, is most often a series.
        if _refined(opf, one, "collection-type") != "set":
            series, number = _words(one), _refined(opf, one, "group-position")
            break
    people = [*_all(opf, "contributor"), *_all(opf, "creator")]
    # It is often HTML, written as text.
    about = blocks.text_of(blocks.from_html(first("description")))
    told = Told(
        about=about.strip()[:5000],
        series=" ".join(series.split())[:300],
        series_number=re.sub(r"\.0+$", "", number)[:10] if series else "",
        publisher=first("publisher")[:300],
        translator=", ".join(_words(one) for one in people if _role(opf, one) == "trl")[:300],
        genres=genres_of([_words(one) for one in _all(opf, "subject")]),
    )
    return told


def _nav(data: bytes, base: str) -> list[Line]:
    """The contents as EPUB 3 writes them: a list of links, with lists in it."""
    tree = html.fromstring(data, parser=html.HTMLParser(encoding="utf-8", no_network=True))
    navs = tree.xpath("//nav[contains(@*[name()='epub:type'], 'toc')]") or tree.xpath("//nav")
    if not navs:
        return []
    return [
        Line(_words(a), len(a.xpath("ancestor::ol")) - 1, urljoin(base, a.get("href")))
        for a in navs[0].xpath(".//li//a[@href]")
    ]


def _ncx(data: bytes, base: str) -> list[Line]:
    """The contents as EPUB 2 and Kindle files write them."""
    lines = []
    for point in _all(_xml(data), "navPoint"):
        text = point.xpath("./*[local-name()='navLabel']")
        where = point.xpath("./*[local-name()='content']/@src")
        if text and where:
            depth = len(point.xpath("ancestor::*[local-name()='navPoint']"))
            lines.append(Line(_words(text[0]), depth, urljoin(base, where[0])))
    return lines


def _same(one: str, other: str) -> bool:
    return blocks._slug(one) == blocks._slug(other) != ""


def _settle(
    found: list[dict[str, Any]], first: int, places: dict[int, int]
) -> list[dict[str, Any]]:
    """Takes the marks of places out of the blocks, noting the unit each stood in, and drops
    what held nothing else."""
    kept: list[dict[str, Any]] = []
    unit = first
    for block in found:
        runs = blocks.runs_of(block)
        held = [_ONE.findall("".join(span["text"] for span in run)) for run in runs]
        clean = []
        for run in runs:
            spans: list[dict[str, Any]] = []
            for span in run:
                text = _MARK.sub(lambda m: m[1] and m[2] or m[1] + m[2], span["text"])
                text = text if spans else text.lstrip(" ")
                if text:
                    spans.append({**span, "text": text})
            clean.append(spans)
        for n, names in enumerate(held):
            for name in names:
                places.setdefault(int(name), unit + n)
        if runs:
            if not any(clean):
                continue
            block = blocks._with_runs(block, clean)
            unit += len(runs)
        elif block["type"] == "break" and kept and kept[-1]["type"] == "break":
            continue
        kept.append(block)
    return kept


def _split(docs: list[list[dict[str, Any]]], starts: set[int]) -> list[Part]:
    """The parts of the book: each of its files, cut again where a chapter begins within one."""
    parts: list[Part] = []
    unit = letters = 0
    for doc in docs:
        part = Part([], unit, letters)
        for block in doc:
            fresh = part.blocks and (unit in starts or letters - part.start > LONGEST_PART)
            # A picture just before a chapter's heading stays where it is: only text is cut at.
            if fresh and blocks.runs_of(block):
                parts.append(part)
                part = Part([], unit, letters)
            part.blocks.append(block)
            for text in units_of([block]):
                unit += 1
                letters += length(text)
        if part.blocks:
            parts.append(part)
    for part in parts:
        # A gap is between two scenes: a page neither begins nor ends with one.
        while part.blocks and part.blocks[-1]["type"] == "break":
            part.blocks.pop()
        while part.blocks and part.blocks[0]["type"] == "break":
            part.blocks.pop(0)
    return [part for part in parts if part.blocks]


def read(path: Path) -> Read:
    """An EPUB's text, contents and description."""
    with _open(path) as archive:
        if _protected(archive):
            raise BookProblem(LOCKED)
        roots = _all(_xml(_get(archive, "META-INF/container.xml")), "rootfile")
        if not roots or not (package := roots[0].get("full-path")):
            raise BookProblem(BROKEN)
        opf = _xml(_get(archive, package))
        names = set(archive.namelist())
        base = SITE + quote(package)

        def named(address: str) -> str:
            """The file inside the book that an address leads to."""
            return posixpath.normpath(unquote(urlsplit(address).path).lstrip("/"))

        files = {
            one.get("id"): (urljoin(base, one.get("href") or ""), one) for one in _all(opf, "item")
        }
        titles = _all(opf, "title")
        # Whoever drew or translated it is not its author, if the file tells them apart.
        everyone = _all(opf, "creator")
        authors = [one for one in everyone if _role(opf, one) in ("", "aut")] or everyone
        spoken = _all(opf, "language")
        got = Read(
            title=(_words(titles[0]) if titles else "")[:500],
            author=", ".join(filter(None, (_words(one) for one in authors[:3])))[:300],
            isbn=_isbn(opf),
            language=(_words(spoken[0]) if spoken else "")[:20],
            told=_told(opf),
        )

        nav = next(
            (at for at, one in files.values() if "nav" in (one.get("properties") or "").split()), ""
        )
        ncx = next(
            (
                at
                for at, one in files.values()
                if one.get("media-type") == "application/x-dtbncx+xml"
            ),
            "",
        )
        lines = _nav(_get(archive, named(nav)), nav) if named(nav) in names else []
        if not lines and named(ncx) in names:
            lines = _ncx(_get(archive, named(ncx)), ncx)

        # The cover: named so by the format's third version, or as its second did.
        named_so = [m.get("content") for m in _all(opf, "meta") if m.get("name") == "cover"]
        cover = next(
            (
                named(at)
                for key, (at, one) in files.items()
                if "cover-image" in (one.get("properties") or "").split() or key in named_so
            ),
            "",
        )
        if cover in names and kind_of(cover):
            got.cover = _get(archive, cover, MAX_PICTURE)

        spine = [
            named(files[ref.get("idref")][0])
            for ref in _all(opf, "itemref")
            if ref.get("idref") in files
        ]
        # Its own page of contents is not read as a chapter: the app has the contents.
        spine = [one for one in dict.fromkeys(spine) if one in names and one != named(nav)]
        pages = {one: _get(archive, one).decode("utf-8", "replace") for one in spine}

        # Every place that anything in the book links to, by a number.
        wanted: dict[str, dict[str, int]] = {one: {} for one in spine}
        numbers: dict[tuple[str, str], int] = {}

        def want(address: str) -> None:
            page, place = urldefrag(address)
            where = (named(page), unquote(place))
            if place and where[0] in wanted and where not in numbers:
                numbers[where] = len(numbers)
                wanted[where[0]][where[1]] = numbers[where]

        for line in lines:
            want(line.where)
        for one, page in pages.items():
            for link in re.findall(r"""href\s*=\s*["']([^"']*#[^"']+)["']""", page):
                try:
                    want(urljoin(SITE + quote(one), link))
                except ValueError:  # not an address at all
                    continue

        styles = _styles(archive)
        places: dict[int, int] = {}
        begins: dict[str, int] = {}
        docs: list[list[dict[str, Any]]] = []
        unit = 0
        for one in spine:
            reader = _Pages(SITE + quote(one), wanted[one], styles)
            reader.feed(re.sub("[\x00\ue000\ue001]", "", pages.pop(one)))
            reader.close()
            reader._read_held()
            while reader.lists:
                reader.handle_endtag("ol" if reader.lists[-1]["ordered"] else "ul")
            reader._flush()
            begins[one] = unit
            doc = _settle(reader.blocks, unit, places)
            doc = [kept for block in doc if (kept := _pictured(block, names, named))]
            # The page that only shows the cover: the shelf has shown it.
            if not docs and [b.get("name") for b in doc] == [cover]:
                continue
            docs.append(doc)
            unit += sum(1 for _ in units_of(doc))

        def unit_of(address: str) -> int | None:
            """The unit an address in the book leads to, if it leads anywhere."""
            page, place = urldefrag(address)
            number = numbers.get((named(page), unquote(place)))
            found = places.get(number) if number is not None else None
            found = begins.get(named(page)) if found is None else found
            return None if found is None or found >= unit else found

        _arrange(got, docs, [(line, unit_of(line.where)) for line in lines])
        for part in got.parts:
            part.blocks = [_linked(block, unit_of) for block in part.blocks]
            for block in part.blocks:
                if block["type"] == "image":
                    got.images.append(block.pop("name"))
                    block["n"] = len(got.images) - 1
        return got


def kind_of(name: str) -> str:
    """The type a picture is served as, by its name, or "" if it is none Munim shows."""
    kind = PICTURES.get(posixpath.splitext(name)[1].lower(), "")
    return kind if kind in ALLOWED_TYPES else ""


def _pictured(block: dict[str, Any], names: set[str], named: Any) -> dict[str, Any] | None:
    """A picture by its name inside the book. One that is elsewhere is dropped: a book must
    not make Munim ask anybody for anything."""
    if block["type"] != "image":
        return block
    inside = block["src"].startswith(SITE)
    name = named(block["src"]) if inside else ""
    if name not in names or not kind_of(name):
        return None
    return {"type": "image", "name": name, "alt": block["alt"]}


def _linked(block: dict[str, Any], unit_of: Any) -> dict[str, Any]:
    """The block with its links within the book leading to units, as a page's own links do."""

    def led(span: dict[str, Any]) -> dict[str, Any]:
        if not (span.get("href") or "").startswith(SITE):
            return span
        rest = {name: value for name, value in span.items() if name != "href"}
        to = unit_of(span["href"])
        return rest if to is None else {**rest, "to": to}

    runs = [[led(span) for span in run] for run in blocks.runs_of(block)]
    return blocks._with_runs(block, runs) if runs else block


def _arrange(
    got: Read, docs: list[list[dict[str, Any]]], lines: list[tuple[Line, int | None]]
) -> None:
    """Cuts the book into parts and gives each its chapter, by the contents."""
    texts = [text for doc in docs for text in units_of(doc)]
    before = [0]
    for text in texts:
        before.append(before[-1] + length(text))
    got.letters = before[-1]
    if not any(text.strip() for text in texts):
        raise BookProblem(NO_WORDS)

    known = [(line, unit) for line, unit in lines if unit is not None and line.text]
    # As deep as the contents go while its lines are still far enough apart to be chapters.
    depth = 0
    for deeper in sorted({line.depth for line, _ in known}):
        count = sum(1 for line, _ in known if line.depth <= deeper)
        if deeper and got.letters / count < CHAPTER:
            break
        depth = deeper
    chapters = {unit: line.text for line, unit in reversed(known) if line.depth <= depth}

    got.parts = _split(docs, set(chapters))
    # A chapter's name is often a plain paragraph made large by the stylesheet.
    for part in got.parts:
        name = chapters.get(part.first)
        for n, block in enumerate(part.blocks[:3]):
            if name and block["type"] == "paragraph" and _same(blocks.text_of([block]), name):
                part.blocks[n] = {"type": "heading", "level": 2, "spans": block["spans"]}
                break
    if not known:
        # No contents: the headings the parts begin with are the next best.
        for part in got.parts:
            head = part.blocks[0]
            if head["type"] == "heading" and (words := " ".join(blocks.text_of([head]).split())):
                known.append((Line(words, 0, ""), part.first))
                chapters[part.first] = words
    title = ""
    for part in got.parts:
        # One with only pictures has the number of the unit after it, and is not its chapter.
        part.begins = part.first in chapters and any(units_of(part.blocks))
        title = part.title = (chapters.get(part.first) or title)[:300]
    got.contents = [
        {"text": line.text[:300], "depth": min(line.depth, 3), "unit": unit, "at": before[unit]}
        for line, unit in known
    ]


# --- the shelf


def add(file: IO[bytes], name: str) -> tuple[Book, bool]:
    """Puts a file on the shelf, and says whether it is new there."""
    name = posixpath.basename(name.replace("\\", "/")).replace("\x00", "")[-300:] or "book"
    root = Path(settings.DATA_DIR) / "books"
    root.mkdir(parents=True, exist_ok=True)
    # Beside where it will stay, so that moving it there copies nothing.
    with tempfile.TemporaryDirectory(dir=root, prefix="new-") as made:
        work = Path(made)
        # A name of ours: the converter tells kinds apart by it, and the owner's could be anything.
        source = work / "original"
        key = hashlib.sha256()
        size = 0
        with source.open("wb") as out:
            while chunk := file.read(1 << 20):
                size += len(chunk)
                if size > MAX_BYTES:
                    raise BookProblem(TOO_LARGE)
                key.update(chunk)
                out.write(chunk)
        if there := Book.objects.filter(key=key.hexdigest()).first():
            return there, False

        with source.open("rb") as opened:
            head = opened.read(68)
        ending = posixpath.splitext(name)[1].lower()
        if head[:4] == b"PK\x03\x04":
            kind, epub = "EPUB", source
        elif head[60:68] == b"BOOKMOBI":
            kind = "AZW3" if ending in (".azw3", ".azw") else "MOBI"
            epub = _kindle(source, work)
        elif ending in (".azw", ".azw3", ".kfx", ".azw8"):
            # What Amazon's shop sends today is another kind of file, always locked.
            raise BookProblem(LOCKED)
        else:
            raise BookProblem(NOT_A_BOOK)
        got = read(epub)

        with transaction.atomic():
            book, new = Book.objects.get_or_create(
                key=key.hexdigest(),
                defaults={
                    "title": got.title or posixpath.splitext(name)[0],
                    "author": got.author,
                    "isbn": got.isbn,
                    "language": got.language,
                    "about_in_file": bool(got.told.about),
                    **asdict(got.told),
                    "name": name,
                    "format": kind,
                    "size": size,
                    "cover": Book.Cover.FILE if got.cover else Book.Cover.DRAWN,
                    "contents": got.contents,
                    "images": got.images,
                    "letters": got.letters,
                },
            )
            if not new:  # the same file, sent twice at once
                return book, False
            BookPart.objects.bulk_create(
                [
                    BookPart(
                        book=book,
                        n=n,
                        title=part.title,
                        begins=part.begins,
                        first=part.first,
                        start=part.start,
                        blocks=part.blocks,
                    )
                    for n, part in enumerate(got.parts)
                ],
                batch_size=50,
            )
            place = folder(book)
            shutil.rmtree(place, ignore_errors=True)
            place.mkdir()
            os.replace(source, place / "original")
            if epub != source:
                os.replace(epub, place / "book.epub")
            if got.cover:
                (place / "cover-file").write_bytes(got.cover)
        return book, True


def read_again(book: Book) -> None:
    """Takes from the kept file what it says of itself: for a book added before Munim read as
    much, or one whose details were changed. Its title and author are left as they are, since
    the owner may have put them right."""
    place = folder(book)
    made = place / "book.epub"
    with _open(made if made.exists() else place / "original") as archive:
        roots = _all(_xml(_get(archive, "META-INF/container.xml")), "rootfile")
        told = _told(_xml(_get(archive, roots[0].get("full-path") if roots else "")))
    # What the file does not say stays as it is, and so does a description from Open Library:
    # asked again it may be out of reach, and a refresh must not leave a book with less.
    given = {name: value for name, value in asdict(told).items() if value}
    if book.about and not book.about_in_file:
        given.pop("about", None)
    for name, value in given.items():
        setattr(book, name, value)
    book.about_in_file = book.about_in_file or "about" in given
    book.save(update_fields=[*given, "about_in_file"])


def remove(book: Book) -> None:
    place = folder(book)
    book.delete()
    shutil.rmtree(place, ignore_errors=True)


def picture(book: Book, n: int) -> tuple[bytes, str]:
    """One of the book's pictures, out of its file. Only one its text shows can be asked for."""
    if not 0 <= n < len(book.images):
        raise BookProblem("There is no such picture.")
    place = folder(book)
    made = place / "book.epub"
    with _open(made if made.exists() else place / "original") as archive:
        name = book.images[n]
        return _get(archive, name, MAX_PICTURE), kind_of(name)


# --- places and words in it


def place_of(book: Book, unit: int, char: int) -> tuple[int, int, int, str]:
    """A place that is really in the book: the unit, the character in it, the letters before
    it, and the words that begin there."""
    part = book.parts.filter(first__lte=unit).last() or book.parts.first()
    if part is None:
        raise BookProblem(NO_WORDS)
    at, now = part.start, part.first
    texts = list(units_of(part.blocks))
    for n, text in enumerate(texts):
        if part.first + n == unit or n == len(texts) - 1:
            now = part.first + n
            char = min(char, length(text)) if now == unit else 0
            wide = text.encode("utf-16-le", "surrogatepass")
            rest = wide[char * 2 :].decode("utf-16-le", "replace")
            words = " ".join(" ".join([rest, *texts[n + 1 : n + 6]]).split())
            return now, char, at + char, words[:120]
        at += length(text)
    return part.first, 0, part.start, ""


# After so many seconds on one page the owner has gone, and what follows is another session.
IDLE = 300
# Letters a second no one reads at: about 1,600 words a minute. Pages passed faster are leafed
# through.
LEAFING = 150
# Letters a second at 230 words a minute, as `book.ts` reckons the time left.
USUAL = 1311 / 60
# A look at a page that is shorter than this begins no session.
GLANCE = 30


def _joined(pieces: list[list[int]]) -> list[list[int]]:
    """The same letters with what overlaps or touches made one."""
    done: list[list[int]] = []
    for start, end in sorted(pieces):
        if done and start <= done[-1][1]:
            done[-1][1] = max(done[-1][1], end)
        else:
            done.append([start, end])
    return done


def count_page(book: Book, seconds: int, start: int, end: int, now: datetime) -> None:
    """Counts a page the owner has just left: how long it was in view, and the letters read on
    it, which are none if they went elsewhere from it."""
    end = min(end, book.letters)
    letters = max(0, end - start)
    if letters > seconds * LEAFING:
        return
    gone = seconds > IDLE
    if gone:
        # Left open. What was read on it counts for the time that usually takes.
        seconds = round(letters / USUAL)
    if not seconds:
        return
    with transaction.atomic():
        # One at a time: two pages can be told of at once.
        Book.objects.select_for_update().get(pk=book.pk)
        began = now - timedelta(seconds=seconds)
        session = book.sessions.last()
        if (
            session is None
            or session.plain is not None
            or gone
            or began - session.ended_at > timedelta(seconds=IDLE)
        ):
            if not letters and seconds < GLANCE:
                return
            session = BookSession(book=book, began_at=began)
        session.ended_at = now
        session.seconds += seconds
        if letters:
            _add(session, start, end)
        session.save()


def _add(session: BookSession, start: int, end: int) -> None:
    session.pieces = _joined([*session.pieces, [start, end]])
    session.letters = sum(b - a for a, b in session.pieces)


def count_listened(
    book: Book, seconds: int, start: int, end: int, speed: float, now: datetime
) -> None:
    """Counts what was read aloud to the owner: how long it played, and the letters that were
    said. It is a session of its own: a voice has its own pace, and says nothing of theirs."""
    end = min(end, book.letters)
    if not seconds or end <= start:
        return
    with transaction.atomic():
        Book.objects.select_for_update().get(pk=book.pk)
        began = now - timedelta(seconds=seconds)
        session = book.sessions.last()
        if (
            session is None
            or session.plain is None
            or began - session.ended_at > timedelta(seconds=IDLE)
        ):
            session = BookSession(book=book, began_at=began, plain=0)
        session.ended_at = now
        session.seconds += seconds
        session.plain = (session.plain or 0) + round(seconds * speed)
        _add(session, start, end)
        session.save()


# How much of a book a sitting may be given: half of each length Today can ask for, in minutes
# (`sitting.ts`). A sitting shorter than ten has no room for one.
HALVES = [minutes / 2 for minutes in range(10, 61, 5)]
# A chapter that ends sooner than this is too little to sit down for.
SHORTEST = 3


@dataclass
class Stop:
    """A place in a book to read to from where the owner is."""

    minutes: int
    to: int
    # What ends there, and the name of the chapter if it is one.
    ends: Literal["book", "chapter", "page"]
    chapter: str = ""


def stops(book: Book) -> list[Stop]:
    """How far to read in each of `HALVES`: to the end of the last chapter that ends in that
    time, or else of a paragraph."""
    minute = USUAL * 60
    parts = list(book.parts.values("title", "begins", "start"))
    # Where each chapter ends, and its name.
    names = [part for part in parts if part["begins"]]
    ends = [(after["start"], one["title"]) for one, after in pairwise(names)]
    if names:
        ends.append((book.letters, names[-1]["title"]))
    # Where each paragraph ends, as far as the longest of them reaches.
    far = book.at + int(HALVES[-1] * minute)
    paragraphs: list[int] = []
    for part in book.parts.filter(start__lte=far).order_by("n"):
        at = part.start
        for text in units_of(part.blocks):
            at += length(text)
            if book.at < at <= far:
                paragraphs.append(at)

    found = []
    for half in HALVES:
        # Half a minute over is still about as long as was asked for.
        near = [
            one for one in ends if SHORTEST * minute <= one[0] - book.at <= (half + 0.5) * minute
        ]
        to, chapter = near[-1] if near else (0, "")
        if not near:
            upto = int(book.at + half * minute)
            # One paragraph longer than the time is left in the middle.
            to = max((at for at in paragraphs if at <= upto), default=min(upto, book.letters))
        kind: Literal["book", "chapter", "page"] = "chapter" if near else "page"
        if to >= book.letters:
            to, kind = book.letters, "book"
        minutes = max(1, int((to - book.at) / minute + 0.5))
        found.append(Stop(minutes=minutes, to=to, ends=kind, chapter=chapter))
    return found


MOST_FOUND = 200
# Letters to a page. The web app counts pages the same way (`book.ts`).
PAGE = 1500


def page(at: int) -> int:
    return at // PAGE + 1


def bare(text: str) -> str:
    """The text without its accents, letter for letter, so that places in it are the same."""
    if text.isascii():
        return text
    return "".join(unicodedata.normalize("NFD", letter)[0] for letter in text)


def pattern_of(words: str) -> re.Pattern[str]:
    """What finds the words in a text made `_bare`, however they were typed."""
    # An apostrophe is typed straight and printed curled, as quotation marks are, and few type
    # the accent of "Natásha".
    pattern = re.escape(bare(" ".join(words.split())))
    for straight, curled in (("'", "['‘’]"), ('"', '["“”]')):
        pattern = pattern.replace(straight, curled)
    return re.compile(pattern.replace(r"\ ", r"\s+"), re.IGNORECASE)


def search(book: Book, words: str) -> list[dict[str, Any]]:
    """Where the words are in the book, in order, each with a little of the text round it."""
    look = pattern_of(words)
    found: list[dict[str, Any]] = []
    for part in book.parts.iterator(chunk_size=10):
        at = part.start
        for n, text in enumerate(units_of(part.blocks)):
            for hit in look.finditer(bare(text)):
                start = length(text[: hit.start()])
                before = text[max(0, hit.start() - 50) : hit.start()]
                found.append(
                    {
                        "unit": part.first + n,
                        "start": start,
                        "end": start + length(text[hit.start() : hit.end()]),
                        "at": at + start,
                        "chapter": part.title,
                        "before": ("…" if hit.start() > 50 else "") + before,
                        "words": text[hit.start() : hit.end()],
                        "after": text[hit.end() : hit.end() + 90],
                    }
                )
                if len(found) == MOST_FOUND:
                    return found
            at += length(text)
    return found
