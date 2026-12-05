"""A video's transcript, from the captions YouTube shows beside it.

The one thing Munim reads from YouTube outside its official API, which has no transcripts of
other people's videos (owner's decision, 2026-12-06, when Readwise Reader was seen to have
them). It is read with `youtube-transcript-api`, which asks what YouTube's own player asks:
undocumented, so it may stop working, and as the owner was told, not what YouTube's terms
allow of a program. Nothing of the owner's Google sign-in is sent. YouTube turns away most
servers in data centres and anyone who asks often, so it is asked little: each video once (a
new one that has none yet, once more two days on), a few an hour, and not again for a day
once it has refused. Only captions are read. Video is never downloaded.
"""

import time
from collections.abc import Callable
from datetime import timedelta
from typing import Any

from django.db.models import Q
from django.utils import timezone
from youtube_transcript_api import (
    AgeRestricted,
    InvalidVideoId,
    NoTranscriptFound,
    TranscriptsDisabled,
    VideoUnavailable,
    VideoUnplayable,
    YouTubeTranscriptApi,
)

from reader import activity
from reader.blocks import Block, text_of
from reader.models import Activity, Item, Source

# Tests put a stand-in here, so that nothing reaches YouTube.
CLIENT: Callable[[], Any] = YouTubeTranscriptApi

WHAT = "Transcripts"
# What the Activity screen says when YouTube will not answer this server.
REFUSED = (
    "YouTube would not give this server transcripts. It turns away most servers in data "
    "centres, and anyone who asks too often. Munim will ask again in a day."
)
# How many videos one run looks at, and how long it waits between them.
MOST = 10
PAUSE_SECONDS = 2.0
# Captions made by YouTube itself are not there the moment a video is: it is first looked at
# once it is this old, and if it has none yet, once more when it is this old.
FIRST_LOOK = timedelta(hours=2)
LAST_LOOK = timedelta(days=2)
# Videos older than this are looked at only if the owner saved or queued them.
RECENT = timedelta(days=14)
# After a refusal nothing is asked for this long: asking again at once only confirms it.
BACK_OFF = timedelta(days=1)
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
    video has none. Captions a person wrote are taken before YouTube's own, in the language
    the video is in. Raises whatever else went wrong: YouTube refusing, or not answering."""
    try:
        # Listed with the ones people wrote first.
        chosen = next(iter(CLIENT().list(video)), None)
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
    return list(videos.order_by("-published_at")[:MOST])


def fill() -> None:
    """Looks for the transcripts that are due and keeps them in their videos' text, where they
    are read, searched and highlighted like any other. Leaves a line in the activity log if it
    kept any or was stopped. Safe to run again: a video is marked as it is done."""
    since = timezone.now() - BACK_OFF
    lines = Activity.objects.filter(source=Source.YOUTUBE, what=WHAT, at__gte=since)
    last = lines.order_by("-at", "-id").first()
    if last is not None and last.problem == REFUSED:
        return
    kept, problem = 0, ""
    for n, item in enumerate(due()):
        if n:
            time.sleep(PAUSE_SECONDS)
        try:
            # The video as its player knows it.
            found = read(item.blocks[0]["video"])
        except Exception:  # whatever it was, the rest would meet it too
            # Refused, or not answering: nothing is marked, so each is looked at again.
            problem = REFUSED
            break
        if found is None:
            old = item.published_at <= timezone.now() - LAST_LOOK
            item.transcript = "none" if old or item.transcript == "wait" else "wait"
        else:
            item.blocks = [*item.blocks, *found]
            item.body = text_of(item.blocks[1:])
            item.transcript = "kept"
            kept += 1
        item.save()
    if kept or problem:
        activity.note(Source.YOUTUBE, WHAT, found=kept, problem=problem)
