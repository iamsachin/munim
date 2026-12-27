"""What becomes of highlights once they are made (owner's request, mocked and approved
2026-12-25): three a day come back on Today, and any of them can be taken away as Markdown."""

from collections.abc import Iterable
from datetime import timedelta
from itertools import groupby

from django.db.models import F, QuerySet
from django.utils import timezone

from reader import books
from reader.digest import zone
from reader.models import Digest, Highlight

A_DAY = 3


def todays(*, books: bool) -> list[int]:
    """The three to show today: the same three all day, on every device, those not shown for
    longest first. One removed since, or not yet there, has the next take its place. An app that
    does not know books (`books` false) gets others in the place of those in books."""
    today = timezone.now().astimezone(zone()).date()
    # A drawing and a note by itself have no words of a text to bring back.
    wordless = (Highlight.Kind.PICTURE, Highlight.Kind.NOTE)
    able = Highlight.objects.exclude(kind__in=wordless)
    shown = Highlight.objects.filter(seen_on=today).order_by("pk")
    taken = shown.count()
    if not books:
        able, shown = able.filter(book=None), shown.filter(book=None)
    ids = list(shown.values_list("pk", flat=True)[:A_DAY])
    rest = able.exclude(pk__in=ids).order_by(F("seen_on").asc(nulls_first=True), "created_at", "pk")
    more = list(rest.values_list("pk", flat=True)[: A_DAY - len(ids)])
    # Only the day's three are noted as shown: what stands in for one in a book would otherwise
    # take its place in the apps that do show it.
    Highlight.objects.filter(pk__in=more[: max(0, A_DAY - taken)]).update(seen_on=today)
    return sorted(ids + more)


def _one_line(text: str) -> str:
    return " ".join(text.split())


def title_of(highlight: Highlight) -> str:
    """The name of what a highlight is from: its item's title, the question, or the digest's day."""
    if highlight.item:
        return highlight.item.title
    if highlight.book:
        return highlight.book.title
    if highlight.ask:
        return highlight.ask.question
    if highlight.digest is None:
        return ""
    day = highlight.digest.day
    if highlight.digest.kind == Digest.Kind.DAILY:
        return f"Digest, {day:%A} {day.day} {day:%B}"
    day -= timedelta(days=6)
    return f"Digest, week of {day.day} {day:%B}"


def _head(highlight: Highlight) -> list[str]:
    """What a highlight is from: its name, whose it is, and the way back to it."""
    item = highlight.item
    if highlight.book:
        return [f"# {_one_line(highlight.book.title)}", _one_line(highlight.book.author)]
    if item is None:
        # The words are the model's, and say so wherever they are taken.
        what = "An answer" if highlight.ask else "A digest"
        return [f"# {_one_line(title_of(highlight))}", f"{what} written by AI"]
    origin = item.feed.title if item.feed else item.origin
    return [f"# {_one_line(item.title)}", *(line for line in (_one_line(origin), item.url) if line)]


def markdown(highlights: QuerySet[Highlight]) -> str:
    """The highlights as one Markdown file, grouped by what each is from: those with the newest
    highlight first, and in each the order they were made in."""

    def source(highlight: Highlight) -> tuple[int, ...]:
        of = (highlight.item_id, highlight.ask_id, highlight.digest_id, highlight.book_id)
        return tuple(one or 0 for one in of)

    rows = list(highlights.prefetch_related("tags"))
    newest: dict[tuple[int, ...], int] = {}
    for place, row in enumerate(rows):
        newest.setdefault(source(row), place)
    # A book's are in the order of its pages; at anything else `at` is nothing.
    rows.sort(key=lambda row: (newest[source(row)], row.at or 0, row.created_at, row.pk))
    parts: list[str] = []
    for _, group in groupby(rows, source):
        own = list(group)
        # Two spaces end a line without ending its paragraph.
        parts.append("  \n".join(_head(own[0])).replace("  \n", "\n\n", 1))
        parts += (part for row in own for part in _marked(row))
    return "\n\n".join(parts) + "\n" if parts else ""


def _marked(highlight: Highlight) -> Iterable[str]:
    if highlight.kind == Highlight.Kind.PICTURE:
        yield "*Drawn on a picture*"
    elif highlight.kind != Highlight.Kind.NOTE:
        yield "\n".join(f"> {line}".rstrip() for line in highlight.quote.splitlines())
    if highlight.at is not None:
        yield f"Page {books.page(highlight.at)}"
    if highlight.note:
        yield highlight.note
    elif highlight.ink:
        yield "*A handwritten note*"
    names = sorted(tag.name for tag in highlight.tags.all())
    if names:
        # A tag in a Markdown app is one word.
        yield " ".join("#" + name.replace(" ", "-") for name in names)
