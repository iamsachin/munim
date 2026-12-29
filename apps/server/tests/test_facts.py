"""Fact check: some words, checked once against the web by the owner's own press, and kept."""

import json
from typing import Any

import httpx2
import pytest
from django.test import Client
from django.utils import timezone

from ai import providers
from ai.models import FeatureModel, Provider, Usage
from reader import facts
from reader.models import FactCheck, Item
from reader.tasks import check_fact

# The stand-in for both providers and an accepted key, as the Ask tests have them.
from tests.test_ask import KEY, model, ready  # noqa: F401

QUOTE = "The target of 10,000 steps came from a pedometer."
PLACE = {"unit": 1, "start": 0, "end": len(QUOTE), "quote": QUOTE}
PAGES = {"https://journal.example/steps?utm_source=openai": "Steps and mortality"}


@pytest.fixture
def item(owner_client: Client) -> Item:
    return Item.objects.create(
        source="NL",
        guid="a",
        title="Four years of walking",
        body=QUOTE,
        published_at=timezone.now(),
    )


def answer(**changed: Any) -> str:
    sources = [
        {"url": "https://journal.example/steps/", "title": "Its own", "says": "Tells its history."},
        {"url": "https://made-up.example/", "title": "Never found", "says": "Nothing."},
    ]
    said = {"verdict": "supported", "why": "It was a product's name.", "sources": sources}
    return "Here: " + json.dumps({**said, **changed})


def ask(client: Client, item: Item, **changed: Any) -> Any:
    where = f"/api/items/{item.pk}/facts"
    return client.post(where, {**PLACE, **changed}, content_type="application/json")


def told(client: Client, item: Item) -> Any:
    return client.get(f"/api/items/{item.pk}/facts").json()


def on(provider: str = "openai") -> None:
    ready(provider)
    FeatureModel.objects.create(feature="fact", provider=provider, model="gpt-example")


def test_asked_once_with_only_the_words_and_the_title_and_kept(
    owner_client: Client,
    item: Item,
    model: Any,  # noqa: F811
) -> None:
    on()
    assert told(owner_client, item) == [] and model.seen == []
    model.said = answer(verdict="opinion", sources=[])
    first = ask(owner_client, item).json()
    assert first["status"] == "asked" and ask(owner_client, item).json()["id"] == first["id"]
    check_fact(check_id=first["id"])
    check_fact(check_id=first["id"])
    assert len(model.seen) == 1
    sent = model.seen[0][2]
    assert sent["tools"] == [{"type": "web_search"}] and sent["max_tool_calls"] == 5
    assert QUOTE in sent["input"] and item.title in sent["input"]
    [kept] = told(owner_client, item)
    assert (kept["status"], kept["says"]) == ("done", "Not something to check")
    assert ask(owner_client, item).json()["says"] == "Not something to check"
    assert len(model.seen) == 1 and Usage.objects.get().feature == "fact"


def test_only_pages_the_search_found_are_named() -> None:
    found = facts.read(answer(), PAGES)
    assert found["verdict"] == "supported"
    [source] = found["sources"]
    assert source["title"] == "Steps and mortality" and source["says"] == "Tells its history."
    # With none of them behind it, it is not a verdict on the facts.
    assert facts.read(answer(), {})["verdict"] == "unfound"
    assert facts.read(answer(), {"javascript:x": "No"})["sources"] == []


def test_the_pages_are_shown_as_they_are_found_and_stop_is_heard(
    owner_client: Client,
    item: Item,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    on()
    seen: list[Any] = []

    def searching(*args: Any, **_: Any) -> providers.Answer:
        args[6](PAGES)
        seen.extend(told(owner_client, item))
        if len(seen) > 1:
            owner_client.delete(f"/api/facts/{seen[-1]['id']}")
            args[6]({"https://other.example/": "Another"})
        return providers.Answer(answer(), 10, 10)

    monkeypatch.setattr(providers, "answer", searching)
    check_fact(check_id=ask(owner_client, item).json()["id"])
    assert (seen[0]["status"], seen[0]["sources"][0]["title"]) == ("asked", "Steps and mortality")
    assert told(owner_client, item)[0]["status"] == "done"
    # One already answered is kept.
    owner_client.delete(f"/api/facts/{seen[0]['id']}")
    check_fact(check_id=ask(owner_client, item, unit=2).json()["id"])
    assert [one["unit"] for one in told(owner_client, item)] == [1]


def test_what_stops_it_is_said_and_it_can_be_tried_again(
    owner_client: Client,
    item: Item,
    model: Any,  # noqa: F811
) -> None:
    refused = ask(owner_client, item).json()
    assert (refused["id"], refused["status"], refused["needs"]) == (0, "failed", "model")
    assert not FactCheck.objects.exists()
    on()
    model.status = 400
    check_fact(check_id=ask(owner_client, item).json()["id"])
    assert "may not be able to search the web" in told(owner_client, item)[0]["problem"]
    model.status = 200
    model.said = "I would rather not."
    check_fact(check_id=ask(owner_client, item).json()["id"])
    [failed] = told(owner_client, item)
    assert (failed["status"], failed["problem"]) == ("failed", facts.UNREADABLE)


def test_a_passage_may_run_over_several_units(owner_client: Client, item: Item) -> None:
    on()
    over = {"unit": 1, "start": 9, "end_unit": 3, "end": 4, "quote": "steps.\nThen\nmore"}
    assert ask(owner_client, item, **over).json()["end_unit"] == 3
    assert ask(owner_client, item, **{**over, "end_unit": 1}).status_code == 422
    where = f"/api/items/{item.pk}/highlights"
    made = owner_client.post(where, over, content_type="application/json").json()
    assert (made["unit"], made["end_unit"], made["quote"]) == (1, 3, over["quote"])
    noted = owner_client.patch(
        f"/api/highlights/{made['id']}", {"note": "Yes"}, content_type="application/json"
    )
    assert noted.status_code == 200
    # The same words again are the same highlight.
    again = owner_client.post(where, over, content_type="application/json").json()
    assert again["id"] == made["id"]


def test_x_too_much_and_nothing_are_refused(owner_client: Client, item: Item) -> None:
    on()
    assert ask(owner_client, item, quote=" ").status_code == 422
    assert ask(owner_client, item, quote="a" * (facts.LONGEST + 1)).status_code == 422
    Item.objects.filter(pk=item.pk).update(source="X")
    assert ask(owner_client, item).status_code == 422
    assert not FactCheck.objects.exists()


def _events(*events: tuple[str, dict[str, Any]]) -> bytes:
    return "".join(
        f"event: {name}\ndata: {json.dumps({'type': name, **data})}\n\n" for name, data in events
    ).encode()


def _searched(url: str) -> dict[str, Any]:
    action = {"type": "search", "query": "steps", "sources": [{"type": "url", "url": url}]}
    return {"id": "ws_1", "type": "web_search_call", "status": "completed", "action": action}


def test_both_providers_say_which_pages_they_found(monkeypatch: pytest.MonkeyPatch) -> None:
    url = "https://journal.example/steps"
    cited = {"type": "url_citation", "url": url, "title": "Steps", "start_index": 0, "end_index": 1}
    part = {"type": "output_text", "text": "Yes.", "annotations": [cited]}
    message = {
        "id": "msg_1",
        "type": "message",
        "role": "assistant",
        "status": "completed",
        "content": [part],
    }
    response = {"id": "r", "object": "response", "output": [_searched(url), message]}
    openai = _events(
        (
            "response.output_item.done",
            {"item": _searched(url), "output_index": 0, "sequence_number": 1},
        ),
        ("response.output_text.delta", {"delta": "Yes.", "sequence_number": 2}),
        ("response.completed", {"response": response, "sequence_number": 3}),
    )
    start: dict[str, Any] = {
        "id": "msg_1",
        "type": "message",
        "role": "assistant",
        "model": "claude-example",
        "content": [],
        "stop_reason": None,
        "stop_sequence": None,
        "usage": {"input_tokens": 1, "output_tokens": 1},
    }
    result = {"type": "web_search_result", "url": url, "title": "Steps", "encrypted_content": "x"}
    results = {"type": "web_search_tool_result", "tool_use_id": "srv_1", "content": [result]}
    anthropic = _events(
        ("message_start", {"message": start}),
        ("content_block_start", {"index": 0, "content_block": results}),
        ("content_block_stop", {"index": 0}),
        ("content_block_start", {"index": 1, "content_block": {"type": "text", "text": ""}}),
        ("content_block_delta", {"index": 1, "delta": {"type": "text_delta", "text": "Yes."}}),
        ("content_block_stop", {"index": 1}),
        (
            "message_delta",
            {
                "delta": {"stop_reason": "end_turn", "stop_sequence": None},
                "usage": {"output_tokens": 2},
            },
        ),
        ("message_stop", {}),
    )

    def handler(request: httpx2.Request) -> httpx2.Response:
        stream = anthropic if request.url.host == "api.anthropic.com" else openai
        return httpx2.Response(200, content=stream, headers={"Content-Type": "text/event-stream"})

    monkeypatch.setattr(providers, "TRANSPORT", httpx2.MockTransport(handler))
    for provider in Provider:
        told: list[dict[str, str]] = []
        got = providers.answer(provider, KEY, "m", "i", "p", lambda _: None, told.append)
        assert got.text == "Yes."
        assert url in told[0] and told[-1][url] == "Steps"
