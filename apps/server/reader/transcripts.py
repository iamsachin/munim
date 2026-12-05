"""A video's transcript, from the captions YouTube shows beside it.

The one thing Munim reads from YouTube outside its official API, which has no transcripts of
other people's videos (owner's decision, 2026-12-06, when Readwise Reader was seen to have
them). It is read with `youtube-transcript-api`, which asks what YouTube's own player asks:
undocumented, so it may stop working, and as the owner was told, not what YouTube's terms
allow of a program. Nothing of the owner's Google sign-in is sent. YouTube turns away most
servers in data centres and anyone who asks often, so it is asked little: each video once (a
new one that has none yet, once more two days on), a few an hour, and not again for a day
once it has refused. Only captions are read. Video is never downloaded.

A video of more than twenty minutes is not asked for of Munim's own accord (owner's decision,
2026-12-06): its transcript is long, and most are never read. The owner asks for it, with a
button on the video, as for any video that has none.

An install YouTube refuses can ask through a rotating residential proxy at Webshare, which the
library was made to work with (owner's decision, 2026-12-06, for their own server; set by
`MUNIM_WEBSHARE_USERNAME` and `MUNIM_WEBSHARE_PASSWORD`). Then YouTube sees a home address in
place of the server's, and only these requests go that way: a video's id, and nothing of the
owner's. The activity log says when transcripts came by proxy.
"""

import time
from collections.abc import Callable
from datetime import timedelta
from itertools import islice
from typing import Any

from django.conf import settings
from django.db.models import Q
from django.utils import timezone

# The library's own HTTP client.
from requests.exceptions import ProxyError
from youtube_transcript_api import (
    AgeRestricted,
    InvalidVideoId,
    NoTranscriptFound,
    TranscriptsDisabled,
    VideoUnavailable,
    VideoUnplayable,
    YouTubeTranscriptApi,
)
from youtube_transcript_api.proxies import WebshareProxyConfig

from reader import activity
from reader.blocks import Block, text_of
from reader.models import Activity, Item, Source


def _api() -> Any:
    """The library, asking through the install's proxy if it has one. The proxy gives each
    request another address, and the library tries again a few times when one is refused."""
    if not settings.WEBSHARE_USERNAME:
        return YouTubeTranscriptApi()
    proxy = WebshareProxyConfig(
        proxy_username=settings.WEBSHARE_USERNAME, proxy_password=settings.WEBSHARE_PASSWORD
    )
    return YouTubeTranscriptApi(proxy_config=proxy)


# Tests put a stand-in here, so that nothing reaches YouTube.
CLIENT: Callable[[], Any] = _api


def what() -> str:
    """What the activity log calls a run: it says when YouTube was asked through the proxy."""
    return "Transcripts (by proxy)" if settings.WEBSHARE_USERNAME else "Transcripts"


# What the Activity screen says when YouTube will not answer this server.
REFUSED = (
    "YouTube would not give this server transcripts. It turns away most servers in data "
    "centres, and anyone who asks too often. Munim will ask again in a day."
)
# What it says when the proxy itself is the trouble. Never the error's own words: they may hold
# the proxy's address with its password.
PROXY = (
    "The proxy for transcripts could not be used. Check its username and password, and that "
    "its plan has data left. Munim will try again in a day."
)
# How many videos one run looks at, and how long it waits between them.
MOST = 10
PAUSE_SECONDS = 2.0
# Captions made by YouTube itself are not there the moment a video is: it is first looked at
# once it is this old, and if it has none yet, once more when it is this old.
FIRST_LOOK = timedelta(hours=2)
LAST_LOOK = timedelta(days=2)
# A video longer than this is left until the owner asks for its transcript.
AUTO_MINUTES = 20
# Videos older than this are looked at only if the owner saved or queued them.
RECENT = timedelta(days=14)
# After a refusal nothing is asked for this long: asking again at once only confirms it.
BACK_OFF = timedelta(days=1)
# The languages a transcript is kept in (owner's decision, 2026-12-06: English and Hindi are
# what they read). A video with captions in no other is treated as having none; a translation
# YouTube could make of them is never asked for. Any regional kind counts ("en-GB").
LANGUAGES = ("en", "hi")
# About how long a paragraph of a transcript is. Captions come a line at a time.
PARAGRAPH = 700
# These say the video has no transcript to give, and never will. Anything else may pass.
NO_TRANSCRIPT = (
    TranscriptsDisabled,
    NoTranscriptFound,
    VideoUnavailable,
    VideoUnplayable,
    AgeRestricted,
    InvalidVideoId,
)


def paragraphs(lines: list[str]) -> list[Block]:
    """Captions as paragraphs: lines joined until there are enough words, ended at the end of
    a sentence where the captions have them."""
    made: list[Block] = []
    words = ""
    for line in (" ".join(line.split()) for line in lines):
        if not line:
            continue
        words = f"{words} {line}".strip()
        ended = words.endswith((".", "?", "!"))
        if len(words) >= (PARAGRAPH if ended else PARAGRAPH * 2):
            made.append({"type": "paragraph", "spans": [{"text": words}]})
            words = ""
    if words:
        made.append({"type": "paragraph", "spans": [{"text": words}]})
    return made


def read(video: str) -> list[Block] | None:
    """A video's transcript as blocks under a heading that says what it is, or None if the
    video has none in a language that is kept. Captions a person wrote are taken before
    YouTube's own. Raises whatever else went wrong: YouTube refusing, or not answering."""
    try:
        # Listed with the ones people wrote first.
        kept = (
            captions
            for captions in CLIENT().list(video)
            if captions.language_code.lower().split("-")[0] in LANGUAGES
        )
        chosen = next(kept, None)
        if chosen is None:
            return None
        lines = [snippet.text for snippet in chosen.fetch()]
    except NO_TRANSCRIPT:
        return None
    text = paragraphs(lines)
    if not text:
        return None
    title = "Transcript (automatic captions)" if chosen.is_generated else "Transcript"
    return [{"type": "heading", "level": 2, "spans": [{"text": title}]}, *text]


def due() -> list[Item]:
    """The videos to look at now, newest first: each once it is old enough to have captions,
    and one that had none yet once more."""
    now = timezone.now()
    wanted = (
        Q(published_at__gte=now - RECENT) | Q(saved_at__isnull=False) | Q(later_at__isnull=False)
    )
    ready = Q(transcript="", published_at__lte=now - FIRST_LOOK) | Q(
        transcript="wait", published_at__lte=now - LAST_LOOK
    )
    videos = Item.objects.filter(wanted, ready, source=Source.YOUTUBE, feed=None)
    # A broadcast that is on now, or yet to come, has nothing to transcribe.
    videos = videos.exclude(sub__in=("live now", "upcoming")).filter(blocks__0__type="video")
    # shortcut: the length is read from the words that say it, a few hundred videos at most;
    # give it a column of its own if that is ever too many to look through.
    short = (
        video for video in videos.order_by("-published_at")[:500] if minutes(video) <= AUTO_MINUTES
    )
    return list(islice(short, MOST))


def minutes(video: Item) -> float:
    """How long a video is, from what it says of itself ("video 1:02:03"). 0 if it does not say."""
    parts = video.sub.removeprefix("video").strip().split(":")
    if not all(part.isdigit() for part in parts):
        return 0
    return sum(int(part) * 60.0**n for n, part in enumerate(reversed(parts))) / 60


def _keep(item: Item, found: list[Block] | None) -> None:
    """Writes a video's transcript into its text, or that it has none."""
    if found is None:
        item.transcript = "none"
    else:
        item.blocks = [*item.blocks, *found]
        item.body = text_of(item.blocks[1:])
        item.transcript = "kept"
    item.save()


def fetch(item_id: int) -> None:
    """Looks for the transcript the owner asked for with the video's button, whatever its
    length or age, and even within a day of a refusal: it is one request, and theirs. Safe to
    run again: a video is only looked at while it is marked as asked for."""
    item = Item.objects.filter(pk=item_id, transcript="ask").first()
    if item is None:
        return
    try:
        _keep(item, read(item.blocks[0]["video"]))
    except Exception as stopped:  # said on the video and in the log, in Munim's own words
        Item.objects.filter(pk=item.pk).update(transcript="fail")
        problem = PROXY if isinstance(stopped, ProxyError) else REFUSED
        activity.note(Source.YOUTUBE, what(), problem=problem)
        return
    activity.note(Source.YOUTUBE, what(), found=int(item.transcript == "kept"))


def fill() -> None:
    """Looks for the transcripts that are due and keeps them in their videos' text, where they
    are read, searched and highlighted like any other. Leaves a line in the activity log if it
    kept any or was stopped. Safe to run again: a video is marked as it is done."""
    since = timezone.now() - BACK_OFF
    # Only a refusal met the same way holds it back: an install given a proxy asks at once.
    lines = Activity.objects.filter(source=Source.YOUTUBE, what=what(), at__gte=since)
    last = lines.order_by("-at", "-id").first()
    if last is not None and last.problem in (REFUSED, PROXY):
        return
    kept, problem = 0, ""
    for n, item in enumerate(due()):
        if n:
            time.sleep(PAUSE_SECONDS)
        try:
            # The video as its player knows it.
            found = read(item.blocks[0]["video"])
        except Exception as stopped:  # whatever it was, the rest would meet it too
            # Refused, or not answering: nothing is marked, so each is looked at again.
            problem = PROXY if isinstance(stopped, ProxyError) else REFUSED
            break
        old = item.published_at <= timezone.now() - LAST_LOOK
        if found is None and not old and item.transcript != "wait":
            # Too new to have captions yet, perhaps: it is looked at once more.
            item.transcript = "wait"
            item.save()
            continue
        _keep(item, found)
        kept += found is not None
    if kept or problem:
        activity.note(Source.YOUTUBE, what(), found=kept, problem=problem)
