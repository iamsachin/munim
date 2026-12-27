"""Books that come by mail: whose mail is read, and what becomes of what is attached."""

from typing import Any

import httpx
import pytest
from django.test import Client

from reader import book_mail, newsletters
from reader.models import Book, BookMail, Item

from .test_books import epub

ADDRESS = "book@news.example"
ME = "me@home.example"


@pytest.fixture
def post_box(web: Any, settings: Any, tmp_path: Any) -> dict[str, Any]:
    """Stands in for Resend. `inbox` is what has arrived, oldest first; `files` what is attached,
    by its id; `asked` the paths asked for."""
    settings.RESEND_KEY, settings.BOOK_ADDRESS = "re_test_key", ADDRESS
    settings.BOOK_SENDERS, settings.DATA_DIR = [ME], str(tmp_path)
    state: dict[str, Any] = {"inbox": [], "files": {}, "asked": [], "status": 200}

    def handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        state["asked"].append(f"{request.url.host}{path}")
        if request.url.host == "files.example":
            # Signed by itself: the key is for Resend alone.
            assert "Authorization" not in request.headers
            return httpx.Response(200, content=state["files"][path.strip("/")])
        if request.url.host == "openlibrary.org":
            return httpx.Response(503)
        if state["status"] != 200:
            return httpx.Response(state["status"], json={})
        if path == "/emails/receiving":
            assert request.url.params["to"] == ADDRESS
            listed = [{"id": m["id"], "from": m["from"]} for m in reversed(state["inbox"])]
            return httpx.Response(200, json={"has_more": False, "data": listed})
        if "/attachments/" in path:
            url = f"https://files.example/{path.rsplit('/', 1)[1]}"
            return httpx.Response(200, json={"download_url": url})
        wanted = path.rsplit("/", 1)[1]
        return httpx.Response(200, json=next(m for m in state["inbox"] if m["id"] == wanted))

    web(handler)
    return state


def mail(state: dict[str, Any], id: str, *files: tuple[str, bytes], **more: Any) -> None:
    attachments = []
    for n, (name, content) in enumerate(files):
        state["files"][f"{id}-{n}"] = content
        attachments.append({"id": f"{id}-{n}", "filename": name, "size": len(content)})
    sent = {
        "id": id,
        "from": ME,
        "attachments": attachments,
        "authentication": {"spf": "pass", "dkim": "pass", "dmarc": "pass"},
        **more,
    }
    state["inbox"].append(sent)


@pytest.mark.django_db
def test_a_mailed_book_is_put_on_the_shelf_once(post_box: dict[str, Any]) -> None:
    mail(post_box, "a", ("Slow clock.EPUB", epub()), ("notes.txt", b"x"), **{"from": f"Me <{ME}>"})
    book_mail.collect()
    book = Book.objects.get()
    # Open Library could not be asked: it is there all the same.
    assert (book.title, book.mailed, book.shelf) == ("The Slow Clock", True, "want")
    assert not any("a-1" in path for path in post_box["asked"])
    # It is not a newsletter.
    assert not Item.objects.exists()

    # Nothing new: only the list is asked for. The same file mailed again is the same book.
    post_box["asked"].clear()
    book_mail.collect()
    assert post_box["asked"] == ["api.resend.com/emails/receiving"]
    mail(post_box, "b", ("again.epub", epub()))
    book_mail.collect()
    assert Book.objects.count() == 1
    assert BookMail.objects.get().problem == ""


@pytest.mark.django_db
@pytest.mark.parametrize(
    ("verdicts", "taken"),
    [
        ({"spf": "pass", "dkim": "pass", "dmarc": "gray"}, True),
        ({"spf": "pass", "dkim": "gray", "dmarc": "pass"}, True),
        # SPF by itself is of the server that sent it, not of the name in the From line.
        ({"spf": "pass", "dkim": "gray", "dmarc": "gray"}, False),
        ({"spf": "pass", "dkim": "pass", "dmarc": "fail"}, False),
        ({"spf": "unknown", "dkim": "processing_failed", "dmarc": "unknown"}, False),
        (None, False),
    ],
)
def test_mail_in_the_owners_name_must_be_theirs(
    post_box: dict[str, Any], verdicts: dict[str, str] | None, taken: bool
) -> None:
    mail(post_box, "a", ("a.epub", epub()), authentication=verdicts)
    book_mail.collect()
    assert Book.objects.exists() is taken
    assert ("could not be verified" in BookMail.objects.get().problem) is not taken
    assert any("files.example" in path for path in post_box["asked"]) is taken


@pytest.mark.django_db
def test_a_strangers_mail_is_never_retrieved(post_box: dict[str, Any]) -> None:
    mail(post_box, "a", ("a.epub", epub()), **{"from": f'"{ME}" <spam@far.example>'})
    book_mail.collect()
    assert post_box["asked"] == ["api.resend.com/emails/receiving"]
    # Nor is anything said of it: a stranger could fill the screen.
    state = BookMail.objects.get()
    assert (state.cursor, state.problem) == ("a", "")


@pytest.mark.django_db
def test_what_went_wrong_is_said_and_does_not_stop_the_next(
    owner_client: Client, post_box: dict[str, Any]
) -> None:
    def said() -> str:
        return str(owner_client.get("/api/books/mail").json()["problem"])

    mail(post_box, "a", ("letter.epub", b"not a book"))
    book_mail.collect()
    assert said().startswith("letter.epub: ")
    mail(post_box, "b", ("cat.jpg", b"x"))
    book_mail.collect()
    assert "no EPUB, MOBI or AZW3" in said()
    mail(post_box, "c", ("good.epub", epub()))
    book_mail.collect()
    assert said() == ""
    assert Book.objects.count() == 1

    # Resend out of reach: nothing is passed over, and it clears itself.
    mail(post_box, "d", ("other.epub", epub(OEBPS__more="x")))
    post_box["status"] = 500
    book_mail.collect()
    assert said().startswith("Resend answered 500")
    assert BookMail.objects.get().cursor == "c"
    post_box["status"] = 200
    book_mail.collect()
    assert said() == ""
    assert BookMail.objects.get().cursor == "d"


@pytest.mark.django_db
def test_books_by_mail_need_no_newsletters_and_the_reverse(
    owner_client: Client, post_box: dict[str, Any], settings: Any
) -> None:
    newsletters.collect()
    assert post_box["asked"] == []
    assert owner_client.get("/api/sources/newsletters").json()["set_up"] is False
    got = owner_client.get("/api/books/mail").json()
    assert got == {"address": ADDRESS, "senders": [ME], "problem": ""}
    settings.BOOK_ADDRESS, settings.BOOK_SENDERS = "", []
    book_mail.collect()
    assert post_box["asked"] == []
