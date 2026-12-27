"""What a word means, from English Wiktionary by its own API, when the owner looks one up in a
book. The word is all that is sent. It is no line of the activity log: there would be one for
every word."""

import json
import re
from functools import lru_cache
from typing import Any
from urllib.parse import quote

from lxml import html  # type: ignore[import-untyped]

from reader import feeds
from reader.blocks import from_html, text_of

SITE = "https://en.wiktionary.org/api/rest_v1/page/definition/"
WHAT = "dictionary"
MOST_KINDS = 4
MOST_MEANINGS = 4
MISSING = f"The {WHAT}'s server answered 404."

Entry = dict[str, Any]


def _entries(word: str) -> tuple[list[Entry], str]:
    """The word's meanings by its part of speech, and the word it is a form of, if it is one.
    Nothing if it has no page."""
    try:
        got = feeds.download(SITE + quote(word, safe=""), limit=1_000_000, what=WHAT)
    except feeds.FeedProblem as problem:
        if str(problem) == MISSING:
            return [], ""
        raise
    try:
        said = json.loads(got.content) if got else {}
    except ValueError:
        raise feeds.FeedProblem("The dictionary gave an answer that cannot be read.") from None
    found: list[Entry] = []
    form = ""
    for one in said.get("en", []) if isinstance(said, dict) else []:
        # Signs that are the same in every language: codes and symbols, not words.
        if one.get("language") != "English":
            continue
        meanings = []
        for meaning in one.get("definitions", []):
            told = str(meaning.get("definition") or "")
            words = " ".join(text_of(from_html(told)).split())
            if words:
                meanings.append(words[:400])
            if "form-of-definition-link" in told and not form:
                link = html.fromstring(f"<div>{told}</div>").xpath(
                    "//*[contains(@class, 'form-of-definition-link')]"
                )
                form = " ".join("".join(link[0].itertext()).split()) if link else ""
        if meanings:
            kind = str(one.get("partOfSpeech") or "").lower()
            found.append({"kind": kind, "meanings": meanings[:MOST_MEANINGS]})
    return found[:MOST_KINDS], form


@lru_cache(maxsize=500)
def look_up(word: str) -> tuple[tuple[str, tuple[Entry, ...]], ...]:
    """The word with its meanings, then the word it is a form of with its own: "eddying", then
    "eddy". Empty if Wiktionary has neither. A failure is not remembered."""
    bare = re.sub(r"['’]s?$", "", word.strip().replace("’", "'"))
    # A page is found by its exact letters: a word that begins a sentence has a capital.
    for tried in dict.fromkeys((bare, bare.lower(), bare.capitalize())):
        entries, form = _entries(tried)
        if not entries:
            continue
        told = [(tried, tuple(entries))]
        if form and form.lower() != tried.lower():
            others, _ = _entries(form)
            if others:
                told.append((form, tuple(others)))
        return tuple(told)
    return ()
