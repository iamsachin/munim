"""Pictures and icons, always asked of this server and never of the site they are from."""

from typing import Literal
from urllib.parse import urlsplit

from django.http import HttpRequest, HttpResponse
from django.shortcuts import get_object_or_404
from ninja import Router

from account.auth import Open
from reader import icons, images, links, pages
from reader.models import Feed, Item, Source

router = Router(tags=["reader"], auth=Open())


@router.get("/items/{item_id}/images/{index}", include_in_schema=False)
def get_image(
    request: HttpRequest, item_id: int, index: int, size: Literal["small"] | None = None
) -> HttpResponse:
    """One of an item's images, fetched through this server and kept on disk."""
    item = get_object_or_404(Item, pk=item_id)
    try:
        return _image(images.source_of(item, index), size)
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


@router.get("/items/{item_id}/preview", include_in_schema=False)
def get_preview(
    request: HttpRequest, item_id: int, size: Literal["small"] | None = None
) -> HttpResponse:
    """The picture an item's page publishes for link previews, fetched through this server and
    kept on disk like any picture. Only one that was found for the item can be asked for."""
    item = get_object_or_404(Item, pk=item_id)
    try:
        if not item.preview:
            raise images.ImageProblem("There is no such image.")
        return _image(item.preview, size)
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


def _image(url: str, size: Literal["small"] | None = None) -> HttpResponse:
    content, kind = images.small(url) if size else images.fetch(url)
    response = HttpResponse(content, content_type=kind)
    # It will not change, so the browser may keep it; but only this browser, not a shared cache.
    response["Cache-Control"] = "private, max-age=31536000, immutable"
    # Belt and braces: served only as the picture it claims to be, and inert if opened directly.
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "default-src 'none'; sandbox"
    return response


def _icon(site: str) -> HttpResponse:
    """A site's icon, fetched through this server and kept on disk."""
    try:
        content, kind = icons.fetch(site)
    except images.ImageProblem as problem:
        response = HttpResponse(str(problem), status=404, content_type="text/plain")
        # The browser need not ask again for every row: the server looks again after a day.
        response["Cache-Control"] = "private, max-age=86400"
        return response
    response = HttpResponse(content, content_type=kind)
    # A site may change its icon, so the browser keeps it for a week, not for ever.
    response["Cache-Control"] = "private, max-age=604800"
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "default-src 'none'; sandbox"
    return response


@router.get("/sources/{source}/icon", include_in_schema=False)
def source_icon(request: HttpRequest, source: Literal["HN", "YT"]) -> HttpResponse:
    return _icon(icons.SITES[source])


@router.get("/items/{item_id}/icon", include_in_schema=False)
def page_icon(request: HttpRequest, item_id: int) -> HttpResponse:
    """The icon of a saved page's site."""
    item = get_object_or_404(Item, pk=item_id, source=Source.WEB)
    site = urlsplit(item.url)
    return _icon(f"{site.scheme}://{site.netloc}/")


@router.get("/pages/icon", include_in_schema=False)
def preview_icon(request: HttpRequest, url: str) -> HttpResponse:
    """The icon of a previewed page's site. Only of a page that is held from a preview, or
    kept under a post that links to it, so this is not a way to have the server ask any site
    for anything."""
    if not (pages.held(url) or links.kept_of([url])):
        return HttpResponse(icons.NONE, status=404, content_type="text/plain")
    return _icon(links.site_of(url))


@router.get("/pages/images/{index}", include_in_schema=False)
def preview_image(request: HttpRequest, index: int, url: str) -> HttpResponse:
    """One of a previewed page's pictures, fetched through this server and kept on disk. Only
    a picture of a page that is held from a preview can be asked for."""
    found = pages.pictures(url)
    try:
        if not 0 <= index < len(found):
            raise images.ImageProblem("There is no such image.")
        return _image(found[index])
    except images.ImageProblem as problem:
        return HttpResponse(str(problem), status=404, content_type="text/plain")


@router.get("/items/{item_id}/links/{index}/icon", include_in_schema=False)
def link_icon(request: HttpRequest, item_id: int, index: int) -> HttpResponse:
    """The icon of the site one of the item's links is on. Only a link the item really has can
    be asked for, so this cannot be made to fetch from anywhere."""
    hrefs = links.hrefs_of(get_object_or_404(Item, pk=item_id))
    if not 0 <= index < len(hrefs):
        return HttpResponse(icons.NONE, status=404, content_type="text/plain")
    return _icon(links.site_of(hrefs[index]))


@router.get("/feeds/{feed_id}/icon", include_in_schema=False)
def feed_icon(request: HttpRequest, feed_id: int) -> HttpResponse:
    feed = get_object_or_404(Feed, pk=feed_id)
    return _icon(feed.site_url or feed.url)
