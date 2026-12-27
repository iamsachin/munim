"""Newsletters, by email.

The owner points a subdomain's mail at Resend and gives Munim a Resend key and the one address
they subscribe with (`MUNIM_RESEND_KEY`, `MUNIM_NEWSLETTER_ADDRESS`). The worker asks Resend
what has arrived for that address and keeps each email as an item, cleaned to blocks like any
source's text. Nothing is sent: Munim only reads.
"""

import io
import logging
import re
from datetime import datetime
from email.header import decode_header, make_header
from email.utils import parseaddr
from typing import Any

import httpx
from django.conf import settings
from django.utils import timezone
from pydantic import BaseModel, Field, ValidationError

from reader import blocks, feeds, images, pages
from reader.blocks import Block
from reader.models import Connection, Item, Sender, Source

# Imported there, where the one warning its import gives is silenced.
trafilatura = pages.trafilatura

log = logging.getLogger(__name__)

API = "https://api.resend.com/emails/receiving"
PAGE = 100
# shortcut: at most a thousand emails are collected in one pass; the next pass goes on from
# there, newest first, so a backlog larger than that loses its oldest. Page further if needed.
MAX_PAGES = 10
TIMEOUT_SECONDS = 20
# How many blocks at each end of an email are looked at for its furniture, and how long a
# line of it may be.
FURNITURE = 6
SHORT = 200

REJECTED = "Resend refused the key. It must be a full access key, not one for sending only."
UNREACHABLE = "Resend could not be reached."
UNREADABLE = "Resend sent something Munim could not read."
NO_ONE_CLICK = "This sender offers no one-click unsubscribe. Use the link in one of its emails."
REFUSED = "The sender's server did not accept the request. Use the link in one of its emails."

# Text an email hides from its reader: the preview line mail apps show beside the subject.
_HIDDEN = (
    "//*[contains(translate(@style, ' ', ''), 'display:none')"
    " or contains(translate(@style, ' ', ''), 'max-height:0')"
    " or contains(translate(@style, ' ', ''), 'font-size:0')]"
)
_HEAD = re.compile(
    r"view (this (email|issue|post|newsletter) |it )?(in|on) (your |the |a )?(browser|web|app)"
    r"|view online|read (it )?(online|in (the )?app|in (your )?browser)|open in app",
    re.IGNORECASE,
)
_FOOT = re.compile(
    r"unsubscribe|manage (your )?(preferences|subscription)|update your preferences"
    r"|you(.re| are) receiving this|no longer (wish|want) to receive",
    re.IGNORECASE,
)
_HTTPS = re.compile(r"<\s*(https://[^>\s]+)\s*>")


class _Listed(BaseModel):
    id: str
    sender: str = Field(alias="from")


class _List(BaseModel):
    has_more: bool = False
    data: list[_Listed] = []


class _Verdicts(BaseModel):
    dkim: str = ""


class _Mail(BaseModel):
    """One received email, as far as Munim uses it."""

    id: str
    sender: str = Field(alias="from")
    subject: str | None = None
    html: str | None = None
    text: str | None = None
    headers: dict[str, Any] = {}
    message_id: str | None = None
    created_at: datetime
    authentication: _Verdicts | None = None


class Problem(Exception):
    """Why nothing could be done, in words for the owner."""


def connection() -> Connection:
    return Connection.objects.get_or_create(source=Source.NEWSLETTER, defaults={"enabled": True})[0]


def get(client: httpx.Client, url: str, **params: str | int) -> bytes:
    response = client.get(
        url,
        params=params,
        # Resend refuses a request with no User-Agent.
        headers={"Authorization": f"Bearer {settings.RESEND_KEY}", "User-Agent": feeds.USER_AGENT},
    )
    if response.status_code in (400, 401, 403):
        raise Problem(REJECTED)
    if response.status_code != 200:
        raise Problem(f"Resend answered {response.status_code}, so nothing was collected.")
    return response.content


def arrived(client: httpx.Client, address: str, cursor: str) -> list[_Listed]:
    """What has arrived at an address since the email at `cursor`, newest first, as Resend
    lists it."""
    found: list[_Listed] = []
    params: dict[str, str | int] = {"to": address, "limit": PAGE}
    for _ in range(MAX_PAGES):
        page = _List.model_validate_json(get(client, API, **params))
        for listed in page.data:
            if listed.id == cursor:
                return found
            found.append(listed)
        if not page.has_more or not page.data:
            break
        params["after"] = page.data[-1].id
    return found


def _trim(found: list[Block], subject: str) -> list[Block]:
    """Without an email's furniture: the "view in browser" line at its top, its subject said
    again as a heading, and its footer from the unsubscribe line down."""
    for _ in range(FURNITURE):
        if not found:
            break
        first = blocks.text_of(found[:1]).strip()
        again = found[0]["type"] == "heading" and first == subject.strip()
        if not again and not (len(first) <= SHORT and _HEAD.search(first)):
            break
        found = found[1:]
    # Only near the end, and only a short line: an article may itself say "unsubscribe".
    for n in range(max(0, len(found) - FURNITURE), len(found)):
        line = blocks.text_of(found[n : n + 1])
        if len(line) <= 2 * SHORT and _FOOT.search(line):
            return found[:n]
    return found


def clean(html: str, text: str = "", subject: str = "") -> list[Block]:
    """An email's words as blocks. What it hides (the preview line), its tracking pixels and
    its furniture are left out; the rest is all kept, since an email has no site around it
    for an article extractor to remove."""
    tree = trafilatura.load_html(html) if html.strip() else None
    if tree is None:
        return blocks.from_text(text)
    for unseen in tree.xpath(_HIDDEN) + tree.xpath(pages.PIXEL):
        unseen.drop_tree()
    whole = io.BytesIO()
    tree.getroottree().write(whole, method="html", encoding="utf-8")
    return _trim(blocks.from_html(whole.getvalue().decode()), subject)


def _one_click(mail: _Mail) -> str:
    """Where a one-click unsubscribe is sent (RFC 8058), or "". Only for an email its sender
    really signed: the standard says not to trust the address otherwise."""
    headers = {name.lower(): str(value) for name, value in mail.headers.items()}
    offered = "one-click" in headers.get("list-unsubscribe-post", "").lower()
    signed = mail.authentication is not None and mail.authentication.dkim == "pass"
    found = _HTTPS.search(headers.get("list-unsubscribe", ""))
    return found.group(1)[:1000] if offered and signed and found else ""


def name_of(mail: _Mail, sender: Sender) -> str:
    """What the newsletter calls itself: the name in this email's own From line. One address
    sends several (TLDR, TLDR AI), and Resend's list of emails gives the address alone (found
    2026-12-09, when every email of the owner's was named by its address)."""
    written = next((str(v) for k, v in mail.headers.items() if k.lower() == "from"), mail.sender)
    try:
        written = str(make_header(decode_header(written)))
    except (LookupError, ValueError):
        return sender.name  # Encoded in a way nobody knows: the last name that could be read.
    return (parseaddr(written.replace("\x00", ""))[0] or sender.name)[:300]


def _store(client: httpx.Client, listed: _Listed) -> None:
    name, address = parseaddr(listed.sender.replace("\x00", ""))
    if not address:
        return
    sender = Sender.objects.get_or_create(
        address=address.lower()[:320], defaults={"name": (name or address)[:300]}
    )[0]
    if sender.blocked:
        return
    # The address holds its pictures by reference: as data they would be megabytes of text.
    mail = _Mail.model_validate_json(get(client, f"{API}/{listed.id}", html_format="cid"))
    guid = (mail.message_id or mail.id)[:1000]
    if Item.objects.filter(source=Source.NEWSLETTER, feed=None, guid=guid).exists():
        return
    found = clean(mail.html or "", mail.text or "", mail.subject or "")
    item = Item.objects.create(
        source=Source.NEWSLETTER,
        guid=guid,
        title=(mail.subject or "No subject")[:500],
        blocks=found,
        body=blocks.text_of(found),
        origin=name_of(mail, sender),
        published_at=mail.created_at,
    )
    # Now, not when it is read: a picture fetched on opening tells the sender when that was.
    images.keep(item)
    # The sender is called what its latest email calls itself. Resend's list gave only the
    # address, so on Connections a sender stood under its address twice.
    sender.name = item.origin
    sender.emails += 1
    sender.last_at = mail.created_at
    sender.unsubscribe = _one_click(mail)
    sender.save()


def collect() -> None:
    """Keeps every email that has arrived since the last pass, oldest first. Run again, or
    after stopping halfway, it goes on from the last one kept and makes nothing twice."""
    if not settings.NEWSLETTER_ADDRESS:
        return
    state = connection()
    try:
        with httpx.Client(timeout=TIMEOUT_SECONDS) as client:
            for listed in reversed(arrived(client, settings.NEWSLETTER_ADDRESS, state.cursor)):
                try:
                    _store(client, listed)
                except (Problem, httpx.HTTPError):
                    raise
                except Exception as error:  # noqa: BLE001
                    # An email is from whoever chose to send it. One that cannot be kept is
                    # left out, and must not stop the ones behind it for ever.
                    log.warning("Email %s was skipped: %s.", listed.id, type(error).__name__)
                state.cursor = listed.id
                state.save(update_fields=["cursor"])
        state.problem = ""
    except Problem as problem:
        state.problem = str(problem)
    except httpx.HTTPError:
        state.problem = UNREACHABLE
    except ValidationError:
        state.problem = UNREADABLE
    state.synced_at = timezone.now()
    state.save()


def unsubscribe(sender: Sender) -> None:
    """Asks the sender to stop, the standard one-click way, and blocks it here whatever it
    does next. The request carries nothing of the owner's but the address the sender wrote."""
    if not sender.unsubscribe:
        raise Problem(NO_ONE_CLICK)
    try:
        feeds.check_address(sender.unsubscribe)
        with feeds.new_client() as client:
            # Redirects are not followed: the standard forbids the sender from needing one.
            response = client.post(
                sender.unsubscribe,
                data={"List-Unsubscribe": "One-Click"},
                headers={"User-Agent": feeds.USER_AGENT},
            )
    except (feeds.FeedProblem, httpx.HTTPError):
        raise Problem(REFUSED) from None
    if not response.is_success:
        raise Problem(REFUSED)
    sender.blocked, sender.unsubscribed_at = True, timezone.now()
    sender.save()
