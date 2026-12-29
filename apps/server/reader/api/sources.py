"""The sources that are connected: Hacker News, YouTube, X and newsletters."""

import math
import secrets
from datetime import datetime, timedelta
from typing import Literal

import httpx
from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.http import HttpRequest, HttpResponse, HttpResponseRedirect
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Router, Schema, Status
from procrastinate.contrib.django.models import ProcrastinateJob
from procrastinate.exceptions import AlreadyEnqueued

from account.auth import Open
from reader import newsletters, tasks, x, youtube
from reader.api.shapes import Error
from reader.api.watches import _look_now
from reader.models import Connection, Sender, Source, Watch

router = Router(tags=["reader"], auth=Open())


class ConnectionOut(Schema):
    """A source that is switched on as a whole."""

    enabled: bool
    # When it was last fetched; null if it never has been.
    synced_at: datetime | None
    # Why the last fetch failed, or empty.
    problem: str


class ConnectionIn(Schema):
    enabled: bool


class YouTubeOut(Schema):
    """Where the YouTube connection stands. Nothing here is a secret."""

    # The Google Cloud project's client ID and secret have been given.
    configured: bool
    # The owner has signed in to Google, and Munim holds lasting access.
    connected: bool
    # Whose account it is, to show.
    account: str
    synced_at: datetime | None
    # Why the last fetch or sign-in failed, or empty.
    problem: str
    # The address Google sends the owner back to after signing in. It must be listed, exactly,
    # in the Google Cloud project; Google accepts only https addresses or this machine.
    redirect_uri: str
    redirect_ok: bool


class YouTubeCredentials(Schema):
    client_id: str = Field(min_length=10, max_length=300)
    client_secret: str = Field(min_length=10, max_length=300)


def _connection(connection: Connection | None) -> ConnectionOut:
    if connection is None:
        return ConnectionOut(enabled=False, synced_at=None, problem="")
    return ConnectionOut(
        enabled=connection.enabled, synced_at=connection.synced_at, problem=connection.problem
    )


@router.get("/sources/hacker-news", response=ConnectionOut)
def hacker_news(request: HttpRequest) -> ConnectionOut:
    return _connection(Connection.objects.filter(source=Source.HACKER_NEWS).first())


@router.put("/sources/hacker-news", response=ConnectionOut)
def set_hacker_news(request: HttpRequest, body: ConnectionIn) -> ConnectionOut:
    """Switches Hacker News on or off. Off stops the fetching; what was fetched stays."""
    connection, _ = Connection.objects.update_or_create(
        source=Source.HACKER_NEWS, defaults={"enabled": body.enabled}
    )
    if body.enabled:
        # Fetched now by the worker, not on its next quarter hour and not inside this request.
        # In a transaction of its own: if a fetch is already queued the insert fails, and that
        # must not spoil the request's.
        try:
            with transaction.atomic():
                # The periodic decorator hides the task's arguments from the type checker.
                tasks.poll_hacker_news.defer(timestamp=0)  # type: ignore[call-arg]
        except AlreadyEnqueued:
            pass
    return _connection(connection)


def _return_address(request: HttpRequest) -> str:
    return request.build_absolute_uri("/api/sources/youtube/callback")


def _youtube(request: HttpRequest) -> YouTubeOut:
    found = youtube.connection()
    secrets = youtube.secrets_of(found)
    address = _return_address(request)
    host = request.get_host().split(":")[0]
    return YouTubeOut(
        configured=bool(secrets.get("client_id") and secrets.get("client_secret")),
        connected=bool(secrets.get("refresh_token")),
        account=found.account,
        synced_at=found.synced_at,
        problem=found.problem,
        redirect_uri=address,
        redirect_ok=address.startswith("https://") or host in ("localhost", "127.0.0.1"),
    )


@router.get("/sources/youtube", response=YouTubeOut)
def youtube_state(request: HttpRequest) -> YouTubeOut:
    return _youtube(request)


@router.put("/sources/youtube/credentials", response=YouTubeOut)
def set_youtube_credentials(request: HttpRequest, body: YouTubeCredentials) -> YouTubeOut:
    """Stores the Google Cloud project's client ID and secret, sealed. A sign-in made with other
    credentials is of no use with these, so it is forgotten."""
    found = youtube.connection()
    youtube.keep(
        found,
        client_id=body.client_id.strip(),
        client_secret=body.client_secret.strip(),
        refresh_token=None,
    )
    found.enabled = False
    found.account = ""
    found.problem = ""
    found.save()
    return _youtube(request)


_STATE = "youtube_state"


@router.get("/sources/youtube/start", include_in_schema=False)
def start_youtube(request: HttpRequest) -> HttpResponse:
    """Sends the owner to Google to sign in. Google sends them back to the callback below."""
    client_id = youtube.secrets_of(youtube.connection()).get("client_id")
    if not client_id:
        return HttpResponseRedirect("/connections")
    # Google hands this back; a callback without it did not start here.
    state = secrets.token_urlsafe(32)
    request.session[_STATE] = state
    return HttpResponseRedirect(youtube.authorize_url(client_id, _return_address(request), state))


@router.get("/sources/youtube/callback", include_in_schema=False)
def finish_youtube(
    request: HttpRequest, code: str = "", state: str = "", error: str = ""
) -> HttpResponse:
    """Where Google sends the owner back. Whatever happened is shown on Connections."""
    found = youtube.connection()
    expected = request.session.pop(_STATE, None)
    if not expected or not secrets.compare_digest(state, str(expected)):
        found.problem = "That sign-in did not start here. Connect YouTube again."
    elif error or not code:
        found.problem = "Google sign-in was cancelled."
    else:
        try:
            youtube.connect(found, code, _return_address(request))
        except youtube.Problem as problem:
            found.problem = str(problem)[:300]
        except httpx.HTTPError:
            found.problem = "Google could not be reached."
        else:
            # Fetched now by the worker, not on its next hour and not inside this request.
            try:
                with transaction.atomic():
                    tasks.poll_youtube.defer(timestamp=0)  # type: ignore[call-arg]
            except AlreadyEnqueued:
                pass
            return HttpResponseRedirect("/connections")
    found.save(update_fields=["problem"])
    return HttpResponseRedirect("/connections")


@router.delete("/sources/youtube", response=YouTubeOut)
def disconnect_youtube(request: HttpRequest) -> YouTubeOut:
    """Forgets the Google sign-in. Videos already fetched stay."""
    youtube.disconnect(youtube.connection())
    return _youtube(request)


class ChecksOut(Schema):
    # The sources being looked at now, or about to be.
    checking: list[Literal["HN", "YT", "RSS", "NL"]]


# How often the owner may have a source looked at ahead of its time.
CHECK_EVERY = timedelta(minutes=5)


def _checks() -> ChecksOut:
    names = {task.name: source for source, task in tasks.CHECKS.items()}
    running = ProcrastinateJob.objects.filter(task_name__in=names, status__in=("todo", "doing"))
    found = {names[name] for name in running.values_list("task_name", flat=True)}
    return ChecksOut(checking=sorted(found))  # type: ignore[arg-type]


@router.get("/sources/checks", response=ChecksOut)
def list_checks(request: HttpRequest) -> ChecksOut:
    """Which sources are being looked at now."""
    return _checks()


@router.post("/sources/{source}/check", response={200: ChecksOut, 429: Error})
def check_source(
    request: HttpRequest, source: Literal["HN", "YT", "RSS", "NL"]
) -> Status[ChecksOut] | Status[Error]:
    """Has the worker look at a source now, not at its next time. Once in five minutes each,
    so that nobody's server is asked over and over. X is not among them: it charges."""
    now = timezone.now()
    row, _ = Connection.objects.get_or_create(source=source)
    # Claimed in one step, so that two presses at once are one check.
    due = Q(asked_at__isnull=True) | Q(asked_at__lte=now - CHECK_EVERY)
    if not Connection.objects.filter(due, source=source).update(asked_at=now):
        left = (row.asked_at or now) + CHECK_EVERY - now
        minutes = max(1, math.ceil(left.total_seconds() / 60))
        said = f"Checked a moment ago. It can be checked again in {minutes} min."
        return Status(429, Error(detail=said))
    try:
        with transaction.atomic():
            # The periodic decorator hides the task's arguments from the type checker.
            tasks.CHECKS[Source(source)].defer(timestamp=0)  # type: ignore[call-arg]
    except AlreadyEnqueued:
        pass
    return Status(200, _checks())


class XOut(Schema):
    """Whether Munim has a token for X, and how its last search went. Never the token."""

    connected: bool
    # The token's last four characters, to tell one from another; empty if there is none.
    tail: str
    synced_at: datetime | None
    problem: str


class XToken(Schema):
    token: str = Field(min_length=20, max_length=500)


def _x() -> XOut:
    found = Connection.objects.filter(source=Source.X).first()
    if found is None or not found.sealed:
        return XOut(connected=False, tail="", synced_at=None, problem="")
    return XOut(
        connected=found.enabled,
        tail=found.account,
        synced_at=found.synced_at,
        problem=found.problem,
    )


@router.get("/sources/x", response=XOut)
def x_state(request: HttpRequest) -> XOut:
    return _x()


@router.put("/sources/x", response=XOut)
def set_x_token(request: HttpRequest, body: XToken) -> XOut:
    """Stores the token of the owner's X developer app, sealed. X is not asked anything here:
    it charges for what it returns, so the token is first used when a watch is looked for."""
    x.keep(body.token.strip())
    if Watch.objects.filter(on=True, on_x=True).exists():
        _look_now()
    return _x()


@router.delete("/sources/x", response=XOut)
def forget_x_token(request: HttpRequest) -> XOut:
    """Forgets the token. Posts already fetched stay; nothing more is asked of X."""
    Connection.objects.filter(source=Source.X).delete()
    return _x()


class SenderOut(Schema):
    id: int
    name: str
    address: str
    emails: int
    last_at: datetime | None
    blocked: bool
    # Whether its last email offered the standard one-click unsubscribe.
    can_unsubscribe: bool
    unsubscribed_at: datetime | None


class NewslettersOut(Schema):
    # Whether this install has a Resend key and an address. They are set where it is run.
    set_up: bool
    address: str
    problem: str
    synced_at: datetime | None
    senders: list[SenderOut]


class SenderPatch(Schema):
    blocked: bool


def _newsletters() -> NewslettersOut:
    state = Connection.objects.filter(source=Source.NEWSLETTER).first()
    return NewslettersOut(
        set_up=bool(settings.NEWSLETTER_ADDRESS),
        address=settings.NEWSLETTER_ADDRESS,
        problem=state.problem if state else "",
        synced_at=state.synced_at if state else None,
        senders=[
            SenderOut(
                id=sender.pk,
                name=sender.name,
                address=sender.address,
                emails=sender.emails,
                last_at=sender.last_at,
                blocked=sender.blocked,
                can_unsubscribe=bool(sender.unsubscribe) and not sender.unsubscribed_at,
                unsubscribed_at=sender.unsubscribed_at,
            )
            for sender in Sender.objects.all()
        ],
    )


@router.get("/sources/newsletters", response=NewslettersOut)
def newsletters_state(request: HttpRequest) -> NewslettersOut:
    return _newsletters()


@router.patch("/sources/newsletters/senders/{sender_id}", response=NewslettersOut)
def block_sender(request: HttpRequest, sender_id: int, body: SenderPatch) -> NewslettersOut:
    """Blocked, a sender's later mail is not kept. What has arrived stays."""
    sender = get_object_or_404(Sender, pk=sender_id)
    sender.blocked = body.blocked
    sender.save(update_fields=["blocked"])
    return _newsletters()


@router.post(
    "/sources/newsletters/senders/{sender_id}/unsubscribe",
    response={200: NewslettersOut, 422: Error},
)
def unsubscribe_sender(
    request: HttpRequest, sender_id: int
) -> Status[NewslettersOut] | Status[Error]:
    """Sends the sender's own one-click unsubscribe request, inside this request so the owner
    sees at once whether it was accepted, and blocks the sender."""
    try:
        newsletters.unsubscribe(get_object_or_404(Sender, pk=sender_id))
    except newsletters.Problem as problem:
        return Status(422, Error(detail=str(problem)))
    return Status(200, _newsletters())
