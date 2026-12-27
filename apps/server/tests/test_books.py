import io
import json
import struct
import zipfile
from collections.abc import Callable
from pathlib import Path
from typing import Any

import httpx
import pytest
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import Client

from reader import books
from reader.models import Activity, Book, Bookmark, BookPart

from .conftest import PASSPHRASE, post

PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 40
JPEG = b"\xff\xd8\xff" + b"\0" * 2000
LONG = "All of it was said twice before anyone answered. " * 100

CONTAINER = (
    '<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/book.opf"/></rootfiles></container>'
)
OPF = """<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
<metadata><dc:title>The Slow Clock</dc:title><dc:creator>Ada Finch</dc:creator>
<dc:identifier>urn:isbn:978-0-306-40615-7</dc:identifier><dc:language>en</dc:language></metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>
<item id="front" href="front.xhtml" media-type="application/xhtml+xml"/>
<item id="one" href="text/one%20two.xhtml" media-type="application/xhtml+xml"/>
<item id="notes" href="text/notes.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="nav"/><itemref idref="front"/><itemref idref="one"/>
<itemref idref="notes"/></spine></package>"""
NAV = """<html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
<li><a href="text/one%20two.xhtml#ch1">Chapter One</a><ol>
<li><a href="text/one%20two.xhtml#s1">A small section</a></li></ol></li>
<li><a href="text/one%20two.xhtml#ch2">Chapter Two</a></li>
<li><a href="text/notes.xhtml">Notes</a></li></ol></nav></body></html>"""
ONE = f"""<html><head><title>x</title></head><body>
<p class="big" id="ch1">Chapter One</p>
<p>It <span class="slant">began</span> 😀 late.<a href="notes.xhtml#n1" id="r1">1</a></p>
<hr/><p id="s1">{LONG}</p><img src="../pic.png" alt="A clock"/><img src="https://spy.example/x.png"/>
<hr/><div id="ch2"/><h2>Chapter Two</h2><p>The clock’s hands   <a id="nowhere"></a> stopped.</p>
<p><a href="missing.xhtml">Lost</a> and <a href="https://example.com/">out</a>.</p>
<script>alert(1)</script></body></html>"""
NOTES = (
    '<html><body><p id="n1">1. A note. <a href="one%20two.xhtml#r1">Back</a></p>'
    "<p>Café noir.</p></body></html>"
)


def epub(**changes: str | bytes | None) -> bytes:
    files: dict[str, str | bytes | None] = {
        "META-INF/container.xml": CONTAINER,
        "OEBPS/book.opf": OPF,
        "OEBPS/nav.xhtml": NAV,
        "OEBPS/cover.png": PNG,
        "OEBPS/pic.png": PNG + b"pic",
        "OEBPS/style.css": "/* .no{font-style:italic} */ span.slant, .x { font-style: italic }",
        "OEBPS/front.xhtml": '<html><body><img src="cover.png"/></body></html>',
        "OEBPS/text/one two.xhtml": ONE,
        "OEBPS/text/notes.xhtml": NOTES,
        **{name.replace("__", "/"): data for name, data in changes.items()},
    }
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in files.items():
            if data is not None:
                # With a date of its own: two made a second apart are the same file.
                archive.writestr(zipfile.ZipInfo(name), data, zipfile.ZIP_DEFLATED)
    return out.getvalue()


def send(client: Client, data: bytes, name: str = "slow clock.epub") -> Any:
    return client.post("/api/books", {"file": SimpleUploadedFile(name, data)})


@pytest.fixture
def book(owner_client: Client) -> dict[str, Any]:
    got = send(owner_client, epub())
    assert got.status_code == 201, got.content
    return dict(got.json())


def words(block: dict[str, Any]) -> str:
    return "".join(span["text"] for span in block["spans"])


# --- reading a file


def test_an_epub_is_read_into_parts_with_its_contents(
    owner_client: Client, book: dict[str, Any]
) -> None:
    assert (book["title"], book["author"], book["shelf"]) == ("The Slow Clock", "Ada Finch", "want")
    assert Book.objects.get().isbn == "9780306406157"
    # The cover's own page and the book's own contents are not read as chapters.
    assert [(p["title"], p["begins"]) for p in book["parts"]] == [
        ("Chapter One", True),
        ("Chapter Two", True),
        ("Notes", True),
    ]
    # The section is in the contents, but too near the chapter to begin a page.
    lines = [(line["text"], line["depth"], line["unit"]) for line in book["contents"]]
    assert lines == [
        ("Chapter One", 0, 0),
        ("A small section", 1, 2),
        ("Chapter Two", 0, 3),
        ("Notes", 0, 6),
    ]

    first = owner_client.get(f"/api/books/{book['id']}/parts/0").json()["blocks"]
    # A chapter's name that is only made large by the stylesheet is a heading all the same.
    assert (first[0]["type"], words(first[0])) == ("heading", "Chapter One")
    assert [b["type"] for b in first] == ["heading", "paragraph", "break", "paragraph", "image"]
    spans = first[1]["spans"]
    assert spans[1] == {"text": "began", "marks": ["italic"], "href": None, "to": None}
    # The note's mark leads to the note, by its unit in the whole book.
    assert (spans[-1]["text"], spans[-1]["to"], spans[-1]["href"]) == ("1", 6, None)

    second = owner_client.get(f"/api/books/{book['id']}/parts/1").json()["blocks"]
    assert words(second[1]) == "The clock’s hands stopped."
    lost, _, out, _ = second[2]["spans"]
    assert (lost["href"], lost["to"]) == (None, None)
    assert out["href"] == "https://example.com/"
    notes = owner_client.get(f"/api/books/{book['id']}/parts/2").json()["blocks"]
    assert notes[0]["spans"][-1]["to"] == 1
    assert "\ue000" not in json.dumps([first, second, notes])


def test_letters_are_counted_as_the_browser_counts_them(book: dict[str, Any]) -> None:
    held = Book.objects.get()
    texts = [t for part in held.parts.all() for t in books.units_of(part.blocks)]
    assert held.letters == sum(len(t) for t in texts) + 1  # the face is two
    for part in held.parts.all():
        assert part.start == sum(books.length(t) for t in texts[: part.first])


def test_pictures_come_from_the_file_alone(owner_client: Client, book: dict[str, Any]) -> None:
    first = owner_client.get(f"/api/books/{book['id']}/parts/0").json()["blocks"]
    shown = owner_client.get(first[-1]["src"])
    assert (shown.content, shown["Content-Type"]) == (PNG + b"pic", "image/png")
    assert "sandbox" in shown["Content-Security-Policy"]
    # Only what the text shows can be asked for, and the picture elsewhere was dropped.
    assert owner_client.get(f"/api/books/{book['id']}/images/1").status_code == 404
    assert owner_client.get(book["cover"]).content == PNG


def test_the_contents_of_an_older_epub_are_read_too(owner_client: Client) -> None:
    ncx = """<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
    <navPoint><navLabel><text>Part One</text></navLabel><content src="text/one%20two.xhtml"/>
    <navPoint><navLabel><text>Two</text></navLabel><content src="text/one%20two.xhtml#ch2"/>
    </navPoint></navPoint></navMap></ncx>"""
    opf = OPF.replace(
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        '<item id="nav" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
    ).replace('<itemref idref="nav"/>', "")
    got = send(owner_client, epub(**{"OEBPS__book.opf": opf, "OEBPS__toc.ncx": ncx})).json()
    lines = [(line["text"], line["depth"], line["unit"]) for line in got["contents"]]
    assert lines == [("Part One", 0, 0), ("Two", 1, 3)]


def test_a_book_without_contents_goes_by_its_headings(owner_client: Client) -> None:
    got = send(owner_client, epub(**{"OEBPS__nav.xhtml": "<html><body/></html>"})).json()
    assert got["contents"] == []
    one = ONE.replace('<p class="big" id="ch1">Chapter One</p>', "<h1>Chapter One</h1>")
    changed = {"OEBPS__nav.xhtml": "<html><body/></html>", "OEBPS__text__one two.xhtml": one}
    got = send(owner_client, epub(**changed)).json()
    assert [line["text"] for line in got["contents"]] == ["Chapter One"]


ENCRYPTED = (
    '<encryption><EncryptedData><EncryptionMethod Algorithm="{}"/></EncryptedData></encryption>'
)


def test_a_protected_book_is_refused_but_not_one_with_a_scrambled_font(
    owner_client: Client,
) -> None:
    aes = ENCRYPTED.format("http://www.w3.org/2001/04/xmlenc#aes128-cbc")
    got = send(owner_client, epub(**{"META-INF__encryption.xml": aes}))
    assert (got.status_code, got.json()["detail"]) == (422, books.LOCKED)
    font = ENCRYPTED.format("http://www.idpf.org/2008/embedding")
    assert send(owner_client, epub(**{"META-INF__encryption.xml": font})).status_code == 201


def kindle(locked: int, records: int = 1) -> bytes:
    head = b"Book".ljust(60, b"\0") + b"BOOKMOBI" + b"\0" * 8 + struct.pack(">H", records)
    return head + struct.pack(">L", 100) + b"\0" * 18 + b"\0" * 12 + struct.pack(">H", locked)


@pytest.mark.parametrize(
    ("name", "data", "why"),
    [
        ("letter.txt", b"Dear reader", books.NOT_A_BOOK),
        ("bought.azw", kindle(locked=2), books.LOCKED),
        ("bought.kfx", b"CONT and so on", books.LOCKED),
        ("broken.mobi", kindle(locked=0), books.BROKEN),
        ("short.mobi", (b"x" * 60) + b"BOOKMOBI", books.BROKEN),
        ("broken.epub", b"PK\x03\x04 and nothing", books.BROKEN),
        ("empty.epub", epub(**{"META-INF__container.xml": None}), books.BROKEN),
        ("bad.epub", epub(**{"OEBPS__book.opf": "<package/>"}), books.NO_WORDS),
        (
            "pictures.epub",
            epub(**{"OEBPS__text__one two.xhtml": "<p/>", "OEBPS__text__notes.xhtml": "<p/>"}),
            books.NO_WORDS,
        ),
    ],
)
def test_what_cannot_be_read_is_refused_and_leaves_nothing(
    owner_client: Client, settings: Any, name: str, data: bytes, why: str
) -> None:
    got = send(owner_client, data, name)
    assert (got.status_code, got.json()["detail"]) == (422, why)
    assert Book.objects.count() == 0
    assert list((Path(settings.DATA_DIR) / "books").iterdir()) == []


def test_a_file_that_unpacks_to_too_much_is_refused(
    owner_client: Client, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(books, "MAX_UNPACKED", 10_000)
    assert send(owner_client, epub(OEBPS__zeros=b"0" * 20_000)).status_code == 422
    monkeypatch.undo()
    monkeypatch.setattr(books, "MAX_BYTES", 100)
    assert send(owner_client, epub()).json()["detail"] == books.TOO_LARGE


def test_the_description_cannot_name_another_file(owner_client: Client) -> None:
    opf = OPF.replace(
        '<?xml version="1.0"?>',
        '<!DOCTYPE p [<!ENTITY secret SYSTEM "file:///etc/passwd">]>',
    ).replace("The Slow Clock", "Clock &secret;")
    got = send(owner_client, epub(**{"OEBPS__book.opf": opf}))
    assert "root" not in got.json()["title"]


# --- the shelf


def test_the_same_file_is_on_the_shelf_once(owner_client: Client, book: dict[str, Any]) -> None:
    again = send(owner_client, epub(), "another name.epub")
    assert (again.status_code, again.json()["id"]) == (200, book["id"])
    assert owner_client.get("/api/counts").json()["books"] == 1


def test_shelf_rating_title_and_cover_are_the_owners(
    owner_client: Client, book: dict[str, Any]
) -> None:
    def change(**body: Any) -> Any:
        return owner_client.patch(f"/api/books/{book['id']}", body, content_type="application/json")

    done = change(shelf="done", rating=4).json()
    assert (done["shelf"], done["rating"], done["finished_at"] is None) == ("done", 4, False)
    # Looking something up in a finished book does not begin it again.
    place(owner_client, book["id"], 3, 0)
    assert owner_client.get("/api/books").json()[0]["shelf"] == "done"
    assert change(shelf="reading").json()["finished_at"] is None
    assert change(title="  The Clock ").json()["title"] == "The Clock"
    assert change(cover="").json()["cover"] is None
    assert change(rating=6).status_code == 422
    assert change(title="").status_code == 422


def place(client: Client, book: int, unit: int, char: int) -> Any:
    return client.put(
        f"/api/books/{book}/place", {"unit": unit, "char": char}, content_type="application/json"
    )


def test_a_place_is_kept_and_puts_the_book_among_those_being_read(
    owner_client: Client, book: dict[str, Any]
) -> None:
    start = book["parts"][1]["start"]
    assert place(owner_client, book["id"], 3, 4).json() == {"at": start + 4, "shelf": "reading"}
    kept = owner_client.get(f"/api/books/{book['id']}").json()
    assert (kept["unit"], kept["char"], kept["chapter"]) == (3, 4, "Chapter Two")
    # One past the end is the last there is.
    end = place(owner_client, book["id"], 900, 900).json()
    assert start < end["at"] <= book["letters"]


def test_bookmarks(owner_client: Client, book: dict[str, Any]) -> None:
    where = f"books/{book['id']}/bookmarks"
    post(owner_client, where, {"unit": 4, "char": 4})
    marks = post(owner_client, where, {"unit": 4, "char": 4}).json()
    assert [m["words"][:21] for m in marks] == ["clock’s hands stopped"]
    assert owner_client.delete(f"/api/{where}/{marks[0]['id']}").json() == []


def test_words_are_found_however_they_were_typed(
    owner_client: Client, book: dict[str, Any]
) -> None:
    def look(q: str) -> Any:
        return owner_client.get(f"/api/books/{book['id']}/search", {"q": q}).json()

    (hit,) = look("CLOCK'S hands")
    assert (hit["unit"], hit["words"], hit["before"], hit["chapter"]) == (
        4,
        "clock’s hands",
        "The ",
        "Chapter Two",
    )
    # After the face, which the browser counts as two.
    (late,) = look("late")
    assert (late["start"], late["end"]) == (12, 16)
    # Accents do not matter, and the words are given as they are printed.
    (cafe,) = look("cafe noir")
    assert cafe["words"] == "Café noir"
    assert len(look("twice")) == 100
    assert look("  ") == [] and look("a.b") == []


def test_removing_a_book_takes_its_files(
    owner_client: Client, book: dict[str, Any], settings: Any
) -> None:
    assert owner_client.get(f"/api/books/{book['id']}/file").getvalue() == epub()
    assert owner_client.delete(f"/api/books/{book['id']}").status_code == 204
    assert (Book.objects.count(), BookPart.objects.count()) == (0, 0)
    assert list((Path(settings.DATA_DIR) / "books").iterdir()) == []


def test_books_need_an_open_session(client: Client, owner_client: Client) -> None:
    post(owner_client, "lock")
    assert send(owner_client, epub()).status_code == 423
    assert owner_client.get("/api/books").status_code == 423


def test_books_are_exported_and_deleted_with_everything(
    owner_client: Client, book: dict[str, Any], settings: Any
) -> None:
    post(owner_client, f"books/{book['id']}/bookmarks", {"unit": 0, "char": 0})
    content = b"".join(owner_client.get("/api/export").streaming_content)  # type: ignore[attr-defined]
    archive = zipfile.ZipFile(io.BytesIO(content))
    (line,) = json.loads(archive.read("books.json"))
    assert (line["title"], len(line["bookmarks"])) == ("The Slow Clock", 1)
    assert line["sessions"] == []
    assert archive.read(line["file"]) == epub()
    assert post(owner_client, "delete-all", {"passphrase": PASSPHRASE}).status_code == 204
    assert (Book.objects.count(), Bookmark.objects.count()) == (0, 0)
    assert not (Path(settings.DATA_DIR) / "books").exists()


# --- Open Library

WELLS = {"key": "/works/OL1W", "title": "The slow clock: a novel", "author_name": ["Ada B. Finch"]}


def catalogue(asked: list[str], docs: list[dict[str, Any]]) -> Callable[..., httpx.Response]:
    def answer(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        if request.url.host == "covers.openlibrary.org":
            return httpx.Response(200, content=JPEG, headers={"Content-Type": "image/jpeg"})
        if request.url.path == "/works/OL1W.json":
            about = "A clock.\n\n----------\nSee also: others"
            return httpx.Response(200, json={"description": {"value": about}})
        return httpx.Response(200, json={"docs": docs})

    return answer


def test_details_are_taken_from_the_book_that_is_surely_it(
    owner_client: Client, book: dict[str, Any], web: Any
) -> None:
    asked: list[str] = []
    other = {"key": "/works/OL2W", "title": "The Slow Clock", "author_name": ["Somebody Else"]}
    mine = {**WELLS, "first_publish_year": 1931, "cover_i": 7}
    web(catalogue(asked, [{"key": "nonsense"}, other, mine]))
    got = post(owner_client, f"books/{book['id']}/details").json()
    assert (got["found"], got["year"], got["about"]) == (True, 1931, "A clock.")
    # What the file says of itself stays: its title, its author and its own cover.
    assert (got["title"], got["author"]) == ("The Slow Clock", "Ada Finch")
    assert "/cover/file?" in got["cover"]
    assert [c["cover"] for c in got["covers"]] == ["file", "found", ""]
    assert "isbn=9780306406157" in asked[0]
    assert Activity.objects.get().what == "Open Library: The Slow Clock"


TOLD = """<dc:publisher>Blue Jar Press</dc:publisher>
<dc:description>&lt;p&gt;A clock, and &lt;b&gt;why&lt;/b&gt;.&lt;/p&gt;</dc:description>
<dc:contributor id="t">Noor Vale</dc:contributor><meta refines="#t" property="role">trl</meta>
<dc:creator id="i">Ivo Drew</dc:creator><meta refines="#i" property="role">ill</meta>
<dc:subject>FICTION / Mystery / General</dc:subject><dc:subject>Clocks -- Fiction</dc:subject>
<dc:subject>clocks</dc:subject><dc:subject>nyt:best=2011-01</dc:subject>
<meta property="belongs-to-collection" id="s">The Slow Hours</meta>
<meta refines="#s" property="collection-type">series</meta>
<meta refines="#s" property="group-position">2</meta></metadata>"""


def test_what_a_file_says_of_itself_is_kept(owner_client: Client, web: Any) -> None:
    opf = OPF.replace("</metadata>", TOLD)
    got = send(owner_client, epub(**{"OEBPS__book.opf": opf})).json()
    assert (got["series"], got["series_number"]) == ("The Slow Hours", "2")
    assert (got["publisher"], got["translator"]) == ("Blue Jar Press", "Noor Vale")
    assert (got["about"], got["about_in_file"]) == ("A clock, and why.", True)
    assert got["genres"] == ["Mystery", "Clocks"]
    # Whoever drew the pictures is not an author.
    assert (got["author"], got["isbn"]) == ("Ada Finch", "9780306406157")

    # With no match its own description stays; with one that has another, that is taken.
    web(catalogue([], []))
    assert post(owner_client, f"books/{got['id']}/details").json()["about_in_file"] is True
    web(catalogue([], [WELLS]))
    found = post(owner_client, f"books/{got['id']}/details").json()
    assert (found["about"], found["about_in_file"]) == ("A clock.", False)
    assert found["genres"] == ["Mystery", "Clocks"]


def test_details_are_refreshed_but_not_what_the_owner_put_right(
    owner_client: Client, web: Any
) -> None:
    old = """<meta name="calibre:series" content="Hours"/>
    <meta name="calibre:series_index" content="3.0"/></metadata>"""
    opf = OPF.replace("</metadata>", old)
    book = send(owner_client, epub(**{"OEBPS__book.opf": opf})).json()
    web(catalogue([], [WELLS]))
    post(owner_client, f"books/{book['id']}/details")
    # As a book stands that was added before any of this was read.
    Book.objects.update(series="", series_number="", title="My clock", about="")
    got = post(owner_client, f"books/{book['id']}/details", {"again": True}).json()
    assert (got["series"], got["series_number"], got["title"]) == ("Hours", "3", "My clock")
    # Found again by its number, though its title is another now.
    assert got["about"] == "A clock."

    # Out of reach, what the file says is taken all the same.
    # and what came from Open Library is not lost.
    Book.objects.update(series="")
    web(lambda request: httpx.Response(503))
    assert post(owner_client, f"books/{book['id']}/details", {"again": True}).status_code == 502
    kept = Book.objects.get()
    assert (kept.series, kept.about, kept.about_in_file) == ("Hours", "A clock.", False)


def test_no_sure_match_changes_nothing(
    owner_client: Client, book: dict[str, Any], web: Any
) -> None:
    web(catalogue([], [{**WELLS, "title": "The Slow Cooker"}]))
    got = post(owner_client, f"books/{book['id']}/details").json()
    assert (got["found"], got["year"]) == (False, None)
    web(lambda request: httpx.Response(503))
    assert post(owner_client, f"books/{book['id']}/details").status_code == 502
    assert owner_client.get(f"/api/books/{book['id']}").status_code == 200


def test_the_owner_can_choose_another_match(
    owner_client: Client, book: dict[str, Any], web: Any
) -> None:
    web(catalogue([], [{**WELLS, "cover_i": 7}]))
    (found,) = owner_client.get("/api/books/matches", {"q": "slow clock"}).json()
    assert found["author"] == "Ada B. Finch"
    got = post(owner_client, f"books/{book['id']}/details", {"key": found["key"]}).json()
    assert (got["title"], got["author"]) == ("The slow clock: a novel", "Ada B. Finch")
    assert "/cover/found?" in got["cover"]
    assert owner_client.get(got["cover"]).content == JPEG
    bad = post(owner_client, f"books/{book['id']}/details", {"key": "/works/../x"})
    assert bad.status_code == 422
