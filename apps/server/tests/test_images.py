import io
import os
import time
from pathlib import Path
from typing import Any

import httpx
import pytest
from django.test import Client
from PIL import Image

from reader import icons, images, pages
from reader.models import Feed, Item
from reader.tasks import keep_pictures, remove_old

from .conftest import post

PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64


@pytest.fixture
def article(owner_client: Client, settings: Any, tmp_path: Path) -> Item:
    """An item with two images, in an install whose files go to a throwaway folder."""
    settings.DATA_DIR = tmp_path
    feed = Feed.objects.create(url="https://site.example/feed", title="A site")
    return Item.objects.create(
        feed=feed,
        guid="one",
        title="With pictures",
        published_at="2026-11-14T06:00:00Z",
        blocks=[
            {"type": "paragraph", "spans": [{"text": "Look."}]},
            {"type": "image", "src": "https://cdn.example/chart.png", "alt": "A chart"},
            {"type": "image", "src": "https://cdn.example/photo.jpg", "alt": ""},
        ],
    )


def serve(kind: str, content: bytes = PNG) -> Any:
    return lambda request: httpx.Response(200, content=content, headers={"Content-Type": kind})


def test_the_browser_is_given_munims_address_for_each_image(
    owner_client: Client, article: Item
) -> None:
    blocks = owner_client.get(f"/api/items/{article.pk}").json()["blocks"]
    assert [b["src"] for b in blocks if b["type"] == "image"] == [
        f"/api/items/{article.pk}/images/0",
        f"/api/items/{article.pk}/images/1",
    ]
    # The publisher's address is not sent to the browser at all.
    assert "cdn.example" not in str(blocks)


def test_an_image_is_fetched_once_and_then_served_from_disk(
    owner_client: Client, article: Item, web: Any
) -> None:
    asked = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        return httpx.Response(200, content=PNG, headers={"Content-Type": "image/png; charset=x"})

    web(handler)
    first = owner_client.get(f"/api/items/{article.pk}/images/0")
    assert (first.status_code, first["Content-Type"], first.content) == (200, "image/png", PNG)
    assert first["X-Content-Type-Options"] == "nosniff"
    assert "sandbox" in first["Content-Security-Policy"]
    assert first["Cache-Control"].startswith("private")

    again = owner_client.get(f"/api/items/{article.pk}/images/0")
    assert again.content == PNG
    assert asked == ["https://cdn.example/chart.png"]


@pytest.mark.parametrize(
    "kind", ["image/svg+xml", "text/html", "application/javascript", "application/octet-stream", ""]
)
def test_only_real_picture_types_are_served(
    owner_client: Client, article: Item, web: Any, kind: str
) -> None:
    web(serve(kind, b"<svg onload='steal()'></svg>"))
    response = owner_client.get(f"/api/items/{article.pk}/images/0")
    assert response.status_code == 404
    assert b"<svg" not in response.content


def test_an_image_that_cannot_be_fetched_is_not_found(
    owner_client: Client, article: Item, web: Any
) -> None:
    web(lambda request: httpx.Response(500))
    assert owner_client.get(f"/api/items/{article.pk}/images/0").status_code == 404
    web(serve("image/png", b"x" * 10_000_001))
    assert owner_client.get(f"/api/items/{article.pk}/images/0").status_code == 404
    # A failure is not remembered: it works once the publisher's server does.
    web(serve("image/png"))
    assert owner_client.get(f"/api/items/{article.pk}/images/0").status_code == 200


def test_only_an_items_own_images_can_be_asked_for(owner_client: Client, article: Item) -> None:
    assert owner_client.get(f"/api/items/{article.pk}/images/2").status_code == 404
    assert owner_client.get(f"/api/items/{article.pk}/images/-1").status_code == 404
    assert owner_client.get("/api/items/999999/images/0").status_code == 404


def test_an_image_on_a_private_network_is_not_fetched(
    owner_client: Client, article: Item, web: Any
) -> None:
    article.blocks = [{"type": "image", "src": "http://intranet.example/secret.png", "alt": ""}]
    article.save()
    web(serve("image/png"))
    assert owner_client.get(f"/api/items/{article.pk}/images/0").status_code == 404


def test_images_need_an_open_session(owner_client: Client, article: Item, web: Any) -> None:
    web(serve("image/png"))
    assert Client().get(f"/api/items/{article.pk}/images/0").status_code == 401
    post(owner_client, "lock")
    assert owner_client.get(f"/api/items/{article.pk}/images/0").status_code == 423


def test_saving_an_item_fetches_its_pictures_even_ones_never_shown(
    owner_client: Client, article: Item, web: Any, tmp_path: Path
) -> None:
    asked = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        # The second picture cannot be had: the first is kept all the same.
        ok = request.url.path.endswith("chart.png")
        return httpx.Response(
            200 if ok else 404, content=PNG, headers={"Content-Type": "image/png"}
        )

    web(handler)
    saved = owner_client.patch(f"/api/items/{article.pk}", {"saved": True}, "application/json")
    assert saved.status_code == 200
    # Nothing is fetched inside the request: the worker does it.
    assert asked == []
    keep_pictures(item_id=article.pk)
    assert asked == ["https://cdn.example/chart.png", "https://cdn.example/photo.jpg"]
    # It is on disk now, so showing it asks the publisher nothing more.
    assert owner_client.get(f"/api/items/{article.pk}/images/0").content == PNG
    assert len(asked) == 2
    # Run again, as after a crash, only what is missing is asked for; an item since removed
    # is no trouble.
    keep_pictures(item_id=article.pk)
    assert asked[2:] == ["https://cdn.example/photo.jpg"]
    keep_pictures(item_id=99999)


def test_pictures_no_item_has_any_more_are_swept_and_every_other_file_stays(
    owner_client: Client, article: Item, web: Any
) -> None:
    web(serve("image/png"))
    other = Item.objects.create(
        guid="two",
        title="Named for a digest",
        published_at="2026-11-14T06:00:00Z",
        preview="https://cdn.example/card.png",
    )
    assert owner_client.get(f"/api/items/{article.pk}/images/0").content == PNG
    assert owner_client.get(f"/api/items/{article.pk}/images/1").content == PNG
    assert owner_client.get(f"/api/items/{other.pk}/preview").content == PNG
    # Not pictures, though they are kept beside them: an icon, and a page held from a preview.
    icon = icons._place("https://site.example/")
    held = pages._held("https://site.example/page")
    images.put(icon, PNG)
    images.put(held, b"<html></html>")

    folder = images._place("x").parents[1]

    def files() -> set[Path]:
        return {place for place in folder.rglob("*") if place.is_file()}

    def aged() -> None:
        long_ago = time.time() - 2 * images.SPARED_SECONDS
        for place in files():
            os.utime(place, (long_ago, long_ago))

    everything = files()
    assert len(everything) == 8  # three pictures with their types, the icon, the page

    # However old the files are, what an item names stays.
    aged()
    assert images.sweep() == 0 and files() == everything

    # The article loses one picture and the other item goes: their files go, with their types.
    article.blocks = article.blocks[:2]
    article.save()
    other.delete()
    fresh = images._place("https://cdn.example/just-fetched.png")
    images.put(fresh, PNG)
    assert images.sweep() == 4
    chart = images._place("https://cdn.example/chart.png")
    assert files() == {chart, chart.with_suffix(".type"), icon, held, fresh}
    # One written within the day was spared: what it belongs to may be on its way. The daily
    # task sweeps, and drops the page that was held from a preview a day ago.
    aged()
    remove_old(timestamp=0)
    assert files() == {chart, chart.with_suffix(".type"), icon}
    # What is left is still served.
    assert owner_client.get(f"/api/items/{article.pk}/images/0").content == PNG


def drawn(kind: str, size: tuple[int, int], mode: str = "RGB", **more: Any) -> bytes:
    """A real picture with something in it, so that it does not shrink to nothing."""
    out = io.BytesIO()
    Image.effect_noise(size, 60).convert(mode).save(out, kind, **more)
    return out.getvalue()


def test_a_list_is_given_a_small_copy_made_once(
    owner_client: Client, article: Item, web: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    original = drawn("JPEG", (1280, 720))
    web(serve("image/jpeg", original))
    at = f"/api/items/{article.pk}/images/0"
    small = owner_client.get(f"{at}?size=small")
    assert small["Content-Type"] == "image/webp"
    assert small["X-Content-Type-Options"] == "nosniff"
    assert Image.open(io.BytesIO(small.content)).size == (960, 540)
    assert len(small.content) < len(original)
    # The article still has the picture as it was published.
    assert owner_client.get(at).content == original
    monkeypatch.setattr(images, "_narrowed", lambda content: pytest.fail("made again"))
    assert owner_client.get(f"{at}?size=small").content == small.content
    assert owner_client.get(f"{at}?size=huge").status_code == 422


def test_a_photo_on_its_side_is_turned_and_what_is_clear_stays_clear() -> None:
    exif = Image.Exif()
    exif[0x0112] = 6  # lies on its side
    turned = images._narrowed(drawn("JPEG", (1600, 1200), exif=exif))
    assert turned
    assert Image.open(io.BytesIO(turned)).size == (960, 1280)
    glass = Image.effect_noise((1200, 600), 60).convert("RGBA")
    glass.putalpha(90)
    out = io.BytesIO()
    glass.save(out, "PNG")
    clear = images._narrowed(out.getvalue())
    assert clear
    assert Image.open(io.BytesIO(clear)).mode == "RGBA"


@pytest.mark.parametrize(
    ("kind", "content"),
    [
        ("image/jpeg", drawn("JPEG", (640, 360))),
        ("image/png", PNG),
        (
            "image/gif",
            drawn(
                "GIF", (1000, 20), "L", save_all=True, append_images=[Image.new("L", (1000, 20))]
            ),
        ),
    ],
    ids=["small already", "broken", "moving"],
)
def test_a_picture_with_nothing_to_gain_is_given_as_it_is(
    owner_client: Client, article: Item, web: Any, kind: str, content: bytes
) -> None:
    web(serve(kind, content))
    for _ in range(2):
        got = owner_client.get(f"/api/items/{article.pk}/images/0?size=small")
        assert (got.status_code, got["Content-Type"], got.content) == (200, kind, content)


def test_a_picture_that_unfolds_to_something_enormous_is_not_opened(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 1000)
    assert images._narrowed(drawn("PNG", (1200, 600))) is None
