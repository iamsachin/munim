"""Is it worth reading: asked once, by the owner's own press, and kept."""

import json
from typing import Any

import pytest
from django.test import Client
from django.utils import timezone

from ai.models import FeatureModel, Usage
from reader import feeds, pages, worth
from reader.models import Item, Worth
from reader.tasks import judge_worth

# The stand-in for both providers and an accepted key, as the Ask tests have them.
from tests.test_ask import model, ready  # noqa: F401

FLUFF = "Everyone is talking about productivity. " * 60
GOOD = "We asked 412 engineers 😀 to log a week. The median was nine hours. " * 5


def said(text: str) -> dict[str, Any]:
    return {"type": "paragraph", "spans": [{"text": text.strip()}]}


@pytest.fixture
def article(owner_client: Client) -> Item:
    return Item.objects.create(
        source="NL",
        guid="a",
        title="Your engineers are waiting",
        body=FLUFF + GOOD,
        blocks=[said(FLUFF), said(GOOD)],
        published_at=timezone.now(),
    )


def answer(**changed: Any) -> str:
    marks = [
        {"from": 1, "to": 60, "kind": "fluff", "why": "Says nothing."},
        {"from": 62, "to": 62, "kind": "good", "why": "A figure."},
        # Already marked, and no such sentence: neither is a mark.
        {"from": 62, "to": 62, "kind": "low", "why": "Again."},
        {"from": 190, "to": 199, "kind": "low", "why": "Not there."},
    ]
    return "Here: " + json.dumps({"verdict": "skim", "why": "One part.", "marks": marks, **changed})


def on() -> None:
    ready()
    FeatureModel.objects.create(feature="worth", provider="openai", model="gpt-example")


def ask(client: Client, **of: Any) -> Any:
    return client.post("/api/worth", of, content_type="application/json")


def test_nothing_is_sent_until_asked_and_what_was_said_is_kept(
    owner_client: Client,
    article: Item,
    model: Any,  # noqa: F811
) -> None:
    on()
    where = f"/api/worth?item_id={article.pk}"
    assert owner_client.get(where).json()["status"] == "ready"
    owner_client.get(f"/api/items/{article.pk}")
    assert model.seen == [] and not Worth.objects.exists()

    model.said = answer()
    assert ask(owner_client, item_id=article.pk).json()["status"] == "asked"
    # Pressed again while it is being read, it is still one question.
    ask(owner_client, item_id=article.pk)
    judge_worth(worth_id=Worth.objects.get().pk)
    judge_worth(worth_id=Worth.objects.get().pk)
    assert len(model.seen) == 1
    assert "[62] The median was nine hours." in json.dumps(model.seen[0][2])

    told = owner_client.get(where).json()
    assert (told["status"], told["verdict"], told["why"]) == ("done", "Skim it", "One part.")
    assert told["lead"] == "The good parts are 1 of its 2 minutes"
    fluff, good = told["marks"]
    assert (fluff["unit"], fluff["start"], fluff["end"]) == (0, 0, len(FLUFF.strip()))
    # Counted as JavaScript and Swift count, in which the face before it is two.
    in_utf16 = GOOD.encode("utf-16-le")
    assert (
        in_utf16[good["start"] * 2 : good["end"] * 2].decode("utf-16-le")
        == "The median was nine hours."
    )
    assert good["why"] == "A figure."
    assert sum(step["size"] for step in told["strip"]) == worth.STEPS
    assert told["strip"][0]["kind"] == "fluff"
    # Asked for again it is answered from what was kept, and the list says it.
    assert ask(owner_client, item_id=article.pk).json()["status"] == "done"
    assert len(model.seen) == 1 and Usage.objects.get().feature == "worth"
    assert owner_client.get("/api/items").json()[0]["verdict"] == "Skim it"


def test_what_stops_it_is_said_and_it_can_be_tried_again(
    owner_client: Client,
    article: Item,
    model: Any,  # noqa: F811
) -> None:
    told = ask(owner_client, item_id=article.pk).json()
    assert (told["status"], told["needs"]) == ("failed", "model")
    assert not Worth.objects.exists()

    on()
    for wrong in ("I would rather not.", answer(verdict="maybe")):
        model.said = wrong
        ask(owner_client, item_id=article.pk)
        judge_worth(worth_id=Worth.objects.get().pk)
        told = owner_client.get(f"/api/worth?item_id={article.pk}").json()
        assert (told["status"], told["problem"]) == ("failed", worth.UNREADABLE)
    model.said = answer()
    ask(owner_client, item_id=article.pk)
    judge_worth(worth_id=Worth.objects.get().pk)
    assert owner_client.get(f"/api/worth?item_id={article.pk}").json()["status"] == "done"


def test_stopped_it_is_forgotten_but_what_it_cost_is_not(
    owner_client: Client,
    article: Item,
    model: Any,  # noqa: F811
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    on()
    monkeypatch.setattr(worth, "LOOK_EVERY_SECONDS", 0)
    model.said = answer()
    where = f"/api/worth?item_id={article.pk}"
    model.between = lambda: owner_client.delete(where)
    ask(owner_client, item_id=article.pk)
    judge_worth(worth_id=Worth.objects.get().pk)
    assert owner_client.get(where).json()["status"] == "ready"
    assert Usage.objects.get().tokens_in > 0


def test_too_short_or_a_post_of_x_cannot_be_asked(owner_client: Client, article: Item) -> None:
    on()
    Item.objects.filter(pk=article.pk).update(source="X")
    assert owner_client.get(f"/api/worth?item_id={article.pk}").json()["status"] == "none"
    assert ask(owner_client, item_id=article.pk).status_code == 422
    Item.objects.filter(pk=article.pk).update(source="NL", blocks=[said("Short.")])
    assert ask(owner_client, item_id=article.pk).status_code == 422


def test_a_mark_in_a_reply_follows_it_when_the_discussion_grows(
    owner_client: Client,
    article: Item,
    model: Any,  # noqa: F811
) -> None:
    on()

    def reply(who: str, text: str) -> dict[str, Any]:
        at = timezone.now().isoformat()
        return {"who": who, "at": at, "depth": 0, "blocks": [said(text)]}

    article.comments = [reply("ana", "I measured it.")]
    article.save()
    first = len(worth.sentences(worth.of_item(article)))
    model.said = answer(
        verdict="replies",
        marks=[{"from": first, "to": first, "kind": "good", "why": "First-hand."}],
    )
    ask(owner_client, item_id=article.pk)
    judge_worth(worth_id=Worth.objects.get().pk)
    assert "Reply by ana:" in json.dumps(model.seen[0][2])
    article.comments = [reply("ben", "Newer."), *article.comments]
    article.save()
    told = owner_client.get(f"/api/worth?item_id={article.pk}").json()
    assert told["lead"] == "1 of 2 is worth opening"
    assert [(m["reply"], m["unit"]) for m in told["marks"]] == [(1, 0)]
    # Its words gone, so is the mark.
    article.comments = []
    article.save()
    assert owner_client.get(f"/api/worth?item_id={article.pk}").json()["marks"] == []


def test_a_preview_is_judged_from_what_is_held_and_keeps_it_when_saved(
    owner_client: Client,
    model: Any,  # noqa: F811
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    on()
    url = "https://site.example/habits"
    # A page nobody previewed is not fetched for this.
    assert owner_client.get(f"/api/worth?url={url}").status_code == 404
    body = f"<article><p>{FLUFF}</p><p>{GOOD}</p></article>"
    html = f"<html><head><title>Habits</title></head><body>{body}</body></html>"
    fetched = []

    def download(address: str, **_: Any) -> feeds.Download:
        fetched.append(address)
        return feeds.Download(html.encode(), "text/html", "", "")

    monkeypatch.setattr(feeds, "download", download)
    pages.read(url, hold=True)
    model.said = answer(verdict="skip")
    assert ask(owner_client, url=url).json()["status"] == "asked"
    judge_worth(worth_id=Worth.objects.get().pk)
    assert owner_client.get(f"/api/worth?url={url}").json()["verdict"] == "Skip it"
    item = pages.save(url)
    assert Worth.objects.get().item == item
    # From the item and from another preview of its address alike.
    assert owner_client.get(f"/api/worth?item_id={item.pk}").json()["verdict"] == "Skip it"
    assert owner_client.get(f"/api/worth?url={url}").json()["verdict"] == "Skip it"
    assert len(fetched) == 1 and len(model.seen) == 1
