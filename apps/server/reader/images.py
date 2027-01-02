"""Images in articles, fetched by the server and kept on disk.

The browser never asks the publisher for an image: it asks Munim, and Munim asks the publisher.
So the publisher sees the server, not the owner's address or browser. An image is fetched the
first time it is wanted and then served from disk.
"""

import hashlib
import io
import os
import time
import uuid
from pathlib import Path

from django.conf import settings
from PIL import Image, ImageOps

from reader import feeds
from reader.models import Item

MAX_IMAGE_BYTES = 10_000_000
# The most that is fetched for one item when its pictures are kept in advance. The rest are
# fetched if they are ever looked at.
MAX_KEPT_BYTES = 50_000_000

# Pictures only. SVG is left out on purpose: it can carry script, which would run on Munim's
# own address if the image were ever opened by itself.
ALLOWED_TYPES = frozenset(["image/jpeg", "image/png", "image/gif", "image/webp", "image/avif"])


class ImageProblem(Exception):
    """Why an image could not be shown."""


def source_of(item: Item, index: int) -> str:
    """The address of the item's nth picture: an image, or the still shown before a video is
    played. Only pictures an item really has can be asked for."""
    sources = [block["src"] for block in item.blocks if block["type"] in ("image", "video")]
    if not 0 <= index < len(sources):
        raise ImageProblem("There is no such image.")
    return str(sources[index])


def name_of(url: str) -> str:
    """The file an address is kept in: its hash, in a folder named by the hash's start."""
    name = hashlib.sha256(url.encode()).hexdigest()
    return f"{name[:2]}/{name}"


def _place(url: str) -> Path:
    return Path(settings.DATA_DIR) / "images" / name_of(url)


def put(path: Path, data: bytes) -> None:
    """Writes a file under another name and moves it into place, so a half-written file is
    never served. The other name is its own, so two requests for one file cannot move each
    other's."""
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_name(f"{path.name}.{uuid.uuid4().hex}.part")
    part.write_bytes(data)
    os.replace(part, path)


def fetch(url: str) -> tuple[bytes, str]:
    """The image's bytes and type, from disk if it was fetched before."""
    place = _place(url)
    kind_file = place.with_suffix(".type")
    if place.exists() and kind_file.exists():
        return place.read_bytes(), kind_file.read_text()

    try:
        got = feeds.download(url, limit=MAX_IMAGE_BYTES, what="image")
    except feeds.FeedProblem as problem:
        raise ImageProblem(str(problem)) from None
    if got is None or got.content_type not in ALLOWED_TYPES:
        raise ImageProblem("That is not a picture Munim can show.")

    put(place, got.content)
    put(kind_file, got.content_type.encode())
    return got.content, got.content_type


# As wide as any list or tile shows a picture, on a screen with two or three dots to a point.
SMALL_WIDTH = 960


def small(url: str) -> tuple[bytes, str]:
    """The image for a list or a tile: a narrower copy, made the first time it is wanted and kept
    beside the original. The image itself if it is small already, moves, or cannot be read."""
    place = _place(url).with_suffix(".small")
    if not place.exists():
        content, _ = fetch(url)
        # An empty file says that there is nothing to gain, so that it is not tried each time.
        put(place, _narrowed(content) or b"")
    return (kept, "image/webp") if (kept := place.read_bytes()) else fetch(url)


def _narrowed(content: bytes) -> bytes | None:
    try:
        with Image.open(io.BytesIO(content)) as found:
            if found.width <= SMALL_WIDTH or getattr(found, "is_animated", False):
                return None
            profile = found.info.get("icc_profile")
            # Turned first: a photo may lie on its side and say so.
            turned = ImageOps.exif_transpose(found)
            turned = turned.convert("RGBA" if turned.has_transparency_data else "RGB")
            turned.thumbnail((SMALL_WIDTH, turned.height), Image.Resampling.LANCZOS)
            out = io.BytesIO()
            turned.save(out, "WEBP", quality=85, icc_profile=profile)
    # A publisher's file can be broken in any way, or be made to unfold to an enormous picture.
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
        return None
    return out.getvalue() if out.tell() < len(content) else None


def keep(item: Item) -> None:
    """Fetches every picture of an item that is not on disk yet, so that it stays even if its
    publisher takes it down. One that cannot be fetched is left: it is tried again if it is
    ever looked at. It stops at `MAX_KEPT_BYTES`: an email is from whoever chose to send it,
    and must not be able to fill the disk."""
    kept = 0
    for block in item.blocks:
        if block["type"] in ("image", "video"):
            try:
                kept += len(fetch(str(block["src"]))[0])
            except ImageProblem:
                pass
            if kept > MAX_KEPT_BYTES:
                break


# A picture this new is left by the sweep: what it belongs to may still be on its way.
SPARED_SECONDS = 24 * 60 * 60


def sweep() -> int:
    """Removes the pictures on disk that no item has any more, and says how many files went:
    those of items that were removed (for their age, with their feed, by the owner) and of
    pages that were previewed and not kept. Until 2026-12-08 they stayed for ever.

    A picture is spared if any item names it, as one of its own or as the one its page
    publishes for previews, however old the item. Icons and held previews are in folders of
    their own and are not looked at.
    """
    named: set[str] = set()
    rows = Item.objects.values_list("blocks", "preview").iterator(chunk_size=500)
    for found, preview in rows:
        # The same pictures `source_of` serves.
        named.update(str(b["src"]) for b in found if b["type"] in ("image", "video"))
        if preview:
            named.add(preview)
    kept = {name_of(src).split("/")[1] for src in named}
    before = time.time() - SPARED_SECONDS
    gone = 0
    # A picture's folder is the first two letters of its hash; nothing else is two letters.
    for place in (Path(settings.DATA_DIR) / "images").glob("[0-9a-f][0-9a-f]/*"):
        # Its type and its small copy are kept beside it under the same name.
        if place.name.split(".")[0] not in kept and place.stat().st_mtime < before:
            place.unlink(missing_ok=True)
            gone += 1
    return gone
