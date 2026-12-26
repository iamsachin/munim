import base64
import json
import zipfile
from collections.abc import Callable
from datetime import datetime, timedelta
from typing import Any

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from django.contrib.sessions.models import Session
from django.test import Client
from django.utils import timezone

from account import push
from account.models import Device
from munim import data
from reader import notify
from reader.models import Connection, Digest, Feed, Item, Match, Mute, Notice, NotifyRule, Watch

TOKEN = "ab" * 32
PHONE = {"token": TOKEN, "topic": "com.example.munim", "time_zone": "UTC"}


class Apple:
    """Stands in for Apple: keeps what it was handed, and answers as told."""

    def __init__(self) -> None:
        self.got: list[httpx.Request] = []
        self.refuse: Callable[[httpx.Request], str] = lambda request: ""

    def __call__(self, request: httpx.Request) -> httpx.Response:
        if reason := self.refuse(request):
            return httpx.Response(400, json={"reason": reason})
        self.got.append(request)
        return httpx.Response(200)

    @property
    def said(self) -> list[tuple[str, str]]:
        alerts = [json.loads(request.content)["aps"]["alert"] for request in self.got]
        return [(alert["title"], alert.get("body", "")) for alert in alerts]


@pytest.fixture
def apple(settings: Any, monkeypatch: pytest.MonkeyPatch) -> Apple:
    pem = ec.generate_private_key(ec.SECP256R1()).private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    settings.APNS_KEY = base64.b64encode(pem).decode()
    settings.APNS_KEY_ID, settings.APNS_TEAM_ID = "KEY1234567", "TEAM123456"
    stand_in = Apple()
    monkeypatch.setattr(push, "TRANSPORT", httpx.MockTransport(stand_in))
    monkeypatch.setattr(push, "_bearer", (0.0, ""))
    return stand_in


class Clock:
    def __init__(self) -> None:
        # Today at noon: an hour when things are sent, whenever the tests are run.
        self.now = datetime.now(tz=timezone.get_current_timezone()).replace(
            hour=12, minute=0, second=0, microsecond=0
        )

    def on(self, **by: int) -> None:
        self.now += timedelta(**by)


@pytest.fixture
def clock(monkeypatch: pytest.MonkeyPatch) -> Clock:
    clock = Clock()
    monkeypatch.setattr("django.utils.timezone.now", lambda: clock.now)
    # A field's default was taken before that: left alone, these tests fail until noon.
    monkeypatch.setattr(Notice._meta.get_field("made_at"), "_get_default", lambda: clock.now)
    return clock


@pytest.fixture
def phone(clock: Clock, apple: Apple, owner_client: Client) -> Client:
    """The owner's iPhone, switched on, an hour before noon's news."""
    said = owner_client.put("/api/notifications/phone", {**PHONE, "on": True}, "application/json")
    assert said.status_code == 200, said.content
    assert said.json()["here"]
    clock.on(minutes=1)
    return owner_client


def rule(client: Client, group: str, how: str | None, which: str = "") -> dict[str, Any]:
    body = {"group": group, "which": which, "how": how}
    said = client.put("/api/notifications/rule", body, "application/json")
    assert said.status_code == 200, said.content
    return dict(said.json())


def change(client: Client, **what: Any) -> dict[str, Any]:
    said = client.patch("/api/notifications", what, "application/json")
    assert said.status_code == 200, said.content
    return dict(said.json())


def come(clock: Clock, source: str, title: str, **more: Any) -> Item:
    """Something new arrives, a minute on."""
    clock.on(minutes=1)
    return Item.objects.create(
        **{
            "source": source,
            "guid": f"{source} {title} {clock.now}",
            "title": title,
            "published_at": clock.now,
            "added_at": clock.now,
            **more,
        }
    )


def test_nothing_is_sent_until_the_owner_says_so(phone: Client, clock: Clock, apple: Apple) -> None:
    come(clock, "NL", "On paper", origin="Low Tech")
    notify.run()
    rule(phone, "NL", "now")
    # Nor is what had come before they said so.
    notify.run()
    assert apple.got == []
    item = come(clock, "NL", "Off paper", origin="Low Tech")
    notify.run()
    notify.run()
    assert apple.said == [("Newsletter · Low Tech", "Off paper")]
    (request,) = apple.got
    assert request.url == f"https://api.push.apple.com/3/device/{TOKEN}"
    assert request.headers["apns-topic"] == "com.example.munim"
    head, claims, signed = request.headers["authorization"].removeprefix("bearer ").split(".")
    assert json.loads(base64.urlsafe_b64decode(head + "=="))["kid"] == "KEY1234567"
    assert json.loads(base64.urlsafe_b64decode(claims + "=="))["iss"] == "TEAM123456"
    assert len(base64.urlsafe_b64decode(signed + "==")) == 64
    sent = json.loads(request.content)
    assert (sent["item"], sent["group"], sent["which"]) == (item.pk, "NL", "Low Tech")


def test_one_is_set_apart_from_its_group(phone: Client, clock: Clock, apple: Apple) -> None:
    quiet = Feed.objects.create(url="https://a.example/feed", title="A")
    loud = Feed.objects.create(url="https://b.example/feed", title="B")
    now = rule(phone, "RSS", "now", which=str(loud.pk))
    (feeds,) = [group for group in now["groups"] if group["id"] == "RSS"]
    assert feeds["how"] == "off"
    assert {(child["name"], child["how"], child["apart"]) for child in feeds["children"]} == {
        ("A", "off", False),
        ("B", "now", True),
    }
    come(clock, "RSS", "One", feed=quiet)
    come(clock, "RSS", "Two", feed=loud)
    notify.run()
    assert apple.said == [("RSS · B", "Two")]
    rule(phone, "RSS", None, which=str(loud.pk))
    come(clock, "RSS", "Three", feed=loud)
    notify.run()
    assert len(apple.got) == 1


def test_several_at_once_go_as_one(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    for title, sender in (("One", "Low Tech"), ("Two", "TLDR"), ("Three", "TLDR")):
        come(clock, "NL", title, origin=sender)
    notify.run()
    assert apple.said == [("3 new", "TLDR 2, Low Tech")]


def test_what_is_never_told(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "HN", "now")
    rule(phone, "RSS", "now")
    feed = Feed.objects.create(url="https://a.example/feed", title="A")
    Mute.objects.create(kind="word", name="crypto")
    come(clock, "HN", "Crypto falls")
    come(clock, "HN", "Already read", read_at=clock.now)
    # What a feed brings when it is added is not news.
    come(clock, "RSS", "Years old", feed=feed, published_at=clock.now - timedelta(days=900))
    first = come(clock, "HN", "A story", leads_to="https://a.example/story")
    notify.run()
    assert [notice.item for notice in Notice.objects.all()] == [first]
    # The same story a second time: by where it leads, and by its title.
    come(clock, "RSS", "A story, as its own site has it", url=first.leads_to, feed=feed)
    come(clock, "RSS", "a Story", url="https://b.example/", feed=feed)
    notify.run()
    assert apple.said == [("Hacker News", "A story")]


def test_two_issues_of_one_name_are_two(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    for _ in range(2):
        come(clock, "NL", "This week", origin="Low Tech")
        notify.run()
    assert len(apple.got) == 2


def test_quiet_hours(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    clock.on(hours=11)
    come(clock, "NL", "Late", origin="Low Tech")
    notify.run()
    come(clock, "NL", "Later", origin="TLDR")
    read = come(clock, "NL", "Read at night", origin="TLDR")
    notify.run()
    assert apple.got == []
    Item.objects.filter(pk=read.pk).update(read_at=clock.now)
    clock.on(hours=8)
    notify.run()
    assert apple.said == [("2 new", "Low Tech, TLDR")]
    # Off, it is told at any hour.
    change(phone, quiet=False)
    clock.on(hours=16)
    come(clock, "NL", "At night", origin="TLDR")
    notify.run()
    assert apple.said[1:] == [("Newsletter · TLDR", "At night")]


def test_the_days_limit_and_the_summary(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    rule(phone, "HN", "summary")
    change(phone, at_most=3)
    come(clock, "HN", "A story")
    for n in range(5):
        come(clock, "NL", f"Issue {n}", origin="Low Tech")
        notify.run()
    assert len(apple.got) == 3
    clock.on(hours=6)
    notify.run()
    notify.run()
    assert apple.said[3:] == [("Your summary: 3 items", "Low Tech 2, Hacker News")]
    # Another day has a limit of its own.
    clock.on(hours=18)
    come(clock, "NL", "Tomorrow's", origin="Low Tech")
    notify.run()
    assert apple.said[4:] == [("Newsletter · Low Tech", "Tomorrow's")]


def test_source_only_and_x(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "W", "now")
    watch = Watch.objects.create(name="Postgres 19", kind="keyword")
    Watch.objects.update(created_at=clock.now)
    Match.objects.create(watch=watch, item=come(clock, "HN", "Postgres 19 is out"))
    # A page the owner saved is no news to them.
    Match.objects.create(watch=watch, item=come(clock, "WEB", "Postgres 19, saved"))
    notify.run()
    # X's words are not handed to Apple.
    Match.objects.create(watch=watch, item=come(clock, "X", "Loving pg 19", origin="@ann"))
    notify.run()
    change(phone, titles=False)
    Match.objects.create(watch=watch, item=come(clock, "HN", "More on Postgres 19"))
    notify.run()
    assert apple.said == [
        ("Watch · Postgres 19", "Postgres 19 is out"),
        ("Watch · Postgres 19", "A post by @ann on X"),
        ("Watch · Postgres 19", ""),
    ]


def test_a_digest_and_a_source_that_stops(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "D", "now")
    rule(phone, "P", "now")
    clock.on(minutes=1)
    Digest.objects.create(
        kind="daily", day=clock.now.date(), lead="A quiet\nday.", written_at=clock.now
    )
    notify.run()
    assert apple.said == [("Your daily digest is ready", "A quiet day.")]
    Connection.objects.create(source="HN", enabled=True, problem="It did not answer.")
    notify.run()
    assert len(apple.got) == 1
    clock.on(hours=2)
    notify.run()
    notify.run()
    assert apple.said[1:] == [("Hacker News stopped working", "It did not answer.")]
    # Once it has worked again, the next time is told as well.
    Connection.objects.update(problem="")
    notify.run()
    Connection.objects.update(problem="It did not answer.")
    notify.run()
    clock.on(hours=2)
    notify.run()
    assert len(apple.got) == 3


def test_what_apple_did_not_take_waits(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    change(phone, at_most=3)
    come(clock, "NL", "On paper", origin="Low Tech")
    apple.refuse = lambda request: "TooManyRequests"
    for _ in range(4):
        with pytest.raises(push.Unsent):
            notify.run()
    apple.refuse = lambda request: ""
    notify.run()
    assert apple.said == [("Newsletter · Low Tech", "On paper")]


def test_an_app_built_with_xcode_is_known_to_the_other_service(phone: Client, apple: Apple) -> None:
    apple.refuse = lambda request: "" if "sandbox" in request.url.host else "BadDeviceToken"
    assert phone.post("/api/notifications/test").status_code == 204
    assert Device.objects.get().push_sandbox
    # An app that is gone is forgotten, and the owner told why nothing came.
    apple.refuse = lambda request: "Unregistered"
    gone = phone.post("/api/notifications/test")
    assert gone.status_code == 502
    assert "no longer known to Apple" in gone.json()["detail"]
    assert phone.get("/api/notifications").json()["phones"] == 0


def test_a_phone_that_is_signed_out_is_sent_nothing(
    phone: Client, clock: Clock, apple: Apple
) -> None:
    rule(phone, "NL", "now")
    come(clock, "NL", "On paper", origin="Low Tech")
    Session.objects.all().delete()
    notify.run()
    assert apple.got == []


def test_the_switch(phone: Client, clock: Clock, apple: Apple) -> None:
    rule(phone, "NL", "now")
    assert not change(phone, on=False)["here"]
    come(clock, "NL", "While off", origin="Low Tech")
    notify.run()
    # Opening the app says where it is, and leaves the switch alone.
    said = phone.put("/api/notifications/phone", PHONE, "application/json").json()
    assert (said["phones"], said["on"]) == (1, False)
    assert phone.post("/api/notifications/test").status_code == 409
    clock.on(minutes=1)
    assert change(phone, on=True)["on"]
    notify.run()
    assert apple.got == []


def test_an_install_without_a_key(owner_client: Client) -> None:
    said = owner_client.get("/api/notifications").json()
    assert (said["configured"], said["phones"], said["at_most"]) == (False, 0, 5)
    assert owner_client.post("/api/notifications/test").status_code == 409


def test_what_last_week_would_have_sent(phone: Client, clock: Clock) -> None:
    for n in range(30):
        come(clock, "NL", f"Issue {n}", origin="Low Tech" if n % 3 else "TLDR")
    come(clock, "HN", "A story")
    rule(phone, "NL", "now")
    said = rule(phone, "NL", "summary", which="TLDR")
    assert said["week"] == {"now": 20, "by": ["Newsletters 20"], "summary": 10, "quiet": 1}
    # No more than the limit lets through in a week.
    assert change(phone, at_most=3)["week"]["now"] == 20
    rule(phone, "NL", None, which="TLDR")
    assert change(phone, titles=True)["week"]["now"] == 21
    assert change(phone, at_most=0)["week"]["now"] == 30


@pytest.mark.parametrize(
    "body",
    [
        {"group": "WEB", "how": "now"},
        {"group": "D", "how": "summary"},
        {"group": "NL", "how": None},
        {"group": "NL", "how": "loud"},
    ],
)
def test_a_setting_there_is_none_of(owner_client: Client, body: dict[str, Any]) -> None:
    said = owner_client.put("/api/notifications/rule", body, "application/json")
    assert said.status_code == 422


@pytest.mark.parametrize("wrong", [{"token": "../../x"}, {"topic": "a b"}, {"time_zone": "../etc"}])
def test_a_phone_that_makes_no_sense(owner_client: Client, wrong: dict[str, str]) -> None:
    said = owner_client.put("/api/notifications/phone", {**PHONE, **wrong}, "application/json")
    assert said.status_code == 422


def test_it_is_exported_and_deleted_with_the_rest(phone: Client) -> None:
    rule(phone, "NL", "now")
    with data.export() as out:
        (told,) = json.loads(zipfile.ZipFile(out).read("notifications.json"))
    assert told["rules"] == [{"group": "NL", "which": "", "how": "now"}]
    assert TOKEN not in json.dumps(told)
    data.delete_all()
    assert not NotifyRule.objects.exists()
