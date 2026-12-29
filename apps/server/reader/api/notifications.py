"""What the iPhone is told of (reader/notify.py)."""

from typing import Any, Literal
from zoneinfo import available_timezones

from django.http import HttpRequest
from django.shortcuts import get_object_or_404
from django.utils import timezone
from ninja import Field, Router, Schema, Status

from account import push
from account.auth import Open
from account.models import Device, Preferences
from reader import notify
from reader.api.shapes import Error
from reader.models import Notify

router = Router(tags=["reader"], auth=Open())


# ---- notifications (reader/notify.py)

How = Literal["off", "summary", "now"]


class NotifyChildOut(Schema):
    """One of a group's own: a sender, a feed, a channel, a watch, a kind of digest."""

    which: str
    name: str
    week: int
    # How it is told of, and whether that is its own setting and not its group's.
    how: How
    apart: bool


class NotifyGroupOut(Schema):
    id: str
    name: str
    how: How
    # Whether it can be put in the summary; if not it is told at once or not at all.
    summary: bool
    week: int
    children: list[NotifyChildOut]


class NotifyWeekOut(Schema):
    """What the past week would have sent, at most, with the settings as they are."""

    now: int
    # The groups told at once: "Newsletters 8".
    by: list[str]
    summary: int
    quiet: int


class NotificationsOut(Schema):
    # Whether this install has an Apple key to send with.
    configured: bool
    # How many iPhones have allowed notifications, whether any is switched on, and whether the
    # device asking is.
    phones: int
    on: bool
    here: bool
    quiet: bool
    # How many at once in a day; 0 for no limit.
    at_most: Literal[0, 3, 5, 10]
    summary_at: Literal[8, 13, 18]
    titles: bool
    groups: list[NotifyGroupOut]
    week: NotifyWeekOut


class NotificationsPatch(Schema):
    """What is left out stays as it is."""

    on: bool | None = None
    quiet: bool | None = None
    at_most: Literal[0, 3, 5, 10] | None = None
    summary_at: Literal[8, 13, 18] | None = None
    titles: bool | None = None


class NotifyRuleIn(Schema):
    group: str = Field(max_length=3)
    # Empty for the group itself.
    which: str = Field("", max_length=300)
    # Left out, it does as its group does again.
    how: How | None = None


class PhoneIn(Schema):
    """What an iPhone says when Apple has given its app an address."""

    token: str = Field(pattern=r"^[0-9a-fA-F]{16,200}$")
    # The app's own identifier: each builder has their own.
    topic: str = Field(pattern=r"^[A-Za-z0-9.-]{1,155}$")
    time_zone: str = Field(max_length=64)
    # Null leaves the switch as it is: the app has only been opened.
    on: bool | None = None


def _notifications(request: HttpRequest) -> dict[str, Any]:
    now, rules, week = Notify.load(), notify.Rules(), notify.last_week()
    phones = push.phones()
    groups, sums, by = [], dict.fromkeys(("off", "summary", "now"), 0), []
    for group, (name, _) in notify.GROUPS.items():
        counts = week[group]
        children = [
            {
                "which": which,
                "name": called,
                "week": counts[which],
                "how": rules.how(group, which),
                "apart": (group, which) in rules.held,
            }
            for which, called in notify.children(group)
        ]
        hows = {which: rules.how(group, which) for which in counts}
        for which, n in counts.items():
            sums[hows[which]] += n
        at_once = sum(n for which, n in counts.items() if hows[which] == "now")
        if at_once:
            by.append(f"{name} {at_once}")
        groups.append(
            {
                "id": group,
                "name": name,
                "how": rules.how(group),
                "summary": group not in notify.NO_SUMMARY,
                "week": counts.total(),
                "children": children,
            }
        )
    most = min(sums["now"], 7 * now.at_most) if now.at_most else sums["now"]
    return {
        "configured": push.configured(),
        "phones": len(phones),
        "on": any(phone.push_since for phone in phones),
        "here": any(
            phone.push_since and phone.session_key == request.session.session_key
            for phone in phones
        ),
        "quiet": now.quiet,
        "at_most": now.at_most,
        "summary_at": now.summary_at,
        "titles": now.titles,
        "groups": groups,
        "week": {
            "now": most,
            "by": by,
            # What is past the day's limit goes there too.
            "summary": sums["summary"] + sums["now"] - most,
            "quiet": sums["off"],
        },
    }


@router.get("/notifications", response=NotificationsOut)
def get_notifications(request: HttpRequest) -> dict[str, Any]:
    """What the owner is told of on their iPhone, and what that would have sent last week."""
    return _notifications(request)


@router.patch("/notifications", response=NotificationsOut)
def change_notifications(request: HttpRequest, body: NotificationsPatch) -> dict[str, Any]:
    """Changes what holds for all of them. `on` is the switch of every iPhone there is."""
    changes = body.dict(exclude_none=True)
    on = changes.pop("on", None)
    if changes:
        Notify.load()
        Notify.objects.filter(pk=1).update(**changes)
    if on is not None:
        known = Device.objects.exclude(push_token="")
        if on:
            known.filter(push_since=None).update(push_since=timezone.now())
        else:
            known.update(push_since=None)
    return _notifications(request)


@router.put("/notifications/rule", response={200: NotificationsOut, 422: Error})
def set_notify_rule(request: HttpRequest, body: NotifyRuleIn) -> dict[str, Any] | Status[Error]:
    """How the owner wants to hear of a group, or of one of its own set apart from it."""
    if (
        body.group not in notify.GROUPS
        or (body.how is None and not body.which)
        or (body.how == "summary" and body.group in notify.NO_SUMMARY)
    ):
        return Status(422, Error(detail="There is no such setting."))
    notify.set_rule(body.group, body.which, body.how)
    return _notifications(request)


@router.put("/notifications/phone", response={200: NotificationsOut, 422: Error})
def set_phone(request: HttpRequest, body: PhoneIn) -> dict[str, Any] | Status[Error]:
    """From the iPhone app: where Apple can reach it, and its own switch."""
    if body.time_zone not in available_timezones():
        return Status(422, Error(detail="That time zone is not known."))
    # An app signed in to a second time has the same address: one of its sign-ins has it.
    Device.objects.filter(push_token=body.token).exclude(
        session_key=request.session.session_key
    ).update(push_token="", push_since=None)
    device = get_object_or_404(Device, session_key=request.session.session_key)
    device.push_token, device.push_topic = body.token, body.topic
    if body.on is not None and body.on != bool(device.push_since):
        device.push_since = timezone.now() if body.on else None
    device.save(update_fields=["push_token", "push_topic", "push_since"])
    prefs = Preferences.load()
    prefs.time_zone = body.time_zone
    prefs.save(update_fields=["time_zone"])
    return _notifications(request)


@router.post("/notifications/test", response={204: None, 409: Error, 502: Error})
def test_notification(request: HttpRequest) -> Status[None] | Status[Error]:
    """Sends one now, so that the owner sees that it works, or is told why it does not."""
    if not push.configured():
        return Status(409, Error(detail="This Munim has no Apple key to send with."))
    try:
        went = push.send(notify.alert("Munim", "This is a test. Notifications work."))
    except push.Unsent as problem:
        return Status(502, Error(detail=str(problem)))
    if not went:
        return Status(409, Error(detail="No iPhone is switched on."))
    return Status(204, None)
