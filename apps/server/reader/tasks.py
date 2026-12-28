"""Background jobs for the reader. Run by the worker: `manage.py procrastinate worker`."""

from collections.abc import Callable
from datetime import timedelta

from django.conf import settings
from django.utils import timezone
from procrastinate import JobContext
from procrastinate.contrib.django import app
from procrastinate.exceptions import UniqueViolation
from procrastinate.jobs import Status

from reader import (
    activity,
    ask,
    book_mail,
    digest,
    discover,
    facts,
    feeds,
    hackernews,
    images,
    links,
    newsletters,
    notify,
    old,
    pages,
    previews,
    transcripts,
    watches,
    worth,
    x,
    youtube,
)
from reader.models import Connection, Feed, Item, Source

POLL_EVERY = "*/15 * * * *"


def _on(source: str) -> bool:
    """Whether the owner has a source switched on: one that is off is not fetched, and leaves
    no line in the activity log."""
    return Connection.objects.filter(source=source, enabled=True).exists()


def _said(source: str) -> Callable[[], str]:
    """What a source's connection says went wrong, read once its run is over."""
    return lambda: "".join(
        Connection.objects.filter(source=source).values_list("problem", flat=True)[:1]
    )


# The two locks: if the worker was down, missed runs do not pile up; and a slow run is never
# overlapped by the next one.
@app.periodic(cron=POLL_EVERY)
@app.task(queueing_lock="poll_feeds", lock="poll_feeds")
def poll_feeds(timestamp: int) -> None:
    """Every fifteen minutes: fetch every feed again."""
    count = Feed.objects.count()
    if count:
        activity.noted(
            Source.RSS,
            f"{count} {'feed' if count == 1 else 'feeds'}",
            feeds.refresh_all,
            # Each feed that could not be read, by its name.
            lambda: "; ".join(
                f"{feed.title}: {feed.problem}" for feed in Feed.objects.exclude(problem="")
            ),
        )


@app.periodic(cron=POLL_EVERY)
@app.task(queueing_lock="poll_hacker_news", lock="poll_hacker_news")
def poll_hacker_news(timestamp: int) -> None:
    """Every fifteen minutes, and when it is switched on: fetch the Hacker News front page."""
    if _on(Source.HACKER_NEWS):
        activity.noted(
            Source.HACKER_NEWS, "Front page", hackernews.refresh, _said(Source.HACKER_NEWS)
        )


@app.periodic(cron=POLL_EVERY)
@app.task(queueing_lock="collect_newsletters", lock="collect_newsletters")
def collect_newsletters(timestamp: int) -> None:
    """Every fifteen minutes, on an install set up for it: keep the emails that have arrived
    at the newsletter address. Run again, it goes on from the last one kept."""
    if settings.NEWSLETTER_ADDRESS:
        activity.noted(
            Source.NEWSLETTER,
            settings.NEWSLETTER_ADDRESS,
            newsletters.collect,
            _said(Source.NEWSLETTER),
        )


@app.periodic(cron=POLL_EVERY)
@app.task(queueing_lock="collect_books", lock="collect_books")
def collect_books(timestamp: int) -> None:
    """Every fifteen minutes, on an install set up for it: put the books that were mailed on the
    shelf. Run again, it goes on from the last email read."""
    book_mail.collect()


# A few minutes after the sources are asked, so that what has just come has its picture.
@app.periodic(cron="6-59/15 * * * *")
@app.task(queueing_lock="picture_today", lock="picture_today")
def picture_today(timestamp: int) -> None:
    """Every fifteen minutes: what Today can offer and has no picture gets the one its page
    publishes. Run again, it looks at no page twice."""
    previews.fill_today()


# Hourly, not every quarter: each pass costs Google allowance (see reader/youtube.py).
@app.periodic(cron="7 * * * *")
@app.task(queueing_lock="poll_youtube", lock="poll_youtube")
def poll_youtube(timestamp: int) -> None:
    """Every hour, and when it is connected: fetch new videos from subscribed channels."""
    if _on(Source.YOUTUBE) and youtube.secrets_of(youtube.connection()).get("refresh_token"):
        activity.noted(Source.YOUTUBE, "Subscriptions", youtube.refresh, _said(Source.YOUTUBE))


@app.periodic(cron="37 * * * *")
@app.task(queueing_lock="read_transcripts", lock="read_transcripts")
def read_transcripts(timestamp: int) -> None:
    """Every hour, while YouTube is connected: the transcripts of new videos, a few at a time."""
    if _on(Source.YOUTUBE):
        transcripts.fill()


@app.task
def read_transcript(item_id: int) -> None:
    """When the owner asks for a video's transcript: look for it. Run again, it does nothing
    for a video already looked at."""
    transcripts.fetch(item_id)


@app.task
def keep_pictures(item_id: int) -> None:
    """When the owner saves an item: fetch its pictures, so that what was saved is whole. Run
    again, it fetches only what is still missing."""
    item = Item.objects.filter(pk=item_id).first()
    if item is not None:
        images.keep(item)


@app.task
def read_links(item_id: int) -> None:
    """When an item is opened: look at some of the pages it links to, for their titles. Run
    again, it fetches only what is still unknown."""
    links.read(item_id)


@app.task
def answer_ask(ask_id: int) -> None:
    """When the owner asks something: put the question to the model. Run again after a crash,
    it leaves a question that already has its answer alone."""
    ask.answer(ask_id)


@app.task
def judge_worth(worth_id: int) -> None:
    """When the owner asks whether something is worth reading. Run again after a crash, it
    leaves one already judged alone."""
    worth.judge(worth_id)


@app.task
def check_fact(check_id: int) -> None:
    """When the owner asks for some words to be checked. Run again after a crash, it leaves
    one already checked alone."""
    facts.check(check_id)


@app.task
def look_for(discovery_id: int) -> None:
    """When the owner asks for things to read. Run again after a crash, it begins afresh, and
    leaves one that is done alone."""
    discover.look(discovery_id)


@app.periodic(cron="20 5 * * 1")
@app.task(queueing_lock="keep_looking", lock="keep_looking")
def keep_looking(timestamp: int) -> None:
    """Every Monday: what the owner asked to be kept looking for is looked for again. Run
    again, it finds none that is due."""
    for discovery_id in discover.due():
        look_for.defer(discovery_id=discovery_id)


@app.periodic(cron="0 * * * *")
@app.task(queueing_lock="write_digests", lock="write_digests")
def write_digests(timestamp: int) -> None:
    """Every hour, and when Digest is switched on: write the digests that are due. Hourly,
    because seven o'clock is on the owner's clock, and so that one missed is written late
    rather than never. Run again, it leaves a digest that is already written alone."""
    digest.write_due()
    # The items a digest names are shown with a picture: one that has none gets its page's own.
    previews.fill()


@app.task
def write_digest(digest_id: int) -> None:
    """When the owner asks for a digest that could not be written: try it once more. Run
    again, it leaves one that has been written alone."""
    digest.write_again(digest_id)


# Hourly, not with every poll: a topic is judged by a model, which is paid for.
@app.periodic(cron="12 * * * *")
@app.task(queueing_lock="match_watches", lock="match_watches")
def match_watches(timestamp: int) -> None:
    """Every hour, and when a topic is added or switched on: each watch that is on looks at
    the items that have arrived since it last looked, and the ones switched on for X are
    looked for there, once a day each. Run again, it finds nothing new and asks X nothing."""
    watches.check_all()
    x.look_all()


# Two minutes after the sources are asked, so that what has just come is told of then.
@app.periodic(cron="2-59/5 * * * *")
@app.task(queueing_lock="notify", lock="notify")
def send_notifications(timestamp: int) -> None:
    """Every five minutes, once an iPhone is switched on: tell the owner of what they asked to
    hear of. Run again, it tells nothing twice."""
    notify.run()


@app.periodic(cron="41 3 * * *")
@app.task(queueing_lock="trim_activity", lock="trim_activity")
def trim_activity(timestamp: int) -> None:
    """Every day: lines of the activity log older than thirty days are removed."""
    activity.trim()


@app.periodic(cron="53 3 * * *")
@app.task(queueing_lock="remove_old", lock="remove_old")
def remove_old(timestamp: int) -> None:
    """Every day: what was fetched a year ago and never touched is removed (`reader/old.py`),
    then the pages that were previewed and not kept, and the pictures no item has any more."""
    old.remove()
    pages.forget()
    images.sweep()


@app.periodic(cron="*/5 * * * *")
@app.task(queueing_lock="recover_jobs", lock="recover_jobs", pass_context=True)
async def recover_jobs(context: JobContext, timestamp: int) -> None:
    """Every five minutes: a job whose worker died while running it (a restart, a crash, the
    power) is put back to be run again. Left alone it stays "running" for ever, and because a
    task never runs twice at once, nothing of its kind could ever start behind it. Every task
    here is safe to run again."""
    jobs = context.app.job_manager
    for job in await jobs.get_stalled_jobs():
        try:
            # Due an hour ago, not "now": now is this server's clock and what is due is told
            # by the database's, and a job put back a moment ahead of that is passed over.
            await jobs.retry_job(job, retry_at=timezone.now() - timedelta(hours=1))
        except UniqueViolation:
            # A later run of the same task is already waiting, and will do the same work: the
            # one left behind is cleared out of its way.
            await jobs.finish_job(job, Status.FAILED, delete_job=True)
    # Jobs that failed are kept to be looked at, but not for ever.
    await jobs.delete_old_jobs(nb_hours=24 * 7, include_failed=True)


# The tasks "Check now" runs, by source. X has none: each of its searches is charged for.
CHECKS = {
    Source.HACKER_NEWS: poll_hacker_news,
    Source.YOUTUBE: poll_youtube,
    Source.RSS: poll_feeds,
    Source.NEWSLETTER: collect_newsletters,
}
