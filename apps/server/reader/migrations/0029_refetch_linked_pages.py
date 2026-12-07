from django.db import migrations


def forget(apps, schema_editor):  # type: ignore[no-untyped-def]
    """The articles kept for linked pages were cut where a sentence had code in it. They are
    only a copy of what the page says, so they are dropped, to be fetched and cleaned again
    when the post that links to each is next opened. Nothing of the owner's is touched."""
    apps.get_model("reader", "Link").objects.filter(blocks__isnull=False).update(blocks=None)


class Migration(migrations.Migration):
    dependencies = [
        ("reader", "0028_tags"),
    ]

    operations = [
        migrations.RunPython(forget, migrations.RunPython.noop),
    ]
