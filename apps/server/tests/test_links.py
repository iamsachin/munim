from datetime import timedelta
from typing import Any

import httpx
import pytest
from django.db import connection
from django.test import Client
from django.utils import timezone

from munim import data
from reader import ask, links
from reader.models import Ask, Item, Link
from reader.tasks import read_links

PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64


def linked(text: str, href: str | None) -> dict[str, Any]:
    return {"text": text, "href": href}


@pytest.fixture
def story(owner_client: Client) -> Item:
    """A story whose text and replies link to pages: two of them twice, and one not on the web."""
    blocks = [
        {
            "type": "paragraph",
            "spans": [linked("https://a.example/post", "https://a.example/post")],
        },
        {
            "type": "list",
            "ordered": False,
            "items": [[linked("see ", None), linked("this", "https://b.example/doc.pdf")]],
        },
        {"type": "paragraph", "spans": [linked("write to me", "mailto:someone@a.example")]},
    ]
    reply = {
        "who": "pfk",
        "at": timezone.now().isoformat(),
        "depth": 0,
        "blocks": [
            {
                "type": "paragraph",
                "spans": [
                    linked("again", "https://a.example/post"),
                    linked("gone", "https://c.example/gone"),
                ],
            }
        ],
    }
    return Item.objects.create(
        source="HN",
        guid="1",
        title="Show HN: an archive",
        blocks=blocks,
        comments=[reply],
        published_at=timezone.now(),
    )


@pytest.fixture
def asked(web: Any) -> list[str]:
    """Stands in for the web: a page with a title, a file that is not a page, a page that is
    gone, and a site with an icon."""
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        path = request.url.path
        if path == "/post":
            page = "<html><head><title>\n  A year of   feeds </title></head><body><title>no</title>"
            return httpx.Response(200, content=page.encode(), headers={"Content-Type": "text/html"})
        if path == "/doc.pdf":
            return httpx.Response(200, content=b"%PDF", headers={"Content-Type": "application/pdf"})
        if path == "/":
            page = '<link rel="icon" href="/icon.png">'
            return httpx.Response(200, content=page.encode(), headers={"Content-Type": "text/html"})
        if path == "/icon.png":
            return httpx.Response(200, content=PNG, headers={"Content-Type": "image/png"})
        return httpx.Response(404)

    web(handler)
    return seen


def test_a_page_is_called_by_its_title_or_by_what_it_would_be_shared_as() -> None:
    assert (
        links.title_in(b"<title> A  page\n title </title><title>second</title>") == "A page title"
    )
    assert (
        links.title_in(b'<meta property="og:title" content="Shared name"><p>x</p>') == "Shared name"
    )
    # Markup in a title is text by the time it is kept, and a long one is cut.
    assert links.title_in(b"<title>a &lt;b&gt; c</title>") == "a <b> c"
    assert len(links.title_in(b"<title>" + b"x" * 500 + b"</title>")) == 200
    assert links.title_in(b"<p>No title here</p>") == ""


def test_an_item_fetched_to_be_kept_on_a_phone_has_nothing_looked_up_for_it(
    owner_client: Client, story: Item
) -> None:
    def queued() -> int:
        with connection.cursor() as cursor:
            cursor.execute(
                "select count(*) from procrastinate_jobs where task_name like '%read_links'"
            )
            return int(cursor.fetchone()[0])

    # Kept for reading with no connection: its links are told, and nobody is asked about them.
    kept = owner_client.get(f"/api/items/{story.pk}?keeping=true").json()
    assert kept["links_pending"] is True and queued() == 0
    # Opened by the owner, they are looked up.
    owner_client.get(f"/api/items/{story.pk}")
    assert queued() == 1


def test_an_opened_item_lists_its_links_and_the_worker_looks_up_their_titles(
    owner_client: Client, story: Item, asked: list[str]
) -> None:
    address = f"/api/items/{story.pk}"
    opened = owner_client.get(address).json()
    # Each web address once, in the order met; not the one that is no web address.
    assert opened["links"] == [
        {"href": "https://a.example/post", "title": "", "icon": f"{address}/links/0/icon"},
        {"href": "https://b.example/doc.pdf", "title": "", "icon": f"{address}/links/1/icon"},
        {"href": "https://c.example/gone", "title": "", "icon": f"{address}/links/2/icon"},
    ]
    assert opened["links_pending"] is True
    # Opening an item fetches nothing: the worker does.
    assert asked == []

    read_links(item_id=story.pk)
    assert asked == [
        "https://a.example/post",
        "https://b.example/doc.pdf",
        "https://c.example/gone",
    ]
    opened = owner_client.get(address).json()
    # A file that is not a page, and a page that is gone, keep their address for a name.
    assert [link["title"] for link in opened["links"]] == ["A year of feeds", "", ""]
    assert opened["links_pending"] is False
    # Looked at once: not again on the next opening, nor by another run.
    read_links(item_id=story.pk)
    assert len(asked) == 3
    # One that could not be read is tried again a day later; one that could is not.
    Link.objects.update(read_at=timezone.now() - timedelta(days=2))
    assert owner_client.get(address).json()["links_pending"] is True
    read_links(item_id=story.pk)
    assert asked[3:] == ["https://b.example/doc.pdf", "https://c.example/gone"]
    # Deleting everything forgets them too: they say what was read.
    data.delete_all()
    assert Link.objects.count() == 0
    read_links(item_id=story.pk)


def test_a_long_thread_is_looked_up_a_few_links_at_a_time(
    owner_client: Client, story: Item, asked: list[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(links, "MOST_AT_ONCE", 2)
    read_links(item_id=story.pk)
    assert len(asked) == 2
    # The open item is still waiting, so it asks again, and the next run does the rest.
    assert owner_client.get(f"/api/items/{story.pk}").json()["links_pending"] is True
    read_links(item_id=story.pk)
    assert len(asked) == 3


def test_a_links_icon_is_its_sites_and_only_a_link_the_item_has_can_be_asked_for(
    owner_client: Client, story: Item, asked: list[str]
) -> None:
    address = f"/api/items/{story.pk}/links"
    got = owner_client.get(f"{address}/0/icon")
    assert (got.status_code, got["Content-Type"], got.content) == (200, "image/png", PNG)
    assert asked == ["https://a.example/", "https://a.example/icon.png"]
    assert owner_client.get(f"{address}/3/icon").status_code == 404
    assert owner_client.get("/api/items/99999/links/0/icon").status_code == 404
    assert len(asked) == 2


def test_links_need_an_open_session(client: Client, story: Item) -> None:
    client.post("/api/sign-out")
    assert client.get(f"/api/items/{story.pk}/links/0/icon").status_code == 401


ARTICLE = (
    "<html><head><title>Why feeds last</title></head><body><nav>Home</nav><article>"
    "<h1>Why feeds last</h1><img src='/lead.png' alt='A chart'>"
    + "".join(
        f"<p>Paragraph {n} of the article says something long enough to keep.</p>" for n in range(8)
    )
    + "<p>See <a href='https://d.example/more'>more</a>.</p></article></body></html>"
)


def post(guid: str, *hrefs: str, source: str = "HN", reply: str = "") -> Item:
    """A post whose own text is these links, and whose one reply has another."""
    said = {"who": "pfk", "at": timezone.now().isoformat(), "depth": 0}
    return Item.objects.create(
        source=source,
        guid=guid,
        title="A post",
        blocks=[{"type": "paragraph", "spans": [linked(href, href)]} for href in hrefs],
        comments=[{**said, "blocks": [{"type": "paragraph", "spans": [linked(reply, reply)]}]}]
        if reply
        else [],
        published_at=timezone.now(),
    )


def test_the_pages_a_hacker_news_post_links_to_are_kept_to_read_under_it(
    owner_client: Client, web: Any
) -> None:
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        page = ARTICLE if "article" in request.url.path else "<title>Thin</title><p>Sign in.</p>"
        return httpx.Response(200, content=page.encode(), headers={"Content-Type": "text/html"})

    web(handler)
    hrefs = [f"https://a.example/article{n}" for n in range(6)]
    story = post("1", "https://a.example/thin", *hrefs, reply="https://b.example/article")
    address = f"/api/items/{story.pk}"

    # Opening the post fetches nothing and has no page yet; the worker's look brings them.
    opened = owner_client.get(address).json()
    assert (opened["pages"], opened["links_pending"], seen) == ([], True, [])
    # It says how many pages are on their way: the five it will keep, not the sixth.
    assert opened["pages_pending"] == 5
    read_links(item_id=story.pk)
    opened = owner_client.get(address).json()
    assert (opened["links_pending"], opened["pages_pending"]) == (False, 0)
    # The first five links of the post's own text, and of those the ones with an article: not
    # the page that only asks for a sign-in, not the sixth article, not the one in a reply.
    assert [page["href"] for page in opened["pages"]] == hrefs[:4]
    assert Link.objects.get(url="https://a.example/thin").blocks == []
    assert Link.objects.get(url=hrefs[5]).blocks is None
    assert Link.objects.get(url="https://b.example/article").blocks is None
    # Each is fetched once, for its title and its article together.
    assert len(seen) == len(set(seen)) == 8
    first = opened["pages"][0]
    assert (first["title"], first["site"]) == ("Why feeds last", "a.example")
    # Its article, as a saved page's is cleaned: no navigation, and no picture.
    words = [block["spans"][0]["text"] for block in first["blocks"] if block["type"] == "paragraph"]
    assert words[0] == "Paragraph 0 of the article says something long enough to keep."
    assert not any(block["type"] == "image" for block in first["blocks"])
    assert "Home" not in str(first["blocks"])

    # A question about the post is given the pages too; one across many items is not.
    about = Ask(question="What does it say?", scope=Ask.Scope.ITEM, item=story)
    assert "Linked page: Why feeds last (https://a.example/article0)" in ask.prompt(about, [story])
    assert "Paragraph 7 of the article" in ask.prompt(about, [story])
    everything = Ask(question="What is new?", scope=Ask.Scope.EVERYTHING)
    assert "Linked page" not in ask.prompt(everything, [story])


def test_only_a_hacker_news_post_keeps_pages_and_a_link_known_by_its_title_is_read_again(
    owner_client: Client, web: Any
) -> None:
    seen: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        return httpx.Response(200, content=ARTICLE.encode(), headers={"Content-Type": "text/html"})

    web(handler)
    # A feed's article links to a page: its title is looked up, and nothing of it is kept.
    article = post("2", "https://a.example/article", source="RSS")
    read_links(item_id=article.pk)
    assert owner_client.get(f"/api/items/{article.pk}").json()["pages"] == []
    assert Link.objects.get().blocks is None

    # A Hacker News post links to the same page: it is read once more, for its article.
    story = post("3", "https://a.example/article")
    assert owner_client.get(f"/api/items/{story.pk}").json()["links_pending"] is True
    read_links(item_id=story.pk)
    opened = owner_client.get(f"/api/items/{story.pk}").json()
    assert (len(opened["pages"]), opened["links_pending"], len(seen)) == (1, False, 2)
