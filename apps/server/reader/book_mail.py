"""Books by mail.

The owner sends a file to an address of theirs, whose mail Resend receives as it does
newsletters. The worker asks what has arrived and puts the books on the shelf. Both that address
and the ones books may come from are set in Settings. Only mail from those is retrieved, and only
if it was really sent by them: anyone can write any name in the From line.
"""

import logging
import posixpath
import tempfile
from email.utils import parseaddr
from typing import IO

import httpx
from django.conf import settings
from pydantic import BaseModel, Field, ValidationError

from reader import books, feeds, newsletters, openlibrary
from reader.models import BookMail

log = logging.getLogger(__name__)

ENDINGS = (".epub", ".mobi", ".azw", ".azw3", ".prc")
# In one email. More than this is not someone sending themselves something to read.
MOST = 20

FORGED = (
    "An email that said it was from {} could not be verified, so it was left out. If you sent"
    " it, send it from the mail service that address belongs to."
)
NO_BOOK = "The last email from {} had no EPUB, MOBI or AZW3 file attached."


class _Attached(BaseModel):
    id: str
    filename: str | None = None


class _Verdicts(BaseModel):
    dkim: str = ""
    dmarc: str = ""


class _Mail(BaseModel):
    sender: str = Field(alias="from")
    attachments: list[_Attached] = []
    authentication: _Verdicts | None = None


class _File(BaseModel):
    download_url: str


def _address(sender: str) -> str:
    return parseaddr(sender)[1].lower()


def _genuine(mail: _Mail) -> bool:
    """Whether the mail is from whom it says. Resend passes DKIM only for a signature of the
    From line's own domain, and DMARC for that or its SPF. SPF by itself says nothing of the
    From line, so it is not asked."""
    seen = mail.authentication
    return seen is not None and seen.dmarc != "fail" and "pass" in (seen.dkim, seen.dmarc)


def _fetch(client: httpx.Client, url: str, out: IO[bytes]) -> None:
    feeds.check_address(url)
    # Signed by itself: the key is not sent there.
    with client.stream("GET", url, headers={"User-Agent": feeds.USER_AGENT}) as response:
        if response.status_code != 200:
            raise newsletters.Problem("Resend did not hand over the file of a mailed book.")
        size = 0
        for chunk in response.iter_bytes():
            size += len(chunk)
            if size > books.MAX_BYTES:
                raise books.BookProblem(books.TOO_LARGE)
            out.write(chunk)
    out.seek(0)


def _shelve(client: httpx.Client, email: str, senders: list[str]) -> str:
    """Puts what is attached to an email on the shelf, and says what went wrong."""
    # Its text is not wanted, and as references its pictures are not sent.
    got = newsletters.get(client, f"{newsletters.API}/{email}", html_format="cid")
    mail = _Mail.model_validate_json(got)
    sender = _address(mail.sender)
    if sender not in senders:
        return ""
    if not _genuine(mail):
        return FORGED.format(sender)
    files = [one for one in mail.attachments if (one.filename or "").lower().endswith(ENDINGS)]
    if not files:
        return NO_BOOK.format(sender)
    problem = ""
    for one in files[:MOST]:
        name = posixpath.basename(one.filename or "")
        where = f"{newsletters.API}/{email}/attachments/{one.id}"
        url = _File.model_validate_json(newsletters.get(client, where)).download_url
        try:
            with tempfile.TemporaryFile() as held:
                _fetch(client, url, held)
                book, new = books.add(held, name)
        except books.BookProblem as why:
            problem = f"{name[:150]}: {why}"
            continue
        if not new:
            continue
        book.mailed = True
        book.save(update_fields=["mailed"])
        try:
            openlibrary.fill(book)
        except feeds.FeedProblem:
            # It is on the shelf as its file describes it, and Refresh details asks again.
            log.info("Open Library could not be asked about a mailed book.")
    return problem


def collect() -> None:
    """Reads the mail that has arrived since the last pass, oldest first. Run again, or after
    stopping halfway, it goes on from the last email read; a book already there stays one."""
    state = BookMail.objects.first()
    if state is None or not state.address or not settings.RESEND_KEY:
        return
    try:
        with httpx.Client(timeout=newsletters.TIMEOUT_SECONDS) as client:
            listed = newsletters.arrived(client, state.address, state.cursor)
            for one in reversed(listed):
                # Anyone can write to an address. What strangers send is not even retrieved.
                if _address(one.sender) in state.senders:
                    try:
                        state.problem = _shelve(client, one.id, state.senders)
                    except (newsletters.Problem, httpx.HTTPError):
                        raise
                    except Exception as error:  # noqa: BLE001
                        # One that cannot be read must not stop the ones behind it for ever.
                        log.warning("Email %s was skipped: %s.", one.id, type(error).__name__)
                        state.problem = "The last book mailed could not be read."
                state.cursor = one.id
                # Not the addresses, which may be changed meanwhile.
                state.save(update_fields=["cursor", "problem"])
        if state.problem.startswith("Resend"):
            # It answers again. What is wrong with a book is said until another arrives.
            state.problem = ""
    except newsletters.Problem as problem:
        state.problem = str(problem)
    except httpx.HTTPError:
        state.problem = newsletters.UNREACHABLE
    except ValidationError:
        state.problem = newsletters.UNREADABLE
    state.save(update_fields=["problem"])
