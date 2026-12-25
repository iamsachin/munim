"""What the owner is told of on their iPhone, and when (owner's request, mocked and approved
2026-12-25: "super controlled"). Everything is off until they say otherwise.

Each group of things (newsletters, feeds, ...) is off, in one daily summary, or told at once,
and any one of its own can be set apart from it. `run()`, every five minutes, notes what is new
(`_collect`) and sends what is due (`_send`): several at once go as one, nothing goes in the
quiet hours, and past the day's limit the rest wait for the summary. Never told: what is muted,
what has been read, and a second copy of a story already told.
"""

from collections import Counter
from datetime import datetime, timedelta
from typing import Any

from django.db.models import Count, Q
from django.utils import timezone

from account import push
from reader import mutes
from reader.digest import zone
from reader.models import (
    Activity,
    Channel,
    Connection,
    Digest,
    Feed,
    How,
    Item,
    Match,
    Notice,
    Notify,
    NotifyRule,
    Source,
    Watch,
)

WEEK = timedelta(days=7)
# What arrived longer ago than this is no news, as after the worker was off for some days, or
# in the back numbers a feed brings when it is added.
NEWS = timedelta(days=1)
# How long after a story its second copy is still the same news, and how long notices are kept.
SAME = timedelta(days=3)
KEEP = timedelta(days=30)
# A source that fails once has often come back by the next look.
BROKEN_FOR = timedelta(hours=2)
QUIET_FROM, QUIET_TO = 22, 7

WATCH, DIGEST, TROUBLE = "W", "D", "P"
# In the order they are listed, with what one of them is called in a notification.
GROUPS: dict[str, tuple[str, str]] = {
    Source.NEWSLETTER: ("Newsletters", "Newsletter"),
    Source.RSS: ("RSS feeds", "RSS"),
    Source.YOUTUBE: ("YouTube", "YouTube"),
    Source.HACKER_NEWS: ("Hacker News", "Hacker News"),
    WATCH: ("Watches", "Watch"),
    DIGEST: ("Digest is ready", "Digest"),
    TROUBLE: ("A source stops working", "Munim"),
}
# These are told at once or not at all.
NO_SUMMARY = {DIGEST, TROUBLE}
_HEAVY = ("blocks", "body", "comments", "said", "search", "folded")


class Rules:
    """The owner's choices, all read at once."""

    def __init__(self) -> None:
        self.held = {(rule.group, rule.which): rule for rule in NotifyRule.objects.all()}

    def of(self, group: str, which: str = "") -> NotifyRule | None:
        """The rule for one thing: its own if it is set apart, or its group's."""
        return self.held.get((group, which)) or self.held.get((group, ""))

    def how(self, group: str, which: str = "") -> str:
        rule = self.of(group, which)
        return rule.how if rule else How.OFF


def _of(item: Item) -> tuple[str, str]:
    """What an item is known by in its group, and the name the owner knows that by."""
    if item.source == Source.RSS and item.feed:
        return str(item.feed.pk), item.feed.title
    if item.source == Source.HACKER_NEWS:
        return "", ""
    # shortcut: a newsletter and a channel are known by name, since that is all an item keeps of
    # them; one that renames itself follows its group again.
    return item.origin, item.origin


def children(group: str) -> list[tuple[str, str]]:
    """What can be set apart in a group: how each is known, and its name."""
    if group == Source.NEWSLETTER:
        names = Item.objects.filter(source=group).order_by("origin").values_list("origin")
        return [(name, name) for (name,) in names.distinct() if name]
    if group == Source.RSS:
        return [(str(pk), title) for pk, title in Feed.objects.values_list("pk", "title")]
    if group == Source.YOUTUBE:
        titles = Channel.objects.order_by("title").values_list("title", flat=True)
        return [(title, title) for title in dict.fromkeys(titles)]
    if group == WATCH:
        return [(str(pk), name) for pk, name in Watch.objects.values_list("pk", "name")]
    if group == DIGEST:
        return [(kind.value, kind.label) for kind in Digest.Kind]
    return []


def last_week() -> dict[str, Counter[str]]:
    """How many things there were of each in the past week, by group and what each is of."""
    since = timezone.now() - WEEK
    found: dict[str, Counter[str]] = {group: Counter() for group in GROUPS}
    items = mutes.visible(Item.objects.filter(published_at__gte=since).order_by())
    rows = items.values_list("source", "feed_id", "origin").annotate(n=Count("pk"))
    for source, feed, origin, n in rows:
        if source in found:
            which = str(feed) if source == Source.RSS else origin
            found[source]["" if source == Source.HACKER_NEWS else which] += n
    matches = mutes.visible(Match.objects.filter(item__published_at__gte=since), "item_id")
    for watch, n in matches.order_by().values_list("watch").annotate(n=Count("pk")):
        found[WATCH][str(watch)] = n
    written = Digest.objects.filter(written_at__gte=since).exclude(lead="").order_by()
    for kind, n in written.values_list("kind").annotate(n=Count("pk")):
        found[DIGEST][kind] = n
    failed = Activity.objects.filter(at__gte=since).exclude(problem="").exclude(source=Source.WEB)
    found[TROUBLE][""] = failed.order_by().values("source").distinct().count()
    return found


def set_rule(group: str, which: str, how: str | None) -> None:
    """Says how the owner wants to hear of a group, or of one of its own; None has that one do
    as its group does again."""
    if how is None:
        NotifyRule.objects.filter(group=group, which=which).delete()
        return
    NotifyRule.objects.update_or_create(
        group=group, which=which, defaults={"how": how, "since": timezone.now()}
    )


# ---- what is new


def _again(item: Item) -> bool:
    """Whether the same story was already told, or is about to be: one that leads to the same
    page or has the same title. Not for an email, whose subject is often every issue's."""
    if item.source == Source.NEWSLETTER:
        return False
    same = Q(item__title__iexact=item.title)
    if item.leads_to:
        same |= Q(item__leads_to=item.leads_to)
    lately = Notice.objects.filter(made_at__gte=timezone.now() - SAME)
    return lately.filter(same).exclude(item=item).exists()


def _note(item: Item, group: str, which: str, name: str, how: str) -> None:
    held = Notice.objects.filter(item=item).first()
    if held is None:
        if not _again(item):
            Notice.objects.create(item=item, group=group, which=which, name=name, how=how)
    elif held.told_at is None and held.how == How.SUMMARY and how == How.NOW:
        # Found by its feed for the summary, and then by a watch the owner hears of at once.
        Notice.objects.filter(pk=held.pk).update(group=group, which=which, name=name, how=how)


def _collect(rules: Rules, start: datetime, notify: Notify) -> None:
    """Notes what has arrived since the owner asked to hear of it, once each."""
    now = timezone.now()
    since = max(start, now - NEWS)
    fresh = Q(added_at__gt=since, published_at__gt=now - 2 * NEWS, read_at=None)
    asked = {group for (group, _), rule in rules.held.items() if rule.how != How.OFF}
    items = Item.objects.filter(fresh, source__in=asked, notice=None).select_related("feed")
    for item in mutes.visible(items).defer(*_HEAVY).order_by("pk"):
        which, name = _of(item)
        rule = rules.of(item.source, which)
        if rule and rule.how != How.OFF and item.added_at > rule.since:
            _note(item, item.source, which, name, rule.how)
    if WATCH in asked:
        # Only what came after the watch was made: what it found on looking back is on its
        # screen, in front of the owner who has just added it.
        lately = Item.objects.filter(fresh)
        found = Match.objects.filter(item__in=lately.exclude(source=Source.WEB), watch__on=True)
        found = mutes.visible(found, "item_id").select_related("watch", "item")
        for match in found.order_by("pk").defer(*(f"item__{field}" for field in _HEAVY)):
            which = str(match.watch_id)
            rule = rules.of(WATCH, which)
            if rule and rule.how != How.OFF:
                if match.item.added_at > max(rule.since, match.watch.created_at):
                    _note(match.item, WATCH, which, match.watch.name, rule.how)
    for digest in Digest.objects.filter(written_at__gt=since, notice=None).exclude(lead=""):
        rule = rules.of(DIGEST, digest.kind)
        if rule and rule.how != How.OFF and digest.written_at > rule.since:
            Notice.objects.create(
                digest=digest,
                group=DIGEST,
                which=digest.kind,
                name=digest.get_kind_display(),
                says=" ".join(digest.lead.split())[:300],
                how=How.NOW,
            )
    _trouble(rules, notify, now)


def _trouble(rules: Rules, notify: Notify, now: datetime) -> None:
    """What has not worked for two hours is told once, until it works again."""
    wrong = {
        f"{Source.RSS} {feed.pk}": (feed.title, feed.problem)
        for feed in Feed.objects.exclude(problem="")
    } | {
        c.source: (c.get_source_display(), c.problem)
        for c in Connection.objects.filter(enabled=True).exclude(problem="")
    }
    before: dict[str, str] = notify.trouble
    after = {key: before.get(key, now.isoformat()) for key in wrong}
    for key, since in after.items():
        if since == "told" or now - datetime.fromisoformat(since) < BROKEN_FOR:
            continue
        after[key] = "told"
        if rules.how(TROUBLE) != How.OFF:
            name, why = wrong[key]
            Notice.objects.create(group=TROUBLE, name=name, says=why, how=How.NOW)
    if after != before:
        notify.trouble = after
        notify.save(update_fields=["trouble"])


# ---- what is due


def _plural(n: int, one: str) -> str:
    return f"{n} {one if n == 1 else one + 's'}"


def _names(notices: list[Notice]) -> str:
    """Where several are from, each once: the ones with most first, with how many."""
    by = Counter(notice.name or GROUPS[notice.group][0] for notice in notices)
    said = [f"{name} {n}" if n > 1 else name for name, n in by.most_common(4)]
    rest = len(by) - len(said)
    return ", ".join(said) + (f" and {rest} more" if rest else "")


def alert(title: str, body: str, **more: Any) -> dict[str, Any]:
    said = {"title": title[:200], **({"body": body[:400]} if body else {})}
    return {"aps": {"alert": said, "sound": "default", **more.pop("aps", {})}, **more}


def about(notice: Notice, titles: bool) -> dict[str, Any]:
    """The notification for one thing: where it is from, and unless the owner wants only that,
    what it is called."""
    kind = GROUPS[notice.group][1]
    if notice.group == TROUBLE:
        return alert(f"{notice.name} stopped working", notice.says if titles else "")
    if notice.digest_id:
        words = notice.says if titles else ""
        return alert(f"Your {notice.name.lower()} digest is ready", words, digest=notice.which)
    title = f"{kind} · {notice.name}" if notice.name else kind
    item = notice.item
    words = item.title if item else ""
    if item and item.source == Source.X:
        # X's terms limit passing its posts on: Apple is told whose post it is, not its words.
        words = f"A post by {item.origin} on X"
    return alert(
        title,
        words if titles else "",
        aps={"category": notice.group, "thread-id": notice.group},
        item=notice.item_id,
        group=notice.group,
        which=notice.which,
    )


def _waiting(rules: Rules, start: datetime) -> list[Notice]:
    """What is still to be told. What the owner has since read, muted or switched off is
    dropped, and what is left from before the iPhone was switched on; what is now for the
    summary waits for it."""
    old = Q(made_at__lt=start) | Q(item__read_at__isnull=False)
    Notice.objects.filter(old, told_at=None).delete()
    waiting = Notice.objects.filter(told_at=None).select_related("item").order_by("made_at", "pk")
    held = list(waiting.defer(*(f"item__{field}" for field in _HEAVY)))
    ids = [notice.item_id for notice in held if notice.item_id]
    seen = set(mutes.visible(Item.objects.filter(pk__in=ids)).values_list("pk", flat=True))
    keep, drop = [], []
    for notice in held:
        how = rules.how(notice.group, notice.which)
        if how == How.OFF or (notice.item_id and notice.item_id not in seen):
            drop.append(notice.pk)
            continue
        if how == How.SUMMARY:
            notice.how = How.SUMMARY
        keep.append(notice)
    Notice.objects.filter(pk__in=drop).delete()
    return keep


def _send(rules: Rules, start: datetime, notify: Notify, now: datetime) -> None:
    local = now.astimezone(zone())
    if notify.quiet and (local.hour >= QUIET_FROM or local.hour < QUIET_TO):
        return
    waiting = _waiting(rules, start)
    at_once = [notice for notice in waiting if notice.how == How.NOW]
    if notify.counted_on != local.date():
        notify.counted_on, notify.sent = local.date(), 0
        notify.save(update_fields=["counted_on", "sent"])
    if at_once and notify.at_most and notify.sent >= notify.at_most:
        Notice.objects.filter(pk__in=[n.pk for n in at_once]).update(how=How.SUMMARY)
        for notice in at_once:
            notice.how = How.SUMMARY
        at_once = []
    if at_once:
        if len(at_once) == 1:
            payload = about(at_once[0], notify.titles)
        else:
            payload = alert(f"{len(at_once)} new", _names(at_once), several=True)
        _hand(at_once, payload, now)
        notify.sent += 1
        notify.save(update_fields=["sent"])
    if local.hour >= notify.summary_at and notify.summed_on != local.date():
        summary = [notice for notice in waiting if notice.how == How.SUMMARY]
        if summary:
            words = _names(summary) if notify.titles else ""
            title = f"Your summary: {_plural(len(summary), 'item')}"
            _hand(summary, alert(title, words, several=True), now)
        notify.summed_on = local.date()
        notify.save(update_fields=["summed_on"])


def _hand(notices: list[Notice], payload: dict[str, Any], now: datetime) -> None:
    """Sends it. Marked as told first: once at most, rather than again every five minutes if
    something fails between Apple's yes and ours. If Apple did not take it, what it told of
    waits again, and the task fails with why, so that it is in the worker's log."""
    told = Notice.objects.filter(pk__in=[notice.pk for notice in notices])
    told.update(told_at=now)
    try:
        push.send(payload)
    except push.Unsent:
        told.update(told_at=None)
        raise


def run() -> None:
    """Notes what is new and sends what is due. Without a key or an iPhone it does nothing."""
    start = min((phone.push_since for phone in push.phones() if phone.push_since), default=None)
    if start is None or not push.configured():
        return
    now = timezone.now()
    notify, rules = Notify.load(), Rules()
    _collect(rules, start, notify)
    _send(rules, start, notify, now)
    Notice.objects.filter(made_at__lt=now - KEEP).delete()
