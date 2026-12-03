"""One-time codes for the owner, where an install signs in by code: mailed to their address,
or on an install with no mail written to the server's log.

A code signs the owner in, or confirms that everything is to be deleted. It is eight digits,
works once and for ten minutes, and is kept only as a keyed hash, in the session of the browser
that asked for it: it works nowhere else, and a code asked for from another browser does not
take its place. Whether a code is right is
decided in one place, `right()`, which is only ever called under the rate limit that guards the
passphrase (`attempt()` in account/throttle.py).
"""

import hmac
import logging
import secrets
from datetime import timedelta
from smtplib import SMTPException

from django.conf import settings
from django.contrib.sessions.backends.base import SessionBase
from django.core.mail import send_mail
from django.db import transaction
from django.utils import timezone
from django.utils.crypto import salted_hmac

from account.models import Code

log = logging.getLogger("munim.codes")

# Eight, not six: at the few guesses the limits allow, six left a real chance over a year of
# steady guessing.
DIGITS = 8
VALID_FOR = timedelta(minutes=10)
# How often a code may be asked for, and how many in an hour: whoever can reach the sign-in
# screen can ask, and the owner's inbox must not fill because of it.
SEND_EVERY = timedelta(seconds=60)
MOST_AN_HOUR = 6
HOUR = timedelta(hours=1)
# Wrong guesses at one code before it is thrown away. The rate limit stops a guesser long
# before; this holds even if the limit were ever loosened.
MOST_WRONG = 5

WORDS = {
    Code.Purpose.SIGN_IN: ("Your Munim sign-in code", "to sign in to Munim"),
    Code.Purpose.CONFIRM: (
        "Your Munim code to delete everything",
        "to confirm that everything in Munim is to be deleted",
    ),
}


class TooSoon(Exception):
    """A code was asked for too soon after the last; `seconds` is how long to wait."""

    def __init__(self, seconds: int) -> None:
        super().__init__(f"wait {seconds}s")
        self.seconds = seconds


class Unsent(Exception):
    """The mail could not be handed over, so there is no code."""


def _hashed(code: str) -> str:
    return salted_hmac("munim.account.code", code, algorithm="sha256").hexdigest()


def _slot(purpose: str) -> str:
    return f"code {purpose}"


def send(session: SessionBase, purpose: str) -> None:
    """Makes a new code for the purpose, for the browser whose session this is, and mails it
    to the owner. How often one is sent is counted for everyone together."""
    now = timezone.now()
    with transaction.atomic():
        row, _ = Code.objects.select_for_update().get_or_create(
            purpose=purpose, defaults={"made_at": now, "hour_from": now}
        )
        if row.sent and now - row.made_at < SEND_EVERY:
            raise TooSoon(int((row.made_at + SEND_EVERY - now).total_seconds()) + 1)
        if now - row.hour_from >= HOUR:
            row.hour_from, row.sent = now, 0
        if row.sent >= MOST_AN_HOUR:
            raise TooSoon(int((row.hour_from + HOUR - now).total_seconds()) + 1)
        row.made_at, row.sent = now, row.sent + 1
        row.save()
    code = f"{secrets.randbelow(10**DIGITS):0{DIGITS}d}"
    session[_slot(purpose)] = {"hashed": _hashed(code), "made": now.timestamp(), "wrong": 0}
    subject, what = WORDS[Code.Purpose(purpose)]
    body = (
        f"{code}\n\nThis is the code {what}. It works once, for ten minutes, in the browser "
        "that asked for it.\nIf you did not ask for it, you can ignore this mail."
    )
    if settings.CODES_TO_LOG:
        # An install with no mail: the code goes to the server's own log, on purpose. It is the
        # one secret that is ever logged, it works once, and only whoever runs the install
        # can read it there.
        log.warning("Munim code %s: %s. It works once, for ten minutes.", what, code)
        return
    try:
        send_mail(subject, body, None, [settings.OWNER_EMAIL])
    except (SMTPException, OSError):
        # The code never left, so it must not stay good.
        session.pop(_slot(purpose), None)
        raise Unsent from None


def right(session: SessionBase, purpose: str, given: str) -> bool:
    """Whether `given` is the live code this browser asked for, for the purpose. A right code
    is used up; a code guessed wrong too often is thrown away."""
    kept = session.get(_slot(purpose))
    if not kept or timezone.now().timestamp() - kept["made"] > VALID_FOR.total_seconds():
        return False
    if hmac.compare_digest(kept["hashed"], _hashed(given.strip())):
        del session[_slot(purpose)]
        return True
    kept["wrong"] += 1
    if kept["wrong"] >= MOST_WRONG:
        del session[_slot(purpose)]
    else:
        session[_slot(purpose)] = kept
    return False
