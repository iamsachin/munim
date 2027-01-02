from typing import Any

from django.contrib.postgres.indexes import GinIndex
from django.contrib.postgres.search import SearchVector, SearchVectorField
from django.db import models
from django.db.models.functions import Left, Length, Lower
from django.db.models.lookups import GreaterThanOrEqual
from django.utils import timezone

from reader import blocks

# The dictionary search words are reduced with: "protocols" also finds "protocol".
# shortcut: English only, choose per feed if feeds in other languages need their own stemming.
SEARCH_LANGUAGE = "english"
# Postgres refuses to index more than a megabyte of words, which would stop an enormous article
# from being stored at all. shortcut: text past this point is kept and shown but not searched.
SEARCHED_CHARACTERS = 250_000


class Feed(models.Model):
    """An RSS or Atom feed the owner follows."""

    url = models.URLField(max_length=1000, unique=True)
    title = models.CharField(max_length=300)
    site_url = models.URLField(max_length=1000, blank=True)
    added_at = models.DateTimeField(auto_now_add=True)
    fetched_at = models.DateTimeField(null=True, blank=True)
    # Why the last fetch failed, in words for the owner. Empty if it worked.
    problem = models.CharField(max_length=300, blank=True)
    # What the feed's server gave us last time, sent back so it can answer "nothing new".
    etag = models.CharField(max_length=300, blank=True)
    last_modified = models.CharField(max_length=100, blank=True)

    class Meta:
        ordering = ["title"]

    def __str__(self) -> str:
        return self.title


class Source(models.TextChoices):
    X = "X", "X"
    HACKER_NEWS = "HN", "Hacker News"
    YOUTUBE = "YT", "YouTube"
    RSS = "RSS", "RSS"
    # A page the owner saved by its address (reader/pages.py).
    WEB = "WEB", "Web"
    # An email that arrived at the owner's newsletter address (reader/newsletters.py).
    NEWSLETTER = "NL", "Newsletters"


# Sources whose content is never sent to an AI provider by anything Munim does of its own
# accord (Digest, the judging of topic watches) or across many items (Ask about everything):
# X. Its developer terms (read 2026-12-05; the Agreement last updated 2026-04-27) forbid
# training or fine-tuning a model on its content, say nothing of asking a model a question,
# and restrict passing its content to third parties except in a limited way "via non-automated
# means". So the one exception is the owner asking about one post (`ask.chosen`): that post is
# sent, at their asking.
_KEPT_FROM_AI = (Source.X,)


def may_send(source: str) -> bool:
    """Whether what a source brought may be sent to a model. The one exception is in
    `ask.chosen`: the single post the owner asks about."""
    return source not in _KEPT_FROM_AI


def sendable[M: models.Model](
    rows: models.QuerySet[M], source: str = "source"
) -> models.QuerySet[M]:
    """These rows without what is never sent to a model. `source` is where a row's source is.
    Whatever chooses items for a model begins here."""
    return rows.exclude(**{f"{source}__in": _KEPT_FROM_AI})


class Connection(models.Model):
    """A source that is followed as a whole, not feed by feed: whether the owner has it on, and
    how its last fetch went. A source with no row is off."""

    source = models.CharField(max_length=3, choices=Source.choices, primary_key=True)
    enabled = models.BooleanField(default=False)
    synced_at = models.DateTimeField(null=True, blank=True)
    # Why the last fetch failed, in words for the owner. Empty if it worked.
    problem = models.CharField(max_length=300, blank=True)
    # For a source the owner signs in to: whose account it is, to show; and what Munim needs to
    # act for them, sealed (see munim/vault.py) and never sent to the browser.
    account = models.CharField(max_length=300, blank=True)
    sealed = models.TextField(blank=True)
    # For a source read in order: the last thing kept, so the next fetch goes on from it.
    cursor = models.CharField(max_length=100, blank=True)
    # When the owner last pressed "Check now" for it.
    asked_at = models.DateTimeField(null=True, blank=True)

    def __str__(self) -> str:
        return self.get_source_display()


class Channel(models.Model):
    """A YouTube channel the owner subscribes to, and how much of it has been seen."""

    channel_id = models.CharField(max_length=64, primary_key=True)
    title = models.CharField(max_length=300)
    # The playlist that holds its uploads, which is where new videos are read from.
    uploads = models.CharField(max_length=64)
    # How many videos YouTube said it had when it was last read. It is read again only when
    # this changes, which is what keeps Munim inside Google's daily allowance.
    videos = models.PositiveIntegerField(null=True, blank=True)

    def __str__(self) -> str:
        return self.title


def reply_key(reply: dict[str, Any]) -> str:
    """What a reply is known by across fetches: its author and the moment it was written."""
    return f"{reply['who']} {reply['at']}"


class Tag(models.Model):
    """A word the owner files items and highlights under (owner's request, 2026-12-07; see
    `reader/tags.py`). Kept in lower case, so that one tag is not two by its capitals. One
    with nothing left under it is removed."""

    name = models.CharField(max_length=40, unique=True)

    def __str__(self) -> str:
        return self.name


# What counts as begun and as finished, of the way down an item (`Item.progress`). The last of
# most pages is notes and links, so 95% is done, except in a long one (30 minutes or more), where
# that is still minutes of reading (owner's request, 2026-12-28).
STARTED, NEARLY, FINISHED = 0.02, 0.95, 0.98
# Thirty minutes of text, in letters. The apps go by the minutes themselves (`started`).
LONG_LETTERS = 41_000


# What the owner does with an item that keeps it: it outlives its feed and its first year, and no
# mute hides it. A new way to keep an item is added here.
_KEPT_BY = ("saved_at", "later_at", "highlights", "tags")


def kept(item: str = "") -> models.Q:
    """The items the owner keeps. `item` is the way to them from another row ("items__"). An
    item is found once for each highlight and tag it has, so ask for them `distinct`."""
    found = models.Q()
    for by in _KEPT_BY:
        found |= models.Q(**{f"{item}{by}__isnull": False})
    return found


def not_kept() -> models.Q:
    """The others, each once."""
    return models.Q(**{f"{by}__isnull": True for by in _KEPT_BY})


def begun() -> models.Q:
    """The items begun and not finished."""
    long = GreaterThanOrEqual(Length("body") + Length("said"), LONG_LETTERS)
    return models.Q(progress__gt=STARTED, progress__lt=FINISHED) & (
        models.Q(progress__lt=NEARLY) | models.Q(long)
    )


class Item(models.Model):
    """One thing in the stream: a feed article, or a story from another source."""

    source = models.CharField(max_length=3, choices=Source.choices, default=Source.RSS)
    # The feed it came from. Null for sources that are not feeds.
    feed = models.ForeignKey(
        Feed, on_delete=models.CASCADE, related_name="items", null=True, blank=True
    )
    # Its own identifier at the source, so a re-fetch updates it and does not add it again.
    guid = models.CharField(max_length=1000)
    url = models.URLField(max_length=1000, blank=True)
    # The page it is about: its own, except that a Hacker News story is about the page it links
    # to and not its discussion. `save()` keeps it, for every source but that one.
    leads_to = models.URLField(max_length=1000, blank=True, editable=False)
    title = models.CharField(max_length=500)
    # The text as blocks (see reader/blocks.py), which is what is shown.
    blocks = models.JSONField(default=list, blank=True)
    # The same words as plain text, for search and reading time.
    body = models.TextField(blank=True)
    published_at = models.DateTimeField()
    # When Munim first held it, which is what its age is counted from (see `reader/old.py`):
    # a feed added today brings articles published years ago.
    added_at = models.DateTimeField(default=timezone.now, editable=False)
    # Where it came from, for sources that are not feeds: "612 points", a subreddit, a channel.
    origin = models.CharField(max_length=300, blank=True)
    # Who posted it, where `origin` says something else (Hacker News).
    by = models.CharField(max_length=300, blank=True)
    # A second line beside that, such as "video 18:24". Often empty.
    sub = models.CharField(max_length=100, blank=True)
    # What it mainly is, if not text: "Video" or "Image".
    media = models.CharField(max_length=5, blank=True)
    # How many replies the source says it has, which can be more than are kept below.
    replies = models.PositiveIntegerField(default=0)
    # How far the owner has read, from 0 to 1 of the way down: where it is opened again, on
    # whichever device. It is kept for anything long enough to be worth coming back to.
    progress = models.FloatField(default=0)
    # When the owner last got further in it. Null for what was begun before this was noted.
    reached_at = models.DateTimeField(null=True, blank=True)
    # A video's transcript (see `reader/transcripts.py`): empty until it has been looked for,
    # "wait" if a new video had none yet, then "kept" (it is in `blocks`) or "none". "ask" while
    # one the owner asked for is being fetched, and "fail" if that could not be done. Where a
    # model judges whether it is needed: "want" until it is fetched, or "skip".
    transcript = models.CharField(max_length=4, blank=True, default="")
    # Why the model found that it is not needed, in its own words.
    transcript_why = models.CharField(max_length=300, blank=True, default="")
    # The picture its page publishes for link previews, for an item with no picture of its own
    # (see `reader/previews.py`): null until it has been looked for, empty if the page has none.
    preview = models.URLField(max_length=2000, null=True, blank=True)  # noqa: DJ001  not looked for is not none found
    # The discussion, flattened in reading order: who, at, depth, blocks.
    comments = models.JSONField(default=list, blank=True)
    # The words of the discussion, as plain text, so that search finds what was said in
    # reply. Kept in step with `comments` whenever the item is saved.
    said = models.TextField(blank=True)
    # What a list says of an item without reading its texts and blocks, which are most of its
    # size: how many words it and its discussion have, and whether it has a picture of its own.
    # `save()` keeps both.
    words = models.PositiveIntegerField(default=0, editable=False)
    pictured = models.BooleanField(default=False, editable=False)
    # What the owner has done with it. Null means not read, not saved, not queued.
    read_at = models.DateTimeField(null=True, blank=True)
    saved_at = models.DateTimeField(null=True, blank=True)
    later_at = models.DateTimeField(null=True, blank=True)
    # The owner asked to see it although something they muted matches it (`reader/mutes.py`).
    unmuted = models.BooleanField(default=False)
    # The words of the title, the text and the replies, kept by Postgres itself whenever any
    # of them changes. A word in the title counts for more than one in the text, and that for
    # more than one in a reply.
    search = models.GeneratedField(
        expression=SearchVector("title", weight="A", config=SEARCH_LANGUAGE)
        + SearchVector(Left("body", SEARCHED_CHARACTERS), weight="B", config=SEARCH_LANGUAGE)
        + SearchVector(Left("said", SEARCHED_CHARACTERS), weight="C", config=SEARCH_LANGUAGE),
        output_field=SearchVectorField(),
        db_persist=True,
    )

    # The replies the owner folded, each named by who wrote it and when (see `reply_key`), so
    # a fold holds when the discussion is fetched again and its replies have moved.
    folded = models.JSONField(default=list, blank=True)
    # The owner's tags for it. A tagged item is theirs to keep, as a saved one is.
    tags = models.ManyToManyField(Tag, blank=True, related_name="items")

    class Meta:
        ordering = ["-published_at", "-id"]
        indexes = [GinIndex(fields=["search"], name="item_search")]
        constraints = [
            models.UniqueConstraint(fields=["feed", "guid"], name="one_article_per_feed_entry"),
            models.UniqueConstraint(
                fields=["source", "guid"],
                condition=models.Q(feed__isnull=True),
                name="one_item_per_source_entry",
            ),
        ]

    def __str__(self) -> str:
        return self.title

    def save(self, *args: Any, **kwargs: Any) -> None:
        # What a source sends is kept whatever it holds, except a NUL, which Postgres refuses:
        # one in a title must not stop everything queued behind it.
        for name in ("guid", "url", "title", "body", "origin", "sub"):
            setattr(self, name, getattr(self, name).replace("\x00", ""))
        for reply in self.comments:
            reply["who"] = str(reply["who"]).replace("\x00", "")
        # Nothing has to remember this: whatever writes the replies, their words follow.
        self.said = "\n".join(blocks.text_of(reply["blocks"]) for reply in self.comments)
        self.words = len(self.body.split()) + len(self.said.split())
        self.pictured = any(
            block["type"] in ("image", "video") and bool(block.get("src")) for block in self.blocks
        )
        if {"blocks", "body", "comments"} & {*(kwargs.get("update_fields") or ())}:
            kwargs["update_fields"] = {*kwargs["update_fields"], "said", "words", "pictured"}
        if self.source != Source.HACKER_NEWS:
            self.leads_to = self.url
            # An update of some fields (a feed's article fetched again) that writes the address.
            if "url" in (kwargs.get("update_fields") or ()):
                kwargs["update_fields"] = {*kwargs["update_fields"], "leads_to"}
        super().save(*args, **kwargs)


class Highlight(models.Model):
    """A passage the owner marked, with an optional note: in an item, in the answer to a
    question (`ask`), in a digest or in a book. It is always in exactly one of the four."""

    class Colour(models.TextChoices):
        AMBER = "amber", "Amber"
        BLUE = "blue", "Blue"
        RED = "red", "Red"
        VIOLET = "violet", "Violet"

    class Kind(models.TextChoices):
        HIGHLIGHT = "highlight", "Highlighted"
        UNDERLINE = "underline", "Underlined"
        CIRCLE = "circle", "Circled"
        # A line down the side of a paragraph.
        BAR = "bar", "Marked at the side"
        # Drawn on a picture: `unit` is the picture's number in its address, and there are no words.
        PICTURE = "picture", "Drawn on a picture"
        # A note by itself, beside the paragraph `quote` is.
        NOTE = "note", "A note in the margin"

    class How(models.TextChoices):
        TYPED = "typed", "Typed"
        WRITTEN = "written", "Handwritten"
        SPOKEN = "spoken", "Spoken"

    item = models.ForeignKey(
        Item, null=True, blank=True, on_delete=models.CASCADE, related_name="highlights"
    )
    ask = models.ForeignKey(
        "Ask", null=True, blank=True, on_delete=models.CASCADE, related_name="highlights"
    )
    digest = models.ForeignKey(
        "Digest", null=True, blank=True, on_delete=models.CASCADE, related_name="highlights"
    )
    book = models.ForeignKey(
        "Book", null=True, blank=True, on_delete=models.CASCADE, related_name="highlights"
    )
    # In a book, the letters before it: its page is told from them. Null anywhere else.
    at = models.PositiveIntegerField(null=True, blank=True)
    colour = models.CharField(max_length=6, choices=Colour.choices, default=Colour.AMBER)
    kind = models.CharField(max_length=10, choices=Kind.choices, default=Kind.HIGHLIGHT)
    # The lines as the owner drew them with a Pencil (`Stroke` in reader/api/highlights.py), each
    # placed within its own words or its picture, so that it can be drawn again round them.
    strokes = models.JSONField(default=list, blank=True)
    # Where the passage is. `reply` is null for the item's own text, or the number of the reply
    # it is in. `unit` counts the runs of text there: each paragraph, heading, paragraph of a
    # quotation and list item is one; in an answer, each of its lines that has words; in a
    # digest, its lead and then each section's heading and text. `start` and `end` are
    # characters within that run.
    reply = models.PositiveIntegerField(null=True, blank=True)
    unit = models.PositiveIntegerField()
    start = models.PositiveIntegerField()
    end = models.PositiveIntegerField()
    # The unit it ends in, if that is a later one: `end` is counted there. Null for most.
    end_unit = models.PositiveIntegerField(null=True, blank=True)
    # The words themselves, those of several units on a line each. If the text has changed
    # since (a feed corrected an article, a discussion grew), the passage is found again by these.
    quote = models.TextField(blank=True)
    note = models.TextField(blank=True)
    # How the note was made, and its handwriting if it has any (`Ink` in
    # reader/api/highlights.py). The words read from the handwriting are the note.
    how = models.CharField(max_length=7, choices=How.choices, default=How.TYPED)
    ink = models.JSONField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    # The last day it came back on Today (see reader/highlights.py).
    seen_on = models.DateField(null=True, blank=True)
    # The owner's tags for the highlight itself, apart from its item's.
    tags = models.ManyToManyField(Tag, blank=True, related_name="highlights")

    class Meta:
        ordering = ["-created_at", "-id"]
        constraints = [
            models.CheckConstraint(
                condition=models.Q(
                    item__isnull=False, ask__isnull=True, digest__isnull=True, book__isnull=True
                )
                | models.Q(
                    item__isnull=True, ask__isnull=False, digest__isnull=True, book__isnull=True
                )
                | models.Q(
                    item__isnull=True, ask__isnull=True, digest__isnull=False, book__isnull=True
                )
                | models.Q(
                    item__isnull=True, ask__isnull=True, digest__isnull=True, book__isnull=False
                ),
                name="highlight_in_one_place",
            )
        ]

    def __str__(self) -> str:
        return self.quote[:60] or self.note[:60] or self.kind


class Ask(models.Model):
    """A question the owner asked, and what the model answered from the items in its scope.
    Answered by the worker: until then `answered_at` is empty."""

    class Scope(models.TextChoices):
        EVERYTHING = "everything", "Everything"
        SAVED = "saved", "Saved"
        WEEK = "week", "This week"
        ITEM = "item", "Open item"
        TAG = "tag", "Tag"
        FEED = "feed", "Feed"
        # Asked in an open book, and shown only there (`reader/book_ask.py`).
        BOOK = "book", "Book"

    question = models.TextField()
    scope = models.CharField(max_length=10, choices=Scope.choices)
    # The item asked about, when the scope is one item. The exchange outlives the item.
    item = models.ForeignKey(
        Item, null=True, blank=True, on_delete=models.SET_NULL, related_name="asks"
    )
    # The tag or feed asked about, when the scope is one: by its name, which outlives it.
    named = models.CharField(max_length=300, blank=True)
    feed = models.ForeignKey(Feed, null=True, blank=True, on_delete=models.SET_NULL)
    # The book asked about, when the scope is one. `upto` is how many of its letters may be
    # used, so that nothing is given away: null for all of them. `unit` is where the owner was.
    book = models.ForeignKey(
        "Book", null=True, blank=True, on_delete=models.CASCADE, related_name="asks"
    )
    upto = models.PositiveIntegerField(null=True, blank=True)
    unit = models.PositiveIntegerField(null=True, blank=True)
    # The question this one follows up, if it is a follow-up: it is answered from the same
    # items, with what was said before.
    follows = models.ForeignKey(
        "self", null=True, blank=True, on_delete=models.SET_NULL, related_name="followups"
    )
    # The items the model was given, in the order of their numbers in the prompt.
    given = models.JSONField(default=list, blank=True)
    answer = models.TextField(blank=True)
    # The items the answer cites, in the order of their numbers in it: each as it was then
    # (item, source, title, origin, icon), so a citation survives its item. About a book each is
    # a place in it: quote, unit, char, at, chapter.
    cites = models.JSONField(default=list, blank=True)
    # Why there is no answer, in words for the owner. Empty if there is one.
    problem = models.CharField(max_length=300, blank=True)
    asked_at = models.DateTimeField(auto_now_add=True)
    answered_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["asked_at", "id"]

    def __str__(self) -> str:
        return self.question[:60]


class Worth(models.Model):
    """What a model said when the owner asked whether something is worth reading (see
    `reader/worth.py`): of an item, or of a page seen in a preview and not kept, which is
    known by its address until it is kept. Until it is judged `done_at` is empty."""

    item = models.OneToOneField(
        Item, null=True, blank=True, on_delete=models.CASCADE, related_name="worth"
    )
    # The page's address, for one asked of a preview. Empty for an item's.
    url = models.TextField(blank=True, db_index=True)
    verdict = models.CharField(max_length=10, blank=True)
    why = models.TextField(blank=True)
    # The passages marked: where each is as a highlight's place is (counted in Python's
    # characters), its words, its kind and the reason.
    marks = models.JSONField(default=list, blank=True)
    # How many words were read: a very long text is cut short.
    read = models.PositiveIntegerField(default=0)
    # Why there is no verdict, in words for the owner. Empty if there is one.
    problem = models.CharField(max_length=300, blank=True)
    asked_at = models.DateTimeField(auto_now_add=True)
    done_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["url"], condition=models.Q(item=None), name="one_verdict_of_a_page"
            )
        ]

    def __str__(self) -> str:
        return self.verdict or self.problem or "Being read"


class FactCheck(models.Model):
    """Words the owner asked a model about, and what it said: whether they are right, by the web
    (`reader/facts.py`), or what they mean, in simple words (`reader/explain.py`). Until it has
    answered `done_at` is empty."""

    class Kind(models.TextChoices):
        FACT = "fact", "Fact check"
        EXPLAIN = "explain", "Explain"

    kind = models.CharField(max_length=7, choices=Kind.choices, default=Kind.FACT)
    # One of the two. Only an explanation can be of a book.
    item = models.ForeignKey(
        Item, null=True, blank=True, on_delete=models.CASCADE, related_name="checks"
    )
    book = models.ForeignKey(
        "Book", null=True, blank=True, on_delete=models.CASCADE, related_name="checks"
    )
    # Of an explanation: 1 for the simpler one asked for after the first.
    level = models.PositiveSmallIntegerField(default=0)
    # Where the words are, and the words, as a highlight's are.
    reply = models.PositiveIntegerField(null=True, blank=True)
    unit = models.PositiveIntegerField()
    start = models.PositiveIntegerField()
    end = models.PositiveIntegerField()
    # The unit it ends in, if that is a later one: `end` is counted there. Null for most.
    end_unit = models.PositiveIntegerField(null=True, blank=True)
    quote = models.TextField()
    verdict = models.CharField(max_length=12, blank=True)
    # What the sources show, or the explanation.
    why = models.TextField(blank=True)
    # The hard words of an explanation, as {term, means}.
    terms = models.JSONField(default=list, blank=True)
    # The pages it rests on, as {url, title, says}; until it has answered, those found so far.
    sources = models.JSONField(default=list, blank=True)
    # Why there is no verdict, in words for the owner. Empty if there is one.
    problem = models.CharField(max_length=300, blank=True)
    asked_at = models.DateTimeField(auto_now_add=True)
    done_at = models.DateTimeField(null=True, blank=True)

    def __str__(self) -> str:
        return self.verdict or self.problem or "Being checked"


class Discovery(models.Model):
    """What the owner wanted to read about, and the pieces found for it on the internet
    (`reader/discover.py`). Until it has been looked for `done_at` is empty."""

    class Again(models.TextChoices):
        FIRST = "", "The first look"
        MORE = "more", "More, as the owner asked"
        WEEK = "week", "What is new, once a week"

    question = models.CharField(max_length=500)
    # What was chosen beside it: kinds of piece by name, how new, how well the owner knows the
    # subject, and how many.
    kinds = models.JSONField(default=list, blank=True)
    since = models.CharField(max_length=5, default="any")
    level = models.CharField(max_length=8, default="new")
    size = models.CharField(max_length=5, default="few")
    # Which look this is, and what was asked for instead of what the last one brought.
    again = models.CharField(max_length=4, choices=Again.choices, blank=True, default="")
    wants = models.CharField(max_length=300, blank=True, default="")
    # What it is doing now, as {did, what}.
    steps = models.JSONField(default=list, blank=True)
    lead = models.TextField(blank=True)
    # As {url, title, site, minutes, date, picture, feed, group, asked, why}, and `gone` once the
    # owner said it is not for them.
    pieces = models.JSONField(default=list, blank=True)
    # What was looked at and not brought, as {url, title, why}.
    left = models.JSONField(default=list, blank=True)
    looked = models.PositiveIntegerField(default=0)
    # Whether it is looked for again each week.
    keep = models.BooleanField(default=False)
    problem = models.CharField(max_length=300, blank=True)
    asked_at = models.DateTimeField(default=timezone.now)
    done_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-asked_at", "-id"]
        verbose_name_plural = "discoveries"

    def __str__(self) -> str:
        return self.question


class Digest(models.Model):
    """What came in, written up by a model for the owner: one a day, and one a week."""

    class Kind(models.TextChoices):
        DAILY = "daily", "Daily"
        WEEKLY = "weekly", "Weekly"

    kind = models.CharField(max_length=6, choices=Kind.choices)
    # The date it is for, on the owner's own clock: there is one of each kind for a day.
    day = models.DateField()
    lead = models.TextField(blank=True)
    # Each section as {head, text, cites}; a cite is an item as it was then (see Ask.cites).
    sections = models.JSONField(default=list, blank=True)
    # Why nothing was written, in words for the owner. Empty if something was.
    problem = models.CharField(max_length=300, blank=True)
    written_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-day", "-id"]
        constraints = [
            models.UniqueConstraint(fields=["kind", "day"], name="one_digest_of_a_kind_a_day")
        ]

    def __str__(self) -> str:
        return f"{self.kind} {self.day}"


class Watch(models.Model):
    """Something the owner wants to hear of: a keyword, a person or a topic."""

    class Kind(models.TextChoices):
        # Matched by its words, as the Stream's search finds them.
        KEYWORD = "keyword", "Keyword"
        # Matched by who published an item or replied to it.
        PERSON = "person", "Person"
        # Judged by a model: what an item is about, not the words in it.
        TOPIC = "topic", "Topic"

    name = models.CharField(max_length=100, unique=True)
    kind = models.CharField(max_length=7, choices=Kind.choices)
    on = models.BooleanField(default=True)
    # The newest item it has looked at: later ones are still to be looked at.
    checked_to = models.PositiveBigIntegerField(default=0)
    # Whether X is searched for it too, which the owner pays X for, and when it last was. A
    # keyword or a person only (see reader/x.py).
    on_x = models.BooleanField(default=False)
    x_looked_at = models.DateTimeField(null=True, blank=True)
    # Why a topic could not be judged the last time, in words for the owner. Empty otherwise.
    problem = models.CharField(max_length=300, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at", "id"]

    def __str__(self) -> str:
        return self.name


class Match(models.Model):
    """An item that matches a watch."""

    watch = models.ForeignKey(Watch, on_delete=models.CASCADE, related_name="matches")
    item = models.ForeignKey(Item, on_delete=models.CASCADE, related_name="matches")
    # Whether a model judged it a match, and not the watch's words: then it is AI's say-so.
    judged = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["watch", "item"], name="one_match_of_an_item_a_watch")
        ]

    def __str__(self) -> str:
        return f"{self.watch}: {self.item}"


class Link(models.Model):
    """A page some item links to, and what it is called. Kept so that a link can be shown by
    its title without the page being fetched again. Of the page itself nothing is kept, but
    for the first few pages a Hacker News post links to: their article, to be read under it."""

    # The address's hash: an address can be longer than an index allows.
    key = models.CharField(max_length=64, unique=True)
    url = models.TextField()
    # Empty if the page could not be read or has no title.
    title = models.CharField(max_length=200, blank=True)
    read_at = models.DateTimeField()
    # The page's article as blocks, without its pictures (see `reader/links.py`). Null until
    # it has been looked for; empty if the page has none that could be kept.
    blocks = models.JSONField(null=True, blank=True)

    def __str__(self) -> str:
        return self.title or self.url


class Activity(models.Model):
    """One line of what Munim fetched: a run of a source, a search of X, or a page the owner
    saved. A call to a model is not here: `ai.Usage` already keeps each one."""

    at = models.DateTimeField(default=timezone.now, db_index=True)
    source = models.CharField(max_length=3, choices=Source.choices)
    # What was asked for: "12 feeds", a watch's name, a page's address.
    what = models.CharField(max_length=300)
    # How many new items came of it. For X, how many posts it returned: what was charged for.
    found = models.PositiveIntegerField(default=0)
    # Why it gave nothing, or what went wrong on the way, in words for the owner.
    problem = models.TextField(blank=True)

    class Meta:
        verbose_name_plural = "activity"

    def __str__(self) -> str:
        return f"{self.source} {self.what}"


class PassedSite(models.Model):
    """A site the owner said not to suggest following again (reader/suggest.py)."""

    host = models.CharField(max_length=253, unique=True)
    at = models.DateTimeField(auto_now_add=True)

    def __str__(self) -> str:
        return self.host


class Mute(models.Model):
    """Something the owner never wants to see (`reader/mutes.py`)."""

    class Kind(models.TextChoices):
        WORD = "word", "Word or phrase"
        SITE = "site", "Site"
        PERSON = "person", "Person"

    kind = models.CharField(max_length=6, choices=Kind.choices)
    name = models.CharField(max_length=300)
    at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-at", "-id"]
        constraints = [
            models.UniqueConstraint(Lower("name"), "kind", name="one_mute_for_one_thing")
        ]

    def __str__(self) -> str:
        return self.name


class How(models.TextChoices):
    """What is done with something new: nothing, a place in the daily summary, or a
    notification at once."""

    OFF = "off", "Off"
    SUMMARY = "summary", "Summary"
    NOW = "now", "At once"


class NotifyRule(models.Model):
    """How the owner wants to hear of a group of things ("RSS"), or of one of its own (`which`:
    a feed, a sender) that is set apart from it. A group with no row is off."""

    group = models.CharField(max_length=3)
    # Empty for the group itself.
    which = models.CharField(max_length=300, blank=True)
    how = models.CharField(max_length=7, choices=How.choices)
    # Only what arrives after it was chosen is told of.
    since = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["group", "which"], name="one_rule_for_one_thing")
        ]

    def __str__(self) -> str:
        return f"{self.group} {self.which}: {self.how}"


class Notify(models.Model):
    """What holds for every notification, and where sending them stands. There is one row."""

    # Nothing is sent from 22:00 to 7:00 on the owner's clock.
    quiet = models.BooleanField(default=True)
    # How many are sent at once in a day, before the rest wait for the summary; 0 for no limit.
    at_most = models.PositiveSmallIntegerField(default=5)
    # The hour the summary is sent, on the owner's clock.
    summary_at = models.PositiveSmallIntegerField(default=18)
    # Whether a notification says the title, or only where it is from.
    titles = models.BooleanField(default=True)
    # The day of the last summary, and of the count of those sent at once.
    summed_on = models.DateField(null=True, blank=True)
    counted_on = models.DateField(null=True, blank=True)
    sent = models.PositiveSmallIntegerField(default=0)
    # What does not work ("RSS 5"), since when, and whether the owner was told.
    trouble = models.JSONField(default=dict, blank=True)

    def __str__(self) -> str:
        return "notifications"

    @classmethod
    def load(cls) -> "Notify":
        return cls.objects.get_or_create(pk=1)[0]


class Notice(models.Model):
    """One thing to tell the owner of, waiting or told. Kept a few days once told, so that
    nothing is told twice."""

    group = models.CharField(max_length=3)
    which = models.CharField(max_length=300, blank=True)
    # What it is from, as the owner knows it: a sender, a feed, a watch.
    name = models.CharField(max_length=300)
    item = models.OneToOneField(Item, null=True, blank=True, on_delete=models.CASCADE)
    digest = models.OneToOneField(Digest, null=True, blank=True, on_delete=models.CASCADE)
    # What it says, when it is about no item.
    says = models.CharField(max_length=300, blank=True)
    how = models.CharField(max_length=7, choices=How.choices)
    made_at = models.DateTimeField(default=timezone.now)
    told_at = models.DateTimeField(null=True, blank=True)

    def __str__(self) -> str:
        return f"{self.group} {self.name}"


class Sender(models.Model):
    """Who a newsletter comes from, known by the address it is sent from. Mail from a blocked
    sender is not kept."""

    address = models.CharField(max_length=320, unique=True)
    name = models.CharField(max_length=300)
    blocked = models.BooleanField(default=False)
    emails = models.PositiveIntegerField(default=0)
    last_at = models.DateTimeField(null=True, blank=True)
    # Where its last email said a one-click unsubscribe is sent, if it offered one and was
    # really signed by its sender. Empty otherwise.
    unsubscribe = models.URLField(max_length=1000, blank=True)
    unsubscribed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["name", "id"]

    def __str__(self) -> str:
        return self.name


class Book(models.Model):
    """A book the owner put on their shelf (`reader/books.py`). It is no `Item`: it has no
    place in the Stream, a digest or the mutes, and is never removed for its age."""

    class Shelf(models.TextChoices):
        READING = "reading", "Reading"
        WANT = "want", "Want to read"
        DONE = "done", "Finished"

    class Cover(models.TextChoices):
        DRAWN = "", "Drawn by Munim"
        FILE = "file", "From the file"
        FOUND = "found", "From Open Library"

    # The hash of the file it came as, so that one file is on the shelf once.
    key = models.CharField(max_length=64, unique=True)
    title = models.CharField(max_length=500)
    author = models.CharField(max_length=300, blank=True)
    # When it was first published: from Open Library.
    year = models.IntegerField(null=True, blank=True)
    # What it is about, from Open Library or else from the file, and which of them.
    about = models.TextField(blank=True)
    about_in_file = models.BooleanField(default=False)
    # The series it is in, and its number there as it is written ("2", "2.5").
    series = models.CharField(max_length=300, blank=True, default="")
    series_number = models.CharField(max_length=10, blank=True, default="")
    publisher = models.CharField(max_length=300, blank=True, default="")
    translator = models.CharField(max_length=300, blank=True, default="")
    # A few words for what kind of book it is.
    genres = models.JSONField(default=list, blank=True)
    isbn = models.CharField(max_length=13, blank=True)
    # Its work at Open Library ("/works/OL52267W"), once it was found there.
    work = models.CharField(max_length=50, blank=True)
    language = models.CharField(max_length=20, blank=True)
    # The file as it came: its name, its kind ("EPUB", "MOBI", "AZW3") and its bytes.
    name = models.CharField(max_length=300)
    format = models.CharField(max_length=4)
    size = models.PositiveIntegerField()
    cover = models.CharField(max_length=5, choices=Cover.choices, blank=True, default="")
    # Its table of contents: each line's words, depth, unit and letters before it.
    contents = models.JSONField(default=list, blank=True)
    # The names of its pictures inside the file, in their order.
    images = models.JSONField(default=list, blank=True)
    # How long it is, in letters. Pages and time are reckoned from it, so that they are the
    # same on every device and at every size of text. Counted in UTF-16 units, as places are.
    letters = models.PositiveIntegerField()
    shelf = models.CharField(max_length=7, choices=Shelf.choices, default=Shelf.WANT)
    # The owner's stars, 1 to 5; 0 for none.
    rating = models.PositiveSmallIntegerField(default=0)
    # Where the owner is: the unit and the character in it, and the letters before that.
    unit = models.PositiveIntegerField(default=0)
    char = models.PositiveIntegerField(default=0)
    at = models.PositiveIntegerField(default=0)
    added_at = models.DateTimeField(default=timezone.now)
    # Whether it came by mail (`reader/book_mail.py`).
    mailed = models.BooleanField(default=False)
    read_at = models.DateTimeField(null=True, blank=True)
    finished_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-added_at", "-id"]

    def __str__(self) -> str:
        return self.title


class BookMail(models.Model):
    """Books by mail, in one row (`reader/book_mail.py`): where they are sent and by whom, as
    the owner set it, and how far that mail was read. Off without an address."""

    address = models.CharField(max_length=320, blank=True)
    senders = models.JSONField(default=list, blank=True)
    cursor = models.CharField(max_length=100, blank=True)
    # Why the last book mailed is not on the shelf, or the mail was not read, in words for the
    # owner. Empty once one was added.
    problem = models.CharField(max_length=500, blank=True)

    def __str__(self) -> str:
        return self.cursor


class BookPart(models.Model):
    """A piece of a book that begins on a page of its own: a chapter, or a file of the book.
    They are apart so that a long novel is never sent or laid out whole."""

    book = models.ForeignKey(Book, on_delete=models.CASCADE, related_name="parts")
    n = models.PositiveIntegerField()
    # The chapter it is in, and whether that begins here.
    title = models.CharField(max_length=300, blank=True)
    begins = models.BooleanField(default=False)
    # Its first unit, counted through the whole book, and the letters before it.
    first = models.PositiveIntegerField()
    start = models.PositiveIntegerField()
    blocks = models.JSONField(default=list)

    class Meta:
        ordering = ["n"]
        constraints = [models.UniqueConstraint(fields=["book", "n"], name="one_part_a_number")]

    def __str__(self) -> str:
        return f"{self.book}: {self.n}"


class BookSession(models.Model):
    """One sitting with a book: how long, and which of its letters were read. It goes on for as
    long as the pages do (`books.count_page`)."""

    book = models.ForeignKey(Book, on_delete=models.CASCADE, related_name="sessions")
    began_at = models.DateTimeField()
    ended_at = models.DateTimeField()
    seconds = models.PositiveIntegerField(default=0)
    # What was read: [from, to] in letters of the book, in order and apart from each other, and
    # how many letters that is.
    pieces = models.JSONField(default=list)
    letters = models.PositiveIntegerField(default=0)
    # If it was read aloud to the owner: the seconds it would have taken at normal speed. Nothing
    # if they read it themselves.
    plain = models.PositiveIntegerField(null=True, default=None)

    class Meta:
        ordering = ["began_at", "id"]

    def __str__(self) -> str:
        return f"{self.book}: {self.began_at}"


class Bookmark(models.Model):
    """A page of a book the owner wants to find again, by the place it begins at."""

    book = models.ForeignKey(Book, on_delete=models.CASCADE, related_name="bookmarks")
    unit = models.PositiveIntegerField()
    char = models.PositiveIntegerField()
    at = models.PositiveIntegerField()
    # The words it begins with.
    words = models.CharField(max_length=200)
    made_at = models.DateTimeField(default=timezone.now)

    class Meta:
        ordering = ["at"]
        constraints = [
            models.UniqueConstraint(fields=["book", "unit", "char"], name="one_bookmark_a_place")
        ]

    def __str__(self) -> str:
        return self.words
