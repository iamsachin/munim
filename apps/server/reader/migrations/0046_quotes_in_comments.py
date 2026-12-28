"""Quotations in the Hacker News comments Munim already has are made quotations, as those that
arrive from now on are (`hackernews._quoted`). An item with highlights, a fact check or a judgement
keeps its comments as they are: each of those is placed by its characters."""

from typing import Any

from django.db import migrations


def _quoted(block: dict[str, Any]) -> dict[str, Any]:
    spans = block.get("spans")
    if block.get("type") != "paragraph" or not spans or not spans[0]["text"].startswith(">"):
        return block
    words = spans[0]["text"].lstrip("> ")
    kept = [{**spans[0], "text": words}, *spans[1:]] if words else spans[1:]
    return {"type": "quote", "spans": kept} if kept else block


def quote(apps: Any, _editor: Any) -> None:
    Item = apps.get_model("reader", "Item")
    items = Item.objects.filter(source="HN", highlights=None, checks=None, worth=None)
    for item in items.only("comments").iterator(chunk_size=50):
        comments = [
            {**reply, "blocks": [_quoted(block) for block in reply.get("blocks", [])]}
            for reply in item.comments
        ]
        if comments != item.comments:
            Item.objects.filter(pk=item.pk).update(comments=comments)


class Migration(migrations.Migration):
    dependencies = [("reader", "0045_listened_sessions")]

    operations = [migrations.RunPython(quote, migrations.RunPython.noop)]
