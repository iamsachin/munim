"""X, for watches only.

X charges for every post an app reads, so Munim reads none but those a watch asks for: a
keyword or a person the owner has switched on for X is searched once a day, and at most ten
posts come back, the most relevant first. They become items like any other, each a match of
its watch. The owner's X developer app pays, with a token they paste into Connections.
"""

import html
import re
from datetime import UTC, datetime, timedelta
from typing import Any

import httpx
from django.utils import timezone
from pydantic import BaseModel, ValidationError

from munim import vault
from reader import activity
from reader.models import Connection, Item, Match, Source, Watch

SEARCH = "https://api.x.com/2/tweets/search/recent"
# The owner's decision (2026-11-17): ten posts a day for each watch. It is also the fewest X
# will be asked for at once, so a watch costs one request a day.
MOST_A_DAY = 10
EVERY = timedelta(days=1)
# What a keyword must have to be worth paying for (owner's decision, 2026-12-04, after a day of
# posts nobody had read): at least this many likes, written in this language, and not a reply
# to someone else or a promoted post. X filters in the search itself, so what fails this is
# never returned and never charged for.
MIN_LIKES = 50
LANGUAGE = "en"
WORTH_READING = f"-is:reply -is:nullcast min_likes:{MIN_LIKES} lang:{LANGUAGE}"
TIMEOUT_SECONDS = 20
TITLE_CHARACTERS = 140
# When X's clock began, in milliseconds: a post's id holds the moment it was made.
EPOCH_MS = 1288834974657

_ACCOUNT = re.compile(r"@?([A-Za-z0-9_]{1,15})")
# X writes every address in a post as one of its own short ones, and says beside the post what
# each stands for.
_SHORT = re.compile(r"https://t\.co/\w+")
_BLANK_LINES = re.compile(r"\n\s*\n")

REJECTED = "X rejected the token. Replace it under Connections."
UNREACHABLE = "X could not be reached."
UNREADABLE = "X sent something Munim could not read."


class _Url(BaseModel):
    """What one of X's short addresses stands for: a page, or one of the post's own pictures."""

    url: str
    expanded_url: str = ""
    media_key: str = ""


class _Entities(BaseModel):
    urls: list[_Url] = []


class _Note(BaseModel):
    """The whole of a long post, which `text` only begins."""

    text: str = ""
    entities: _Entities = _Entities()


class _Attachments(BaseModel):
    media_keys: list[str] = []


class _Counts(BaseModel):
    reply_count: int = 0
    like_count: int = 0


class _Post(BaseModel):
    id: str
    text: str
    author_id: str = ""
    entities: _Entities = _Entities()
    note_tweet: _Note | None = None
    attachments: _Attachments = _Attachments()
    public_metrics: _Counts = _Counts()


class _User(BaseModel):
    id: str
    username: str


class _Media(BaseModel):
    media_key: str
    type: str = ""
    # A photo's own address; a video or a GIF has only a still.
    url: str = ""
    preview_image_url: str = ""
    alt_text: str = ""


class _Includes(BaseModel):
    users: list[_User] = []
    media: list[_Media] = []


class _Found(BaseModel):
    """What X's search answers with, as far as Munim uses it."""

    data: list[_Post] = []
    includes: _Includes = _Includes()


class Problem(Exception):
    """Why X gave nothing, in words for the owner."""


def connection() -> Connection:
    return Connection.objects.get_or_create(source=Source.X)[0]


def keep(token: str) -> None:
    """Stores the token, sealed. The browser is only ever told its last four characters."""
    found = connection()
    found.sealed, found.account = vault.seal(token), token[-4:]
    found.enabled, found.problem, found.synced_at = True, "", None
    found.save()


def query_of(watch: Watch) -> str:
    """What X is asked for: a person's own posts, or a keyword's words together in posts worth
    reading. Reposts are left out: they would be paid for twice. A person's posts are all
    asked for, whatever their reach: the owner chose the person."""
    if watch.kind == Watch.Kind.PERSON:
        account = _ACCOUNT.fullmatch(watch.name.strip())
        if account is None:
            raise Problem(f"“{watch.name}” is not an X account name, so X was not asked for it.")
        return f"from:{account.group(1)} -is:retweet"
    # In quotation marks, so that nothing in the words is read by X as an instruction.
    words = " ".join(watch.name.replace('"', " ").split())
    return f'"{words}" -is:retweet {WORTH_READING}'


def made_at(post_id: str) -> datetime:
    return datetime.fromtimestamp(((int(post_id) >> 22) + EPOCH_MS) / 1000, tz=UTC)


def _search(client: httpx.Client, token: str, watch: Watch, since: datetime) -> _Found:
    response = client.get(
        SEARCH,
        params={
            "query": query_of(watch),
            "max_results": MOST_A_DAY,
            "sort_order": "relevancy",
            "start_time": since.strftime("%Y-%m-%dT%H:%M:%SZ"),
            # Who wrote each post, and its pictures: both come beside the posts in this one
            # answer. Nothing here asks for another post (a quoted one, a reply): those are
            # charged for as posts.
            "expansions": "author_id,attachments.media_keys",
            # What each short address stands for, a long post whole, and how many replied and liked.
            "tweet.fields": "entities,note_tweet,attachments,public_metrics",
            "media.fields": "type,url,preview_image_url,alt_text",
        },
        headers={"Authorization": f"Bearer {token}"},
    )
    if response.status_code in (401, 403):
        raise Problem(REJECTED)
    if response.status_code == 400:
        # Not a failure of the token or the credits: X would not take the search as written.
        raise Problem(
            f"X would not take the search for “{watch.name}”, so nothing was fetched. Its "
            "filters may not be allowed for your X app's access."
        )
    if response.status_code != 200:
        raise Problem(
            f"X answered {response.status_code}, so nothing was fetched. If its credits have "
            "run out, buy more in X's developer console."
        )
    try:
        return _Found.model_validate_json(response.content)
    except ValidationError:
        raise Problem(UNREADABLE) from None


def _spans(text: str, urls: dict[str, _Url]) -> list[dict[str, Any]]:
    """A stretch of a post as runs of text and links. Each of X's short addresses becomes the
    address it stands for, as a link whose words are that address, so that it is shown as any
    bare address is: by its page's title. One that stands for the post's own picture is left
    out, because the picture is shown."""
    spans: list[dict[str, Any]] = []
    at = 0
    for short in _SHORT.finditer(text):
        if short.start() > at:
            spans.append({"text": text[at : short.start()]})
        known = urls.get(short.group())
        if known is None or not (known.media_key or known.expanded_url):
            spans.append({"text": short.group(), "href": short.group()})
        elif not known.media_key:
            spans.append({"text": known.expanded_url, "href": known.expanded_url})
        at = short.end()
    if at < len(text):
        spans.append({"text": text[at:]})
    # No space is left hanging where a picture's address was taken out.
    if spans and "href" not in spans[-1]:
        spans[-1]["text"] = spans[-1]["text"].rstrip()
    return [span for span in spans if span["text"]]


def _plain(spans: list[dict[str, Any]]) -> str:
    return "".join(span["text"] for span in spans).strip()


def shown(post: _Post, media: dict[str, _Media]) -> tuple[str, str, list[dict[str, Any]]]:
    """A post as Munim keeps it: its title, its words for the search, and its blocks. The title
    is its first line; where that is the whole line, the text goes on after it, so that the
    line is not read twice. Its pictures follow its words; a video is its still."""
    note = post.note_tweet if post.note_tweet and post.note_tweet.text else None
    # X writes &, < and > as HTML does, in a text that is not HTML.
    text = html.unescape(note.text if note else post.text).strip()
    urls = {url.url: url for url in [*post.entities.urls, *(note.entities.urls if note else [])]}

    first, _, rest = text.partition("\n")
    opening = _plain(_spans(first, urls))
    cut = len(opening) > TITLE_CHARACTERS
    title = f"{opening[:TITLE_CHARACTERS]}…" if cut else opening
    blocks: list[dict[str, Any]] = []
    for paragraph in _BLANK_LINES.split(text if cut or not opening else rest):
        spans = _spans(paragraph.strip(), urls)
        if spans:
            blocks.append({"type": "paragraph", "spans": spans})
    for key in post.attachments.media_keys:
        picture = media.get(key)
        src = picture and (picture.url or picture.preview_image_url)
        if picture and src:
            alt = picture.alt_text or ("" if picture.type == "photo" else "A video's still")
            blocks.append({"type": "image", "src": src, "alt": alt[:300]})
    body = "\n\n".join(_plain(_spans(part, urls)) for part in _BLANK_LINES.split(text))
    return title or "A post on X", body, blocks


def look(watch: Watch, token: str, client: httpx.Client, now: datetime) -> int:
    """Asks X for the past day's posts for one watch, and keeps each as an item that matches
    it. A post already held is not made twice. Answers how many posts X returned, which is
    what it charges for."""
    found = _search(client, token, watch, now - EVERY)
    names = {user.id: user.username for user in found.includes.users}
    media = {picture.media_key: picture for picture in found.includes.media}
    for post in found.data[:MOST_A_DAY]:
        if not post.id.isdigit():
            continue
        name = names.get(post.author_id, "")
        title, body, blocks = shown(post, media)
        likes = post.public_metrics.like_count
        item, _ = Item.objects.update_or_create(
            source=Source.X,
            feed=None,
            guid=post.id,
            defaults={
                "url": f"https://x.com/{name or 'i/web'}/status/{post.id}",
                "title": title,
                "body": body,
                "blocks": blocks,
                "origin": f"@{name}" if name else "X",
                "sub": f"{likes} {'like' if likes == 1 else 'likes'}" if likes else "",
                # How many replied is known; the replies themselves are not fetched, because
                # X charges for each one as a post.
                "replies": post.public_metrics.reply_count,
                "media": "Image" if any(block["type"] == "image" for block in blocks) else "",
                "published_at": made_at(post.id),
            },
        )
        Match.objects.get_or_create(watch=watch, item=item)
    return len(found.data)


def look_all() -> None:
    """Every watch that is on, and on for X, is looked for on X, once a day. One that fails is
    tried again within the hour, which costs nothing: X charges for posts, not for asking."""
    found = Connection.objects.filter(source=Source.X, enabled=True).exclude(sealed="").first()
    if found is None:
        return
    now = timezone.now()
    due = list(
        Watch.objects.filter(on=True, on_x=True)
        .exclude(kind=Watch.Kind.TOPIC)
        .exclude(x_looked_at__gt=now - EVERY)
    )
    if not due:
        return
    token = vault.unseal(found.sealed)
    problem = ""
    with httpx.Client(timeout=TIMEOUT_SECONDS) as client:
        for watch in due:
            try:
                returned = look(watch, token, client, now)
            except Problem as said:
                problem = str(said)
                activity.note(Source.X, watch.name, problem=problem)
                if problem == REJECTED:
                    break
                continue
            except httpx.HTTPError:
                problem = UNREACHABLE
                activity.note(Source.X, watch.name, problem=problem)
                break
            # Each search is a line of the activity log: these posts are what X charges for.
            activity.note(Source.X, watch.name, found=returned)
            Watch.objects.filter(pk=watch.pk).update(x_looked_at=now)
    found.synced_at, found.problem = now, problem
    found.save(update_fields=["synced_at", "problem"])
