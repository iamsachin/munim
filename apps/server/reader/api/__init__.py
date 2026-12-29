"""The reader's API, a file for each part of it. Books and Discover are beside this folder."""

from ninja import Router

from reader.api import (
    asks,
    digests,
    facts,
    feeds,
    highlights,
    images,
    items,
    mutes,
    notifications,
    overview,
    sources,
    tags,
    watches,
    worth,
)

router = Router()
for part in (
    feeds,
    items,
    images,
    highlights,
    tags,
    sources,
    asks,
    worth,
    facts,
    digests,
    watches,
    mutes,
    notifications,
    overview,
):
    router.add_router("", part.router)
