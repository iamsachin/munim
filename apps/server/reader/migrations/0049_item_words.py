from django.db import migrations, models


def count(apps, schema_editor):  # type: ignore[no-untyped-def]
    """The items an install already holds get theirs, as `Item.save()` works them out."""
    Item = apps.get_model("reader", "Item")
    for item in Item.objects.only("body", "said", "blocks").iterator(chunk_size=200):
        Item.objects.filter(pk=item.pk).update(
            words=len(item.body.split()) + len(item.said.split()),
            pictured=any(
                block["type"] in ("image", "video") and bool(block.get("src"))
                for block in item.blocks
            ),
        )


class Migration(migrations.Migration):
    dependencies = [
        ("reader", "0048_discover"),
    ]

    operations = [
        migrations.AddField(
            model_name="item",
            name="words",
            field=models.PositiveIntegerField(default=0, editable=False),
        ),
        migrations.AddField(
            model_name="item",
            name="pictured",
            field=models.BooleanField(default=False, editable=False),
        ),
        migrations.RunPython(count, migrations.RunPython.noop),
    ]
