"""Code coloured by its language (owner's request, 2026-12-07).

A code block is kept as its text alone, and almost nothing a source sends says what language it
is in. So the language is told from the code itself, by the marks each language leaves
(`SIGNS`), and the code is then cut into its parts by Pygments' lexer for that language. Both
apps only draw the parts in colours, so they cannot disagree about what is a string.

This is worked out when an item is sent, never stored: what is kept stays the text the source
gave, and a better guess later needs no migration. Code whose language cannot be told is sent
as it is, in one colour, since a wrong colouring is worse than none.
"""

import json
import re
from functools import lru_cache
from typing import Any

from pygments.lexers import get_lexer_by_name
from pygments.token import Comment, Keyword, Name, Number, String
from pygments.util import ClassNotFound

# What a line typed at a shell begins with.
_COMMAND = "(sudo|apt|brew|npm|pnpm|yarn|pip|uv|git|docker|curl|wget|cd|mkdir|cargo|kubectl)"
# What each language's code tends to have that the others' does not. A language needs two of
# its marks to be taken for it (one is too easily chance); the first with the most marks wins.
_SIGNS: dict[str, tuple[str, ...]] = {
    "python": (
        r"^\s*def \w+\(.*\).*:\s*$",
        r"^\s*(from [\w.]+ )?import [\w.]+",
        r"\bself\b",
        r"^\s*(elif .*|else|try|except.*|finally):\s*$",
        r"\b(None|True|False)\b",
        r"^\s*class \w+(\(.*\))?:\s*$",
        r"\bprint\(",
        r"^\s*(if|for|while|with) .*:\s*$",
    ),
    "javascript": (
        r"\b(const|let|var) \w+ =",
        r"=>",
        r"\bfunction\b",
        r"\bconsole\.\w+\(",
        r"\brequire\(['\"]",
        r"^\s*(import|export) .*from ['\"]",
        r"===|!==",
        r"\b(document|window)\.",
        r"\bawait \w",
    ),
    "go": (
        r"^package \w+",
        r"\bfunc (\(\w+ \*?\w+\) )?\w+\(",
        r":=",
        r"\bfmt\.\w+\(",
        r"\berr != nil\b",
        r"\b(defer|chan|go func)\b",
        r"^\s*import \(",
    ),
    "rust": (
        r"\bfn \w+",
        r"\blet mut\b",
        r"\bimpl\b",
        r"\bpub (fn|struct|enum|mod)\b",
        r"\bprintln!\(",
        r"&mut\b|&str\b|&self\b",
        r"\buse \w+(::\w+)+",
        r"\bmatch \w+.*\{",
    ),
    "java": (
        r"\bpublic (static )?(final )?(void|class|int|String)\b",
        r"\bSystem\.out\.",
        r"\b(private|protected) \w+",
        r"@Override\b",
        r"^import java\.",
        r"\bnew \w+(<.*>)?\(",
    ),
    "c": (
        r"#include\s*<\w+\.h>",
        r"\bint main\(",
        r"\bprintf\(",
        r"\b(malloc|free|sizeof)\(",
        r"\bstruct \w+ \*?\w*",
        r"\bchar \*",
    ),
    "cpp": (
        r"#include\s*<\w+>",
        r"\bstd::",
        r"\b(cout|cin|endl)\b",
        r"\btemplate\s*<",
        r"\bnullptr\b",
        r"\bnamespace \w+",
    ),
    "csharp": (
        r"^using System",
        r"\bConsole\.Write",
        r"\bpublic (class|static|async|void)\b",
        r"\bvar \w+ = new\b",
        r"\bnamespace \w+",
        r"\bstring\[\]",
    ),
    "ruby": (
        r"^\s*def \w+",
        r"^\s*end\s*$",
        r"\bputs\b",
        r"\bdo \|\w+",
        r"\brequire ['\"]",
        r"\.each\b",
        r"\bnil\b",
    ),
    "php": (r"<\?php", r"\$\w+\s*=", r"\$this->", r"\becho\b", r"\bfunction \w+\("),
    "swift": (
        r"\bfunc \w+\(",
        r"\blet \w+(: [\w\[\]?]+)? =",
        r"\bguard let\b|\bif let\b",
        r"^import (SwiftUI|Foundation|UIKit)",
        r"\b(struct|class|enum) \w+: \w+",
        r"@(State|MainActor|Published|Observable)\b",
    ),
    "kotlin": (
        r"\bfun \w+\(",
        r"\bval \w+",
        r"\bprintln\(",
        r"\bdata class\b",
        r"\bwhen \(",
        r"\bvar \w+: \w+",
    ),
    "sql": (
        r"(?i)\bselect\b[\s\S]+\bfrom\b",
        r"(?i)\binsert into\b",
        r"(?i)\bcreate (table|index)\b",
        r"(?i)\bwhere\b",
        r"(?i)\bjoin\b[\s\S]+\bon\b",
        r"(?i)\bupdate \w+ set\b",
        r"(?i)\b(group|order) by\b",
    ),
    "html": (r"<!DOCTYPE html", r"</\w+>", r"<(div|span|p|a|html|head|body|script|ul|li|img)\b"),
    "css": (
        r"[\w.#:-]+\s*\{[^}]*:\s*[^;{}]+;",
        r"@media\b",
        r"\b(color|margin|padding|display|font-size)\s*:",
    ),
    "bash": (
        r"^\s*\$ \w",
        r"^#!/.*\b(ba|z)?sh\b",
        rf"^\s*{_COMMAND} ",
        # Two lines of commands, one after the other: nothing else is written so.
        rf"^\s*{_COMMAND} .*\n\s*{_COMMAND} ",
        r"\|\s*(grep|awk|sed|xargs)\b",
        r"\s&&\s",
        r"^\s*(export \w+=|echo )",
    ),
    "toml": (r"^\[[\w.-]+\]\s*$", r"^[\w-]+ = (\"|\[|\d|true|false)"),
    "yaml": (r"^\s*[\w-]+:\s*$", r"^\s*- [\w\"']", r"^---\s*$", r"^\s*[\w-]+: [\w\"'\[{]"),
    "diff": (r"^@@ .* @@", r"^\+\+\+ ", r"^--- ", r"^[+-][^+-]"),
}
_SIGNS_OF = {
    name: tuple(re.compile(sign, re.MULTILINE) for sign in signs) for name, signs in _SIGNS.items()
}
# What TypeScript has that JavaScript does not.
_TYPED = re.compile(r":\s*(string|number|boolean|void|unknown)\b|\binterface \w+|\btype \w+ =")
# Longer code than this is not coloured: it is seldom read, and lexing it holds up the answer.
MOST_CHARACTERS = 20_000


def language(text: str) -> str:
    """The language code is written in, as Pygments names it, or '' if it cannot be told."""
    if text.lstrip()[:1] in "{[":
        try:
            json.loads(text)
        except ValueError:
            pass
        else:
            return "json"
    marks = {
        name: sum(bool(sign.search(text)) for sign in signs) for name, signs in _SIGNS_OF.items()
    }
    best = max(marks, key=lambda name: marks[name])
    if marks[best] < 2:
        return ""
    return "typescript" if best == "javascript" and _TYPED.search(text) else best


def _kind(token: Any) -> str:
    if token in Comment:
        return "comment"
    if token in String:
        return "string"
    if token in Number:
        return "number"
    if token in Keyword:
        return "keyword"
    named = (Name.Function, Name.Class, Name.Decorator, Name.Builtin, Name.Tag, Name.Attribute)
    return "name" if any(token in kind for kind in named) else ""


@lru_cache(maxsize=512)
def _parts(text: str) -> tuple[str, tuple[tuple[str, str], ...]]:
    """The language's own name, and the code as parts with what kind each is ('' for the rest).
    Nothing if the language cannot be told, or the parts would not be the code again."""
    if len(text) > MOST_CHARACTERS:
        return "", ()
    name = language(text)
    try:
        lexer = get_lexer_by_name(name, stripnl=False, ensurenl=False) if name else None
    except ClassNotFound:
        lexer = None
    if lexer is None:
        return "", ()
    parts: list[tuple[str, str]] = []
    for token, piece in lexer.get_tokens(text):
        kind = _kind(token)
        if parts and parts[-1][1] == kind:
            parts[-1] = (parts[-1][0] + piece, kind)
        else:
            parts.append((piece, kind))
    if "".join(piece for piece, _ in parts) != text:
        return "", ()
    return lexer.name, tuple(parts)


def coloured(blocks: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The blocks as they are sent: each code block with its language and its parts."""
    sent = []
    for block in blocks:
        if block["type"] == "code":
            name, parts = _parts(block["text"])
            block = {
                **block,
                "lang": name,
                "parts": [{"text": piece, "kind": kind} for piece, kind in parts],
            }
        sent.append(block)
    return sent
