"""Search: what the box in the Stream finds, and which words of an article matched."""

import re

from django.contrib.postgres.search import SearchQuery
from django.db import connection
from django.db.models import Q

from reader.models import SEARCH_LANGUAGE, SEARCHED_CHARACTERS, Feed, Item

_WORD = re.compile(r"[^\W_]+")
# A quoted phrase, an exclusion (-word) or an alternative (OR): the owner is writing a query.
_OPERATORS = re.compile(r'"|(^|\s)-\w|\bor\b', re.IGNORECASE)


def matching(typed: str) -> tuple[Q, Q | None]:
    """What the search box finds: the first choice, and what to fall back on if that finds
    nothing.

    The words typed are looked for together, in that order, in the title or the text: "movement
    of data" finds the article that says so, not every article with both words somewhere. Only
    if none does are articles with all the words, anywhere, shown instead. Words match in any
    form ("protocols" finds "protocol"); the last may still be being typed, so it also matches
    as the start of a word, never as the middle of one. A feed is found by its own name.
    """
    words = _WORD.findall(typed)
    if _OPERATORS.search(typed) or not words:
        # Phrases, OR and -exclusions, as written. Anything typed is accepted without error.
        written = SearchQuery(typed, search_type="websearch", config=SEARCH_LANGUAGE)
        return Q(search=written), None

    def all_words(joined_by: str) -> Q:
        terms = joined_by.join([*words[:-1], f"{words[-1]}:*"])
        return Q(search=SearchQuery(terms, search_type="raw", config=SEARCH_LANGUAGE))

    # A word half typed is not yet a form the text search knows, so titles are also matched
    # letter by letter from the start of each word.
    in_title, named = Q(), Feed.objects.all()
    for word in words:
        in_title &= Q(title__iregex=rf"\m{word}")
        named = named.filter(title__iregex=rf"\m{word}")
    # The feeds so named are found first, by themselves. Asked for across the join, they make
    # Postgres read every item's words instead of using the index on them.
    in_feed = Q(feed_id__in=list(named.values_list("pk", flat=True)))
    return all_words(" <-> ") | in_feed, all_words(" & ") | in_title | in_feed


_TERM = re.compile(r"(-?)([^\W_]+)")


def found_words(item: Item, typed: str) -> list[list[str]]:
    """For each word searched for, in order, the words in this item's text that match it.

    Postgres reduces words to a stem to compare them ("movements" and "movement" are both
    "movement"), so only it can say which of an article's words a search word stands for. The
    browser marks these words where they appear; it never has to know about stems.
    """
    written = bool(_OPERATORS.search(typed))
    terms = [
        word.lower()
        for minus, word in _TERM.findall(typed)
        if not minus and not (written and word.lower() == "or")
    ]
    if not terms:
        return []
    text = f"{item.title}\n{item.body[:SEARCHED_CHARACTERS]}\n{item.said[:SEARCHED_CHARACTERS]}"
    with connection.cursor() as cursor:
        cursor.execute("SELECT DISTINCT lower(token) FROM ts_parse('default', %s)", [text])
        words = {row[0] for row in cursor.fetchall() if _WORD.fullmatch(row[0])}
        # A word with no stem of its own (a stop word such as "of") stands for itself.
        cursor.execute(
            "SELECT word, coalesce((ts_lexize('english_stem', word))[1], word) "
            "FROM unnest(%s::text[]) AS word",
            [sorted(words | set(terms))],
        )
        stem = dict(cursor.fetchall())

    def matches(word: str, term: str, started: bool) -> bool:
        if stem[word] == stem[term]:
            return True
        # The last word may still be being typed: it matches as the start of a word.
        return started and (stem[word].startswith(stem[term]) or word.startswith(term))

    last = len(terms) - 1
    return [
        sorted(word for word in words if matches(word, term, started=n == last and not written))
        for n, term in enumerate(terms)
    ]


# How much of the text is shown on each side of a match.
AROUND = 70


def snippet(item: Item, typed: str) -> dict[str, object] | None:
    """The words round the first place a search matches in an item's text, or failing that in
    its replies: for a list of results, where the title alone does not say why a row is there.
    None if nothing was searched for, or the match is in the title, which is already shown.

    Words are compared by how they begin, which is near enough to Postgres's stems to find the
    place; the search itself is Postgres's."""
    terms = [word.lower() for minus, word in _TERM.findall(typed) if not minus]
    terms = [term for term in terms if term != "or" and len(term) > 1]
    if not terms:
        return None
    begun = "|".join(re.escape(term[: max(3, len(term) - 2)]) for term in terms)
    looked = re.compile(rf"(?<![^\W_])(?:{begun})[^\W_]*", re.IGNORECASE)
    if looked.search(item.title):
        return None
    for text, reply in ((item.body, False), (item.said, True)):
        text = text[:SEARCHED_CHARACTERS]
        match = looked.search(text)
        if match is None:
            continue
        first, last = max(0, match.start() - AROUND), min(len(text), match.end() + AROUND)
        before = re.sub(r"\s+", " ", text[first : match.start()]).lstrip()
        after = re.sub(r"\s+", " ", text[match.end() : last]).rstrip()
        # Cut at whole words, and say where something was left out.
        if first > 0:
            before = "\u2026" + (before.split(" ", 1)[1] if " " in before else "")
        if last < len(text):
            after = (after.rsplit(" ", 1)[0] if " " in after else "") + "\u2026"
        start = len(before.encode("utf-16-le")) // 2
        hit = match.group(0)
        return {
            "text": before + hit + after,
            "start": start,
            "end": start + len(hit.encode("utf-16-le")) // 2,
            "reply": reply,
        }
    return None
