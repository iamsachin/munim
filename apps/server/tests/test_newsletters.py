import json
from typing import Any

import httpx
import pytest
from django.test import Client

from reader import newsletters
from reader.models import Connection, Item, Sender
from tests.conftest import post

ADDRESS = "read@news.example"

LETTER = """<html><body>
<div style="display: none; max-height: 0">The preview line a mail app shows.</div>
<table><tr><td><a href="https://lowtech.example/v/1">View in browser</a></td></tr>
<tr><td>
<h1>On paper</h1>
<p>This week I went back to a paper notebook for everything, and it changed <b>how much</b>
I write down each day, as <a href="https://lowtech.example/why">I said before</a>.</p>
<p>The habit of dating each page stayed with me long after the novelty of the notebook had
gone, and so did the index at the back of it.</p>
<img src="https://cdn.lowtech.example/desk.png" alt="The desk" width="600" height="400">
<img src="https://track.lowtech.example/open.gif" width="1" height="1">
<p>None of this needs a battery, which is most of why it has lasted as long as it has.</p>
<p>You are receiving this because you subscribed. <a href="https://lowtech.example/x">Unsubscribe</a></p>
<p>Low Tech Weekly, 12 Example Street</p>
</td></tr></table></body></html>"""


def mail(id: str, sender: str, subject: str, **more: Any) -> dict[str, Any]:
    return {
        "object": "email",
        "id": id,
        "to": [ADDRESS],
        "from": sender,
        "subject": subject,
        "created_at": "2026-12-01T08:00:00.000Z",
        "html": LETTER,
        "text": None,
        "headers": {},
        "message_id": f"<{id}@mail.example>",
        "authentication": {"spf": "pass", "dkim": "pass", "dmarc": "pass"},
        **more,
    }


ONE_CLICK = {
    "list-unsubscribe": "<mailto:leave@lowtech.example>, <https://lowtech.example/leave?u=7>",
    "list-unsubscribe-post": "List-Unsubscribe=One-Click",
}


@pytest.fixture
def resend(web: Any, settings: Any) -> dict[str, Any]:
    """Stands in for Resend and for the sites an email points at. `inbox` is what has arrived,
    oldest first; `asked` is every request made."""
    settings.RESEND_KEY, settings.NEWSLETTER_ADDRESS = "re_test_key", ADDRESS
    state: dict[str, Any] = {"inbox": [], "asked": [], "status": 200}

    def handler(request: httpx.Request) -> httpx.Response:
        state["asked"].append(request)
        if request.url.host != "api.resend.com":
            if request.method == "POST":
                return httpx.Response(state["status"])
            return httpx.Response(200, content=b"\x89PNG", headers={"Content-Type": "image/png"})
        assert request.headers["Authorization"] == "Bearer re_test_key"
        assert request.headers["User-Agent"]
        if state["status"] != 200:
            return httpx.Response(state["status"], json={"name": "restricted_api_key"})
        if request.url.path == "/emails/receiving":
            assert request.url.params["to"] == ADDRESS
            listed = [{"id": m["id"], "from": m["from"]} for m in reversed(state["inbox"])]
            return httpx.Response(200, json={"object": "list", "has_more": False, "data": listed})
        wanted = request.url.path.rsplit("/", 1)[1]
        return httpx.Response(200, json=next(m for m in state["inbox"] if m["id"] == wanted))

    web(handler)
    return state


def paths(state: dict[str, Any]) -> list[str]:
    return [f"{r.method} {r.url.host}{r.url.path}" for r in state["asked"]]


@pytest.mark.django_db
def test_an_email_is_named_by_its_own_from_line(resend: dict[str, Any]) -> None:
    # Resend lists an email by its address alone; the name is in the email's own headers. One
    # address sends several newsletters, each under its own name.
    dan = "dan@tldr.example"
    resend["inbox"] += [
        mail("b1", dan, "One", headers={"from": f'"TLDR AI" <{dan}>'}),
        mail("b2", dan, "Two", headers={"From": f"=?UTF-8?B?VExEUiBEw6l2?= <{dan}>"}),
        mail("b3", dan, "Three", headers={"from": f"=?no-such-charset?B?VExEUg==?= <{dan}>"}),
        mail("b4", dan, "Four"),
    ]
    newsletters.collect()
    named = dict(Item.objects.values_list("title", "origin"))
    assert (named["One"], named["Two"]) == ("TLDR AI", "TLDR Dév")
    # A name nobody can read, or none at all: the last one that could be, which is also what
    # the sender is called from then on.
    assert named["Three"] == named["Four"] == "TLDR Dév"
    sender = Sender.objects.get(address=dan)
    assert (sender.name, sender.emails) == ("TLDR Dév", 4)


@pytest.mark.django_db
def test_emails_become_items_and_are_collected_once(resend: dict[str, Any]) -> None:
    resend["inbox"] += [
        mail("a1", "Low Tech Weekly <hello@lowtech.example>", "On paper", headers=ONE_CLICK),
        mail("a2", "plain@notes.example", "Just words", html=None, text="One line.\n\nAnother."),
    ]
    newsletters.collect()

    paper, words = Item.objects.order_by("id")
    assert (paper.source, paper.title, paper.origin) == ("NL", "On paper", "Low Tech Weekly")
    assert paper.guid == "<a1@mail.example>" and paper.published_at.year == 2026
    assert [b["type"] for b in paper.blocks].count("image") == 1
    # What the email hides is not shown, and its tracking pixel is not a picture.
    assert "preview line" not in paper.body and "I said before" in paper.body
    # Nor is its furniture: the line at the top, the subject said again, the footer.
    assert paper.body.startswith("This week I went back") and paper.body.endswith("as it has.")
    assert (words.origin, words.body) == ("plain@notes.example", "One line.\n\nAnother.")
    # The picture was fetched as the email arrived; the pixel never.
    assert "GET cdn.lowtech.example/desk.png" in paths(resend)
    assert not any("track.lowtech.example" in path for path in paths(resend))

    sender = Sender.objects.get(address="hello@lowtech.example")
    assert (sender.emails, sender.unsubscribe) == (1, "https://lowtech.example/leave?u=7")
    assert Connection.objects.get(source="NL").cursor == "a2"

    resend["asked"].clear()
    resend["inbox"].append(mail("a3", "Low Tech Weekly <hello@lowtech.example>", "Second"))
    newsletters.collect()
    assert [i.title for i in Item.objects.order_by("id")] == ["On paper", "Just words", "Second"]
    # Only the new one was read, and it no longer offers a one-click unsubscribe.
    assert paths(resend)[:2] == ["GET api.resend.com/emails/receiving"] + [
        "GET api.resend.com/emails/receiving/a3"
    ]
    sender.refresh_from_db()
    assert (sender.emails, sender.unsubscribe) == (2, "")


@pytest.mark.django_db
def test_a_blocked_senders_mail_is_not_read(resend: dict[str, Any]) -> None:
    Sender.objects.create(address="spam@junk.example", name="Junk", blocked=True)
    resend["inbox"].append(mail("b1", "Junk <SPAM@junk.example>", "Buy now"))
    newsletters.collect()
    assert Item.objects.count() == 0
    assert paths(resend) == ["GET api.resend.com/emails/receiving"]
    assert Connection.objects.get(source="NL").cursor == "b1"


@pytest.mark.django_db
def test_an_unsigned_email_offers_no_one_click_unsubscribe(resend: dict[str, Any]) -> None:
    unsigned = {"spf": "pass", "dkim": "gray", "dmarc": "fail"}
    resend["inbox"].append(
        mail("c1", "Forged <x@forged.example>", "Hi", headers=ONE_CLICK, authentication=unsigned)
    )
    newsletters.collect()
    assert Sender.objects.get().unsubscribe == ""


def test_a_refused_key_is_said_and_an_install_without_one_does_nothing(
    owner_client: Client, resend: dict[str, Any], settings: Any
) -> None:
    resend["status"] = 401
    newsletters.collect()
    state = owner_client.get("/api/sources/newsletters").json()
    assert (state["set_up"], state["address"]) == (True, ADDRESS)
    assert state["problem"] == newsletters.REJECTED and state["synced_at"]
    assert "re_test_key" not in json.dumps(state)

    settings.RESEND_KEY = settings.NEWSLETTER_ADDRESS = ""
    resend["asked"].clear()
    newsletters.collect()
    assert resend["asked"] == []
    assert owner_client.get("/api/sources/newsletters").json()["set_up"] is False


def test_a_sender_can_be_blocked_and_unsubscribed_from(
    owner_client: Client, resend: dict[str, Any]
) -> None:
    resend["inbox"].append(mail("d1", "Low Tech <hello@lowtech.example>", "One", headers=ONE_CLICK))
    resend["inbox"].append(mail("d2", "Other <o@other.example>", "Two"))
    newsletters.collect()
    low, other = owner_client.get("/api/sources/newsletters").json()["senders"]
    assert (low["name"], low["emails"], low["can_unsubscribe"]) == ("Low Tech", 1, True)
    assert other["can_unsubscribe"] is False

    path = f"/api/sources/newsletters/senders/{other['id']}"
    blocked = owner_client.patch(path, {"blocked": True}, content_type="application/json")
    assert blocked.json()["senders"][1]["blocked"] is True
    # It offered no one-click unsubscribe, so there is nothing to send.
    refused = post(owner_client, f"sources/newsletters/senders/{other['id']}/unsubscribe")
    assert (refused.status_code, refused.json()["detail"]) == (422, newsletters.NO_ONE_CLICK)

    resend["asked"].clear()
    done = post(owner_client, f"sources/newsletters/senders/{low['id']}/unsubscribe")
    assert done.status_code == 200
    sent = resend["asked"][-1]
    assert (sent.method, str(sent.url)) == ("POST", "https://lowtech.example/leave?u=7")
    assert sent.content == b"List-Unsubscribe=One-Click"
    low = done.json()["senders"][0]
    assert low["blocked"] and low["unsubscribed_at"] and not low["can_unsubscribe"]


def test_a_sender_that_refuses_is_not_marked_unsubscribed(
    owner_client: Client, resend: dict[str, Any]
) -> None:
    sender = Sender.objects.create(
        address="a@b.example", name="A", unsubscribe="https://b.example/leave"
    )
    resend["status"] = 500
    refused = post(owner_client, f"sources/newsletters/senders/{sender.pk}/unsubscribe")
    assert (refused.status_code, refused.json()["detail"]) == (422, newsletters.REFUSED)
    sender.unsubscribe = "http://intranet.example/leave"
    sender.save()
    resend["status"] = 200
    assert (
        post(owner_client, f"sources/newsletters/senders/{sender.pk}/unsubscribe").status_code
        == 422
    )
    sender.refresh_from_db()
    assert not sender.blocked and sender.unsubscribed_at is None


def test_an_email_can_be_removed(owner_client: Client, resend: dict[str, Any]) -> None:
    resend["inbox"].append(mail("e1", "Low Tech <hello@lowtech.example>", "One"))
    newsletters.collect()
    item = Item.objects.get()
    assert owner_client.delete(f"/api/items/{item.pk}").status_code == 204
    newsletters.collect()
    # It does not come back: collecting goes on from the last email kept.
    assert Item.objects.count() == 0


@pytest.mark.django_db
def test_an_email_that_cannot_be_kept_is_skipped_and_the_rest_are_kept(
    resend: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    resend["inbox"] += [
        mail("f1", "Bad\x00 Name <bad@odd.example>", "With a NUL\x00 in it"),
        mail("f2", "Broken <broken@odd.example>", "Cannot be read", created_at="not a date"),
        mail("f3", "Low Tech <hello@lowtech.example>", "Fine"),
    ]
    newsletters.collect()
    # The NUL is dropped, the unreadable email is left out, and the one after it is kept.
    assert [i.title for i in Item.objects.order_by("id")] == ["With a NUL in it", "Fine"]
    state = Connection.objects.get(source="NL")
    assert (state.cursor, state.problem) == ("f3", "")
    assert Sender.objects.get(address="bad@odd.example").name == "Bad Name"


@pytest.mark.django_db
def test_an_email_of_pictures_cannot_fill_the_disk(
    resend: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    pictures = "".join(
        f'<img src="https://cdn.odd.example/{n}.png" width="600">' for n in range(500)
    )
    resend["inbox"].append(
        mail("g1", "Odd <odd@odd.example>", "Pictures", html=f"<p>Look.</p>{pictures}")
    )
    monkeypatch.setattr("reader.images.MAX_KEPT_BYTES", 40)
    newsletters.collect()
    item = Item.objects.get()
    # No more than a hundred are part of the email at all, and keeping stops at the byte cap:
    # each stand-in picture is four bytes, so the eleventh takes it over forty.
    assert [b["type"] for b in item.blocks].count("image") == 100
    assert sum("cdn.odd.example" in path for path in paths(resend)) == 11
