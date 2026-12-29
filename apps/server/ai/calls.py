"""The one way a feature puts something to a model, so that none can forget to ask whether the
monthly limit is reached or to record what the call cost."""

from collections.abc import Callable

from ai import providers, spend
from ai.models import Feature, Provider, usable
from munim import vault

PAUSED = "AI is paused: this month's limit is reached. Raise it under AI, or wait for next month."


class Refused(providers.Failed):
    """Why a model was not asked, in words for the owner. Nothing was sent or paid for."""


class Stopped(Exception):
    """The owner pressed Stop, or removed what was asked, so the rest is not waited for. A
    feature raises it from what it is told while the model answers."""


def refusal(feature: Feature, no_model: str) -> tuple[str, str]:
    """Why a feature cannot ask a model now, and what would put it right ("model" or "limit"),
    or neither. Known without calling anyone. `no_model` is how the feature says it has none."""
    if spend.paused():
        return PAUSED, "limit"
    if usable(feature) is None:
        return no_model, "model"
    return "", ""


def put(
    feature: Feature,
    no_model: str,
    instructions: str,
    asked: str,
    heard: Callable[[str], None] = lambda piece: None,
    found: Callable[[dict[str, str]], None] | None = None,
    *,
    searches: int = providers.MOST_SEARCHES,
    searched: Callable[[str], None] | None = None,
) -> str:
    """What the feature's model answers, its cost recorded. The rest is as `providers.answer`
    has it. The limit and the model are looked at here, whatever was found when the owner
    asked: either may have changed since."""
    problem, _ = refusal(feature, no_model)
    ready = usable(feature)
    if problem or ready is None:
        raise Refused(problem or no_model)
    model, key = ready
    written = 0

    def counted(piece: str) -> None:
        nonlocal written
        written += len(piece)
        heard(piece)

    try:
        got = providers.answer(
            Provider(model.provider),
            vault.unseal(key.sealed),
            model.model,
            instructions,
            asked,
            counted,
            found,
            searches=searches,
            searched=searched,
        )
    except Stopped:
        # A call cut short is still charged for, and says no counts: about four letters each.
        # What a search had brought in by then is not known.
        spent = len(instructions + asked) // 4, written // 4
        spend.record(feature, model.provider, model.model, *spent)
        raise
    spend.record(feature, model.provider, model.model, got.tokens_in, got.tokens_out)
    return got.text
