"""The one place that talks to the AI providers, through their official SDKs."""

from collections.abc import Callable
from dataclasses import dataclass
from itertools import islice

import anthropic
import httpx2
import openai
from openai.types.responses import ResponseOutputItem

from ai.models import Provider

TIMEOUT_SECONDS = 10
# More than any provider lists; a bound on what one answer can make Munim store.
MOST_MODELS = 500
# Kinds of OpenAI model that make pictures, sound or numbers, named as OpenAI names them. These
# are kinds, not models: a new text model appears by itself, and a new kind missing from here
# is only one more line in the list the owner chooses from.
NOT_TEXT = (
    "image",
    "audio",
    "realtime",
    "live",
    "transcribe",
    "tts",
    "whisper",
    "embedding",
    "moderation",
)

# Replaced in tests, so that nothing there reaches a real provider.
TRANSPORT: httpx2.BaseTransport | None = None


# An answer may take a model a while, and may not be endless.
ANSWER_TIMEOUT_SECONDS = 180
MAX_ANSWER_TOKENS = 8000
# Each search is charged for by itself, beside the tokens.
MOST_SEARCHES = 5


@dataclass(frozen=True)
class Answer:
    text: str
    tokens_in: int
    tokens_out: int


class Failed(Exception):
    """The provider did not answer. Its message is for the owner and never contains the key."""


def answer(
    provider: Provider,
    key: str,
    model: str,
    instructions: str,
    prompt: str,
    heard: Callable[[str], None],
    found: Callable[[dict[str, str]], None] | None = None,
    *,
    searches: int = MOST_SEARCHES,
    searched: Callable[[str], None] | None = None,
) -> Answer:
    """What the model says to the prompt, and the tokens that took. The answer is streamed:
    `heard` is given each piece as it arrives, so it can be shown while it is written, and
    nothing ("") while the model is at something else. One call, no retries: a call that may
    have been paid for is not made twice. With `found`, the provider
    searches the web for it, and `found` is given the pages as they are found: their titles,
    where told, by their addresses. It searches at most `searches` times, and `searched` is
    given the words of each search."""
    name = provider.label
    text = ""
    used = (0, 0)
    try:
        if provider == Provider.OPENAI:
            with openai.OpenAI(
                api_key=key,
                timeout=ANSWER_TIMEOUT_SECONDS,
                max_retries=0,
                http_client=openai.DefaultHttpxClient(transport=TRANSPORT),
            ) as client:
                events = client.responses.create(
                    model=model,
                    instructions=instructions,
                    input=prompt,
                    max_output_tokens=MAX_ANSWER_TOKENS,
                    # The owner's reading is not left with OpenAI for longer than the call.
                    store=False,
                    stream=True,
                    tools=[{"type": "web_search"}] if found else openai.omit,
                    max_tool_calls=searches if found else openai.omit,
                    include=["web_search_call.action.sources"] if found else openai.omit,
                )
                for event in events:
                    if event.type == "response.output_text.delta":
                        text += event.delta
                        heard(event.delta)
                    # "incomplete" is an answer cut short at the most tokens allowed: it was
                    # paid for, so it is kept and counted like a whole one.
                    elif event.type in ("response.completed", "response.incomplete"):
                        usage = event.response.usage
                        used = (usage.input_tokens, usage.output_tokens) if usage else used
                        if found:
                            found(_pages(event.response.output))
                    elif event.type in ("response.failed", "error"):
                        raise Failed(f"{name} stopped before finishing its answer.")
                    elif found and event.type == "response.output_item.done":
                        found(_pages([event.item]))
                        item = event.item
                        if searched and item.type == "web_search_call":
                            if item.action.type == "search":
                                for words in item.action.queries or [item.action.query or ""]:
                                    if words:
                                        searched(words)
                    else:
                        heard("")
        else:
            with (
                anthropic.Anthropic(
                    api_key=key,
                    timeout=ANSWER_TIMEOUT_SECONDS,
                    max_retries=0,
                    http_client=anthropic.DefaultHttpxClient(transport=TRANSPORT),
                ) as claude,
                claude.messages.stream(
                    model=model,
                    max_tokens=MAX_ANSWER_TOKENS,
                    system=instructions,
                    messages=[{"role": "user", "content": prompt}],
                    # The search every model listed has: the later ones need newer models.
                    tools=[
                        {
                            "type": "web_search_20250305",
                            "name": "web_search",
                            "max_uses": searches,
                        }
                    ]
                    if found
                    else anthropic.omit,
                ) as stream,
            ):
                for piece in stream:
                    heard(piece.text if piece.type == "text" else "")
                    if found and piece.type == "content_block_stop":
                        block = piece.content_block
                        if searched and block.type == "server_tool_use":
                            if words := str(block.input.get("query") or ""):
                                searched(words)
                        # A search that failed has an error where its results would be.
                        if block.type == "web_search_tool_result" and isinstance(
                            block.content, list
                        ):
                            found({page.url: page.title for page in block.content})
                message = stream.get_final_message()
                if message.stop_reason == "refusal":
                    raise Failed(f"{name} declined to answer that.")
                text = "".join(block.text for block in message.content if block.type == "text")
                used = (message.usage.input_tokens, message.usage.output_tokens)
    except (openai.AuthenticationError, anthropic.AuthenticationError):
        raise Failed(f"{name} rejected the key. Replace it under AI.") from None
    except (openai.APIStatusError, anthropic.APIStatusError) as problem:
        if found and problem.status_code == 400:
            raise Failed(
                f"{name} refused the question. The model you chose may not be able to search "
                "the web: choose another under AI."
            ) from None
        raise Failed(f"{name} answered {problem.status_code}, so there is no answer.") from None
    except (openai.APIConnectionError, anthropic.APIConnectionError):
        raise Failed(f"{name} could not be reached, so there is no answer.") from None
    except (openai.APIError, anthropic.APIError):
        # Whatever else goes wrong once the answer has begun to arrive.
        raise Failed(f"{name} stopped before finishing its answer.") from None
    if not text.strip():
        raise Failed(f"{name} gave no answer.")
    return Answer(text.strip(), *used)


def _pages(output: list[ResponseOutputItem]) -> dict[str, str]:
    """The pages OpenAI searched. It gives titles only of those it cites in the text."""
    pages: dict[str, str] = {}
    for item in output:
        if item.type == "web_search_call":
            if item.action.type == "search":
                pages |= {source.url: "" for source in item.action.sources or []}
            elif item.action.url:
                pages.setdefault(item.action.url, "")
        elif item.type == "message":
            for part in item.content:
                for cited in part.annotations if part.type == "output_text" else []:
                    if cited.type == "url_citation":
                        pages[cited.url] = cited.title
    return pages


class Unreachable(Exception):
    """The provider could not be asked, so nothing was learned. Its message is for the owner
    and never contains the key."""


def models_of(provider: Provider, key: str) -> list[str] | None:
    """The ids of the models the provider lists for this key, newest first, or None if it
    rejects the key. Listing models is the one call that needs a key and costs nothing."""
    name = provider.label
    try:
        if provider == Provider.OPENAI:
            with openai.OpenAI(
                api_key=key,
                timeout=TIMEOUT_SECONDS,
                max_retries=0,
                http_client=openai.DefaultHttpxClient(transport=TRANSPORT),
            ) as client:
                # OpenAI lists every kind of model and does not say which answer in text.
                listed = sorted(
                    islice(client.models.list(), MOST_MODELS),
                    key=lambda model: model.created,
                    reverse=True,
                )
                return [m.id for m in listed if not any(kind in m.id for kind in NOT_TEXT)]
        with anthropic.Anthropic(
            api_key=key,
            timeout=TIMEOUT_SECONDS,
            max_retries=0,
            http_client=anthropic.DefaultHttpxClient(transport=TRANSPORT),
        ) as client:
            # Anthropic lists the newest first, a page at a time; iterating asks for the rest.
            return [model.id for model in islice(client.models.list(limit=100), MOST_MODELS)]
    except (openai.AuthenticationError, anthropic.AuthenticationError):
        return None
    except (openai.APIStatusError, anthropic.APIStatusError) as problem:
        raise Unreachable(
            f"{name} answered {problem.status_code}, so the key was not checked."
        ) from None
    except (openai.APIConnectionError, anthropic.APIConnectionError):
        raise Unreachable(f"{name} could not be reached, so the key was not checked.") from None
