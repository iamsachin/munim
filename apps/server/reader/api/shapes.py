"""What several parts of the reader's API say alike: a refusal, a source's code, and the blocks a
text is made of."""

from typing import Annotated, Literal

from ninja import Field, Schema


class Error(Schema):
    detail: str


SourceCode = Literal["X", "HN", "YT", "RSS", "WEB", "NL"]


class Span(Schema):
    """A run of text with the same look."""

    text: str
    marks: list[Literal["bold", "italic", "code"]] = []
    # Where it links to, if it is a link.
    href: str | None = None
    # The unit of the item's own text it leads to, if it is a link to another place in the
    # same page (`blocks.within`). It then has no `href`.
    to: int | None = None


class Paragraph(Schema):
    type: Literal["paragraph"]
    spans: list[Span]


class Heading(Schema):
    type: Literal["heading"]
    level: Literal[2, 3]
    spans: list[Span]


class Quote(Schema):
    type: Literal["quote"]
    spans: list[Span]


class ListBlock(Schema):
    type: Literal["list"]
    ordered: bool
    items: list[list[Span]]


class Table(Schema):
    """A table of words and numbers. Each cell is a unit of the text, row by row."""

    type: Literal["table"]
    # Whether its first row is the columns' headings.
    head: bool
    # Every row has as many cells as the first. A cell may be empty.
    rows: list[list[list[Span]]]


class CodePart(Schema):
    text: str
    # What it is, for its colour: a keyword, a string, a comment, a number, a name (of a
    # function, a class, a tag), or nothing in particular.
    kind: Literal["keyword", "string", "comment", "number", "name", ""]


class Code(Schema):
    type: Literal["code"]
    text: str
    # The language it is written in, by its own name ("Python"), told from the code itself
    # when the item is sent (`reader/code.py`); empty if it cannot be told.
    lang: str = ""
    # The same text cut into its parts, in order, for colouring. Empty if the language is not
    # known: then the text is drawn as it is.
    parts: list[CodePart] = []


class Image(Schema):
    type: Literal["image"]
    src: str
    alt: str


class Video(Schema):
    """A video that can be played where it is, in its source's own player. Until the owner
    plays it only the still is shown, and that comes through Munim like any picture."""

    type: Literal["video"]
    # The still, and what the video is called.
    src: str
    alt: str
    # The video's id at YouTube. The app builds the player's address from it, so it is checked.
    video: str = Field(pattern=r"^[A-Za-z0-9_-]{4,32}$")


Block = Annotated[
    Paragraph | Heading | Quote | ListBlock | Table | Code | Image | Video,
    Field(discriminator="type"),
]


class Comment(Schema):
    who: str
    # A secondary line such as its age: "3h".
    meta: str
    # Nesting level, 0 for a top-level reply.
    depth: int
    blocks: list[Block]
    # Whether the owner folded it. The browser then hides it and the replies under it.
    folded: bool


DigestKind = Literal["daily", "weekly"]
