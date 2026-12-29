from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest
from django.utils import timezone

from account.models import Preferences
from ai import calls, providers
from ai.models import Feature, FeatureModel, ProviderKey, Usage
from munim import vault

SERVER = Path(__file__).parent.parent


def test_only_one_place_calls_a_model() -> None:
    """Anything else could forget the monthly limit, or what the call cost."""
    apps = [
        file
        for app in ("account", "ai", "munim", "reader")
        for file in SERVER.glob(f"{app}/**/*.py")
    ]
    assert [f.name for f in apps if "providers.answer(" in f.read_text()] == ["calls.py"]


@pytest.fixture
def sent(db: None, monkeypatch: pytest.MonkeyPatch) -> list[str]:
    """What reaches the provider, which answers "Yes." a letter at a time."""
    asked: list[str] = []

    def answer(
        provider: Any,
        key: str,
        model: str,
        how: str,
        prompt: str,
        heard: Callable[[str], None],
        *_: Any,
        **__: Any,
    ) -> providers.Answer:
        asked.append(prompt)
        for letter in "Yes.":
            heard(letter)
        return providers.Answer("Yes.", 10, 2)

    monkeypatch.setattr(providers, "answer", answer)
    return asked


def choose_model() -> None:
    ProviderKey.objects.create(
        provider="openai", sealed=vault.seal("k" * 20), tail="kkkk", ok=True,
        checked_at=timezone.now(), models=["m"],
    )  # fmt: skip
    FeatureModel.objects.create(feature="ask", provider="openai", model="m")


def test_a_call_is_recorded_and_one_not_allowed_is_never_made(sent: list[str]) -> None:
    with pytest.raises(calls.Refused, match="None chosen."):
        calls.put(Feature.ASK, "None chosen.", "Be brief.", "Well?")
    choose_model()
    assert calls.put(Feature.ASK, "None chosen.", "Be brief.", "Well?") == "Yes."
    call = Usage.objects.get()
    assert (call.feature, call.tokens_in, call.tokens_out) == ("ask", 10, 2)
    prefs = Preferences.load()
    prefs.ai_limit = 0
    prefs.save()
    with pytest.raises(calls.Refused, match="AI is paused"):
        calls.put(Feature.ASK, "None chosen.", "Be brief.", "Well?")
    assert len(sent) == 1 and Usage.objects.count() == 1


def test_one_stopped_part_way_is_still_recorded(sent: list[str]) -> None:
    choose_model()

    def stop(piece: str) -> None:
        raise calls.Stopped

    with pytest.raises(calls.Stopped):
        calls.put(Feature.ASK, "None chosen.", "i" * 40, "a" * 40, stop)
    assert Usage.objects.get().tokens_in == 20
