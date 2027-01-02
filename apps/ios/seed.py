"""What the iOS app's interface tests read: an owner and a few made-up items of every kind.

For the disposable test server only (`pnpm test-stack:server`, which empties its database on
every start). From apps/server:
    MUNIM_DEBUG=1 MUNIM_DB_NAME=munim_e2e uv run python manage.py shell < ../ios/seed.py
"""

import os
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from django.contrib.auth.models import User
from django.contrib.sessions.backends.db import SessionStore
from django.contrib.sessions.models import Session
from django.utils import timezone

from account.auth import OWNER
from account.models import Device
from reader import ask, blocks, books, links
from ai.models import Usage
from reader.models import Activity, Ask, Book, BookPart, BookSession, Digest, Discovery, FactCheck, Feed, Highlight, Item, Link, Match, Mute, NotifyRule, Source, Tag, Watch, Worth

PASSPHRASE = "four unrelated words"

if not User.objects.filter(username=OWNER).exists():
    User.objects.create_superuser(OWNER, password=PASSPHRASE)

# Every run starts from the same items, whatever the last one saved, read or folded, and with
# the same two browsers signed in besides the app, for it to revoke.
Item.objects.all().delete()
Feed.objects.all().delete()
Watch.objects.all().delete()
Digest.objects.all().delete()
Ask.objects.all().delete()
Discovery.objects.all().delete()
Activity.objects.all().delete()
Usage.objects.all().delete()
Session.objects.all().delete()
Device.objects.all().delete()
Link.objects.all().delete()
Tag.objects.all().delete()
Mute.objects.all().delete()
NotifyRule.objects.all().delete()
Book.objects.all().delete()
for browser in (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36",
    "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0",
):
    signed_in = SessionStore()
    signed_in.create()
    Device.objects.create(session_key=signed_in.session_key, user_agent=browser)
now = timezone.now()


def reply(who: str, depth: int, text: str, hours: float) -> dict[str, object]:
    return {"who": who, "at": (now - timedelta(hours=hours)).isoformat(), "depth": depth, "blocks": blocks.from_html(f"<p>{text}</p>")}


def item(source: str, guid: str, title: str, html: str, hours: float, **more: object) -> None:
    text = blocks.from_html(html)
    Item.objects.update_or_create(
        guid=guid,
        defaults={"source": source, "title": title, "blocks": text, "body": blocks.text_of(text), "published_at": now - timedelta(hours=hours), **more},
    )


discussion = [
    reply("lena_builds", 0, "I moved when the fifth app started showing me things twice. One list, one read state.", 2.5),
    reply("tin_orchard", 1, "Same. The read state is the feature. Everything else is a list.", 2.2),
    reply("okonkwo_dev", 2, "Until sync breaks and everything is unread again.", 2.0),
    reply("marrow_k", 1, "I tried, and went back after a month.", 1.9),
    reply("pale_fern", 2, "What made you go back?", 1.7),
    reply("marrow_k", 3, "Search. None of them searched replies.", 1.5),
    reply("quiet_harbor", 0, "RSS never left. What changed is that I stopped pretending the other four were optional.", 1.0),
]
item(
    Source.HACKER_NEWS,
    "hn-1",
    "What finally got you to move your feeds off five different apps?",
    '<p>I kept five readers for years. What made you give up and put it all in one place, and what did you lose?</p>'
    '<p><a href="https://lowtech.example/a-year">https://lowtech.example/a-year</a></p>',
    3,
    url="https://news.ycombinator.com/item?id=1",
    origin="pale_fern",
    sub="241 points",
    replies=len(discussion),
    comments=discussion,
)
item(
    Source.RSS,
    "rss-1",
    "A year of running my own feed reader",
    "<p>Twelve months ago I moved every feed I follow onto <strong>one small server</strong> at home. I expected to spend my weekends repairing it.</p>"
    "<p>Instead, the thing I maintain most is the list of what I chose to <em>stop</em> reading. The software has needed almost nothing, as <a href=\"https://lowtech.example/why\">I guessed last spring</a>.</p>"
    "<h2>What broke</h2>"
    "<p>Two feeds changed their address without a redirect, and one publisher began sending only the first paragraph.</p>"
    "<ul><li>One feed moved to a new address</li><li>One started sending summaries</li><li>One stopped altogether</li></ul>"
    "<blockquote>A reader you run yourself fails quietly, which is the only kind of failure I can live with.</blockquote>"
    "<h3>The whole of my upkeep</h3>"
    "<pre>docker compose pull\ndocker compose up -d</pre>"
    "<p>That is run on the first Sunday of the month, with <code>cron</code> reminding me.</p>"
    # A link to another place in the same page: it leads to the heading with its words.
    "<p>Back to <a href=\"https://lowtech.example/a-year#what-broke\">the breakages</a>.</p>"
    # A table of words, wider than a phone.
    "<table><thead><tr><th>Month</th><th>What broke</th><th>Time lost</th><th>Fixed by</th></tr></thead>"
    "<tbody><tr><td>March</td><td>Two feeds moved without a redirect</td><td>34 min</td><td>New addresses</td></tr>"
    "<tr><td>July</td><td>A publisher sent summaries only</td><td>9 min</td><td>Nothing: left as it is</td></tr></tbody></table>"
    # A piece of code in a language that can be told, which is coloured by its parts.
    "<pre>import feedparser\n\ndef newest(url, most=5):\n    # The feed's latest entries.\n    feed = feedparser.parse(url)\n    return feed.entries[:most] if feed else None\n</pre>"
    # A link to a page that is kept already: its preview is shown from what is kept.
    "<p>There is more in <a href=\"https://essays.example/great-work\">a longer essay</a>.</p>",
    4,
    url="https://lowtech.example/a-year",
    origin="Low Tech Notes",
)
item(
    Source.YOUTUBE,
    "yt-1",
    "Building a home server rack from scratch",
    "<p>Twelve units, two shelves and far too many cable ties. This is the full build, from the bare frame to the first boot.</p>"
    # Long enough to be folded to its first lines.
    "<p>Every mistake is left in. The parts list, the wiring diagram and the spreadsheet of what it all cost are linked below, with the three things I would do differently if I built it again this year.</p>"
    "<p>Chapters, sponsors and the music are listed at the end.</p>",
    5,
    url="https://www.youtube.com/watch?v=example",
    origin="Studio Kiln",
    sub="video 18:24",
    media="Video",
)
# As YouTube's items are kept: the video first, by its still, then the words. A real, old video,
# so that pressing Play has a player to load.
video = Item.objects.get(guid="yt-1")
video.blocks = [
    {"type": "video", "src": "https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg", "alt": video.title, "video": "jNQXAC9IVRw"},
    *video.blocks,
    # Its transcript, as the worker keeps one: under its heading, after the description.
    *blocks.from_html("<h2>Transcript (automatic captions)</h2><p>all right so here we are in front of the rack and the first thing to say is that it is heavier than it looks</p><p>the second thing is that you should measure the doorway before you build it</p>"),
]
video.transcript = "kept"
video.save()
# One whose transcript a model found not to be needed. Read already, so that no list of what is
# unread has it.
item(
    Source.YOUTUBE,
    "yt-2",
    "Introducing a small camera",
    "<p>A larger sensor, a battery that lasts two days and a quieter shutter.</p>",
    30,
    url="https://www.youtube.com/watch?v=example-2",
    origin="Studio Kiln",
    sub="video 2:14",
    media="Video",
    read_at=now - timedelta(hours=29),
    transcript="skip",
    transcript_why="The description already lists everything that is new.",
)
film = Item.objects.get(guid="yt-2")
film.blocks = [{**video.blocks[0], "alt": film.title}, *film.blocks]
film.save()
item(
    Source.NEWSLETTER,
    "<sample-88@lowtech.example>",
    "A year on paper",
    "<p>For a year I have kept every note on paper, and it has changed how much I write down.</p>"
    # As newsletters link: through an address that counts the press, with the page's own in it.
    '<p>Also worth a read: <a href="https://count.example/CL0/https:%2F%2Flowtech.example%2Fa-year%3Futm_source=weekly/1/abc">a year of feeds</a>.</p>',
    6,
    origin="Low Tech Weekly",
)
item(
    Source.WEB,
    "https://essays.example/great-work",
    "How to do great work",
    # Long, and half read: its place is kept, and it is opened there again.
    "<p>The first step is to decide what to work on. The work you choose needs to have three qualities.</p>"
    # Under three headings, which is enough for a list of them to move by.
    + "".join(
        {11: "<h2>Choosing what to work on</h2>", 21: "<h2>Keeping going</h2>", 31: "<h2>Finishing</h2>"}.get(n, "")
        + f"<p>Part {n}. Curiosity is the best guide: follow what you find most interesting, and keep going past the point where others stop, because the frontier is nearer than it looks from far away.</p>"
        for n in range(1, 45)
    ),
    26,
    url="https://essays.example/great-work",
    origin="essays.example",
    later_at=now - timedelta(hours=20),
    progress=0.5,
)
item(
    Source.HACKER_NEWS,
    "hn-2",
    "Show HN: A local-first archive for everything you read",
    "<p>I built this over two years. It keeps the page, the discussion and your notes in one place.</p>"
    # A page nothing has looked at yet (the test stack runs no worker): its place says it is coming.
    '<p><a href="https://archive.example/about">https://archive.example/about</a></p>',
    8,
    url="https://news.ycombinator.com/item?id=2",
    origin="sorrel_w",
    sub="612 points",
    saved_at=now - timedelta(hours=7),
    read_at=now - timedelta(hours=7),
)
# One highlight with a note, in the article, for the app to mark, open and list.
article = Item.objects.get(guid="rss-1")
quote = "fails quietly"
unit = 7  # before the quotation come two paragraphs, a heading, a paragraph and three list items
start = "A reader you run yourself fails quietly, which is the only kind of failure I can live with.".index(quote)
marked = Highlight.objects.create(item=article, unit=unit, start=start, end=start + len(quote), quote=quote, note="The whole case for self-hosting.")
# And one as an iPad makes them: circled, with a note that was spoken.
circled = "one publisher"
at = "Two feeds changed their address without a redirect, and one publisher began sending only the first paragraph.".index(circled)
Highlight.objects.create(item=article, unit=3, start=at, end=at + len(circled), quote=circled, kind="circle", note="Ask them for the whole text.", how="spoken")
# The highlight has a tag of its own, which the Library lists.
marked.tags.add(Tag.objects.create(name="worth keeping"))
article.feed = Feed.objects.create(url="https://lowtech.example/feed.xml", title="Low Tech Notes", site_url="https://lowtech.example/", fetched_at=now - timedelta(minutes=14))
article.save()
Feed.objects.create(url="https://slow.example/feed.xml", title="The Slow Server", problem="The address answers 404.")

# Two watches with a match each, one of them a topic a model judged, and one watch that is off.
discussion_item = Item.objects.get(guid="hn-1")
sync = Watch.objects.create(name="read state", kind=Watch.Kind.KEYWORD)
Match.objects.create(watch=sync, item=discussion_item)
topic = Watch.objects.create(name="self-hosting", kind=Watch.Kind.TOPIC)
Match.objects.create(watch=topic, item=article, judged=True)
Watch.objects.create(name="pgvector", kind=Watch.Kind.KEYWORD, on=False)

# Today's digest, as the worker would have written it, with what each section drew on. Today
# is the day on this Mac's clock, which is the simulator's: the server's own day is UTC's, and
# for some hours of each day that is another one.
here = ZoneInfo(os.path.realpath("/etc/localtime").split("zoneinfo/")[-1])
Digest.objects.create(
    kind=Digest.Kind.DAILY,
    day=datetime.now(here).date(),
    lead="Six new items since yesterday. The longest discussion is about moving every feed into one reader.",
    sections=[
        {"head": "Threads worth opening", "text": "Most replies value one read state over any feature.", "cites": [ask.told(discussion_item)]},
        {"head": "From your feeds", "text": "A calm account of a year of running a reader at home.", "cites": [ask.told(article)]},
        {"head": "Video", "text": "One new video: a server rack built from the bare frame.", "cites": [ask.told(video)]},
    ],
)
# Two conversations as the worker would have left them: one about the discussion, with a
# follow-up, whose answers quote its replies; and one about nothing in particular.
answer, cites = ask.cited(
    'Most replies value one read state over any single feature [1 "The read state is the feature"].\n\n'
    'The cost people name is sync: when it breaks, everything is unread again [1 "Until sync breaks"].',
    [discussion_item],
)
first = Ask.objects.create(question="Summarize this thread", scope=Ask.Scope.ITEM, item=discussion_item, answer=answer, cites=cites, answered_at=now)
answer, cites = ask.cited('One reader went back after a month, for want of search in replies [1 "None of them searched replies"].', [discussion_item])
Ask.objects.create(question="Did anyone go back?", scope=Ask.Scope.ITEM, item=discussion_item, follows=first, answer=answer, cites=cites, answered_at=now)
answer, cites = ask.cited("You saved one piece about archives: a local-first archive built over two years [1].", [Item.objects.get(guid="hn-2")])
Ask.objects.create(question="What did I save about archives?", scope=Ask.Scope.SAVED, answer=answer, cites=cites, answered_at=now)
# A morning of the activity log: runs of each source, a search of X, a page refused, two calls.
for minutes, source, what, found, problem in [
    (6, Source.RSS, "2 feeds", 1, "The Slow Server: The address answers 404."),
    (6, Source.HACKER_NEWS, "Front page", 2, ""),
    (31, Source.WEB, "https://thin.example/login", 0, "This page has too little text to keep."),
    (48, Source.X, "read state", 3, ""),
    (53, Source.YOUTUBE, "Subscriptions", 1, ""),
    (66, Source.RSS, "2 feeds", 0, ""),
]:
    Activity.objects.create(source=source, what=what, found=found, problem=problem, at=now - timedelta(minutes=minutes))
Usage.objects.create(feature="ask", provider="openai", model="made-up-large", tokens_in=18400, tokens_out=620, cost="0.0582", at=now - timedelta(minutes=2))
Usage.objects.create(feature="watch", provider="openai", model="made-up-small", tokens_in=2100, tokens_out=40, at=now - timedelta(minutes=60))
print(Item.objects.count(), "items")


# A discussion the owner asked about, with what a model said of it (the test stack has no key).
judged = [
    reply("kmarsh", 0, "I maintained the old planner for four years. The change only helps when the join list is short.", 60),
    reply("throwaway88", 0, "Postgres has always been slow, everyone serious moved on years ago.", 59),
]
# With a picture, to draw on. Its address leads nowhere, so its place is shown empty.
item(
    Source.HACKER_NEWS,
    "hn-judged",
    "Postgres 19: what changed in the planner",
    '<p>The release notes for the planner, in one place.</p><img src="https://planner.example/chart.png" alt="Time by version">',
    61,
    url="https://news.ycombinator.com/item?id=19",
    origin="planner_fan",
    sub="214 points",
    replies=len(judged),
    comments=judged,
)
Worth.objects.create(
    item=Item.objects.get(guid="hn-judged"),
    verdict="replies",
    why="The discussion says when the change helps, from people who measured it.",
    done_at=timezone.now(),
    read=40,
    marks=[
        {"reply": n, "unit": 0, "start": 0, "end": len(words), "words": words, "kind": kind, "why": why}
        for n, kind, why in (
            (0, "good", "First-hand, over four years, and it says when the claim stops being true, which few of the other replies here do."),
            (1, "low", "A sweeping claim with no example."),
        )
        for words in [judged[n]["blocks"][0]["spans"][0]["text"]]
    ],
)

said = judged[1]["blocks"][0]["spans"][0]["text"]
FactCheck.objects.create(
    item=Item.objects.get(guid="hn-judged"),
    reply=1,
    unit=0,
    start=0,
    end=len(said),
    quote=said,
    verdict="contradicted",
    why="Measurements by several people show otherwise. The oldest of them found it slower only for one kind of query, and that was mended years ago.",
    sources=[{"url": "https://bench.example/", "title": "A year of benchmarks", "says": "Times both over the same data, on three machines, and publishes how it was done."}, {"url": "https://notes.example/", "title": "What changed in the planner since version nine, and what it means for older queries", "says": "Lists each release and what it made quicker, with the figures."}],
    done_at=timezone.now(),
)

# And what a model said of other words of it, simply.
judged = Item.objects.get(guid="hn-judged")
first = judged.comments[0]["blocks"][0]["spans"][0]["text"]
FactCheck.objects.create(
    kind="explain",
    item=judged,
    reply=0,
    unit=0,
    start=0,
    end=len(first),
    quote=first,
    why="They have used it for years and it has not let them down.",
    terms=[{"term": "Planner", "means": "the part that decides how to look something up"}],
    done_at=timezone.now(),
)

# What a model found for something the owner wanted to read about.
Discovery.objects.create(
    question="How did people keep time before clocks?",
    lead="Writers agree on the tools, and differ on how exact people wanted to be.",
    looked=14,
    pieces=[
        {"url": f"https://almanac.example/{n}", "title": title, "site": "Almanac Review", "minutes": minutes, "date": "2023-05-04", "picture": "", "feed": "", "group": group, "asked": "", "why": why}
        for n, title, minutes, group, why in (
            (1, "The hour that changed length", 9, "start", "The clearest short account, and it says where it is unsure."),
            (2, "A clock made of water", 12, "start", "Shows the working parts, so that the later pieces make sense."),
            (3, "Bells, not dials: the day in a monastery", 31, "deeper", "Built on the houses' own rule books."),
            (4, "We overrate how vague the past was", 7, "other", "Disagrees with the first, and names its sources."),
        )
    ],
    left=[{"url": "https://shop.example/", "title": "Sundials for sale", "why": "A shop."}],
    done_at=timezone.now(),
)

# The page the first post links to, as the worker would have kept it once the post was opened
# (the test stack runs no worker): its article, to be read folded under the post.
Link.objects.create(
    key=links.key_of("https://lowtech.example/a-year"),
    url="https://lowtech.example/a-year",
    title="Why feeds outlast their readers",
    read_at=timezone.now(),
    blocks=blocks.from_html(
        "<p>Feeds outlast the apps that read them, because a feed asks nothing of its reader.</p>"
        "<p>An app is a promise that someone will keep paying for a server.</p>"
        "<p>A feed is a file. It is there for as long as the site is.</p>"
        "<p>That is why the oldest things I read are the ones I still can.</p>"
        "<p>The linked page ends here, well below its fold.</p>",
        "https://lowtech.example/a-year",
    ),
)

# A book, straight into the database: the server keeps its files elsewhere. Every paragraph says
# which it is, so that a test can tell what is on a page.
CHAPTERS = ("The hall", "What the paper said", "Eleven minutes")
FILLER = "Nobody in the house spoke of it, and the day went on as days do, with the doors open and the kettle on."


def words(text: str, **more: object) -> dict[str, object]:
    return {"text": text, "marks": [], "href": None, **more}


def chapter(n: int, name: str) -> list[dict[str, object]]:
    made: list[dict[str, object]] = [{"type": "heading", "level": 2, "spans": [words(name)]}]
    for i in range(1, 31):
        said = [words(f"Chapter {n}, paragraph {i}. The eddying clock was slow. {FILLER} {FILLER}")]
        if (n, i) == (1, 2):
            # A mark that leads to the third chapter.
            said.append(words("*", to=2 * 31))
        made.append({"type": "paragraph", "spans": said})
        if i == 12:
            made.append({"type": "break"})
    return made


def shelved(key: str, title: str, author: str, **more: object) -> Book:
    parts = [chapter(n, name) for n, name in enumerate(CHAPTERS, 1)]
    letters = [sum(books.length(text) for text in books.units_of(part)) for part in parts]
    starts = [sum(letters[:n]) for n in range(len(parts))]
    book = Book.objects.create(
        key=key,
        title=title,
        author=author,
        name="book.epub",
        format="EPUB",
        size=1_100_000,
        language="en",
        letters=sum(letters),
        contents=[{"text": name, "depth": 0, "unit": n * 31, "at": starts[n]} for n, name in enumerate(CHAPTERS)],
        **more,
    )
    BookPart.objects.bulk_create(
        BookPart(book=book, n=n, title=CHAPTERS[n], begins=True, first=n * 31, start=starts[n], blocks=part) for n, part in enumerate(parts)
    )
    return book


clock = shelved("ios-clock", "The Slow Clock", "Ada Finch", shelf="reading", read_at=now, year=1931, about="A clock that is always eleven minutes behind, and why.", genres=["Mystery", "Clocks"])
shelved("ios-flat", "Flatland", "Edwin A. Abbott", shelf="done", rating=4, finished_at=now)
shelved("ios-moby", "Moby-Dick", "Herman Melville", series="Whales", series_number="2")
shelved("ios-mailed", "Gitanjali", "Rabindranath Tagore", mailed=True)

# A question about it, answered; and what two sessions read of another part than the first.
Ask.objects.create(
    question="Why is the clock slow?",
    scope="book",
    book=clock,
    upto=6000,
    answer="Nobody ever put it right [1].\nFrom general knowledge: old clocks often run behind.",
    cites=[{"quote": "The eddying clock was slow.", "chapter": CHAPTERS[0], "unit": 5, "char": 24, "at": len(CHAPTERS[0]) + 1 + 5 * 24 + 4 * len(f" The eddying clock was slow. {FILLER} {FILLER}")}],
    answered_at=now,
)
for days, start, end in ((2, 9000, 11000), (1, 11000, 12500)):
    began = now - timedelta(days=days)
    BookSession.objects.create(book=clock, began_at=began, ended_at=began, seconds=240, letters=end - start, pieces=[[start, end]])
