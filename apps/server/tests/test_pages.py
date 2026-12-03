from typing import Any

import httpx
from django.test import Client
from django.utils import timezone

from reader.models import Item
from tests.conftest import post

PAGE = b"""<html><head><title>Keeping a paper notebook - Low Tech Notes</title>
<meta property="og:title" content="Keeping a paper notebook">
<meta property="og:site_name" content="Low Tech Notes">
<meta name="author" content="Jo Writer">
<meta property="article:published_time" content="2026-05-01T10:00:00Z"></head><body>
<nav><a href="/">Home</a> <a href="/about">About us and our sponsors</a></nav>
<article><h1>Keeping a paper notebook</h1>
<p>For a year I have kept every note on paper, and it has changed <b>how much</b> I write
down, as <a href="/why">I said before</a> when the experiment began last spring.</p>
<h2>What stayed</h2>
<p>The habit of dating each page stayed with me long after the novelty of the notebook itself
had gone, and so did the index at the back.</p>
<ul><li>One pen, always the same</li><li>One page for each day</li></ul>
<pre><code>index:
  may: 12</code></pre>
<figure><img src="/desk.jpg" alt="The desk" width="600" height="400"></figure>
<img src="https://track.example/open.gif" width="1" height="1">
<p>None of this needs a battery, which is most of why it has lasted as long as it has for me.</p>
</article><footer>Copyright Low Tech Notes. <a href="/privacy">Privacy policy</a></footer>
</body></html>"""


def page(content: bytes = PAGE, kind: str = "text/html; charset=utf-8") -> Any:
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(str(request.url))
        return httpx.Response(200, content=content, headers={"Content-Type": kind})

    handler.asked = asked  # type: ignore[attr-defined]
    return handler


def test_a_saved_page_is_cleaned_and_lands_in_read_later(owner_client: Client, web: Any) -> None:
    web(page())
    saved = post(owner_client, "pages", {"url": " https://lowtech.example/notebook#top "})
    assert saved.status_code == 201
    row = saved.json()
    assert (row["source"], row["title"]) == ("WEB", "Keeping a paper notebook")
    assert (row["origin"], row["sub"]) == ("Low Tech Notes", "Jo Writer")
    assert row["published_at"].startswith("2026-05-01")
    assert row["later_at"] and row["saved_at"] is None
    assert row["icon"] == f"/api/items/{row['id']}/icon"
    assert [r["id"] for r in owner_client.get("/api/items?show=later").json()] == [row["id"]]

    opened = owner_client.get(f"/api/items/{row['id']}").json()
    assert opened["url"] == "https://lowtech.example/notebook"
    # The article only: no navigation, no footer, and its own heading is not said twice.
    assert [b["type"] for b in opened["blocks"]] == [
        "paragraph",
        "heading",
        "paragraph",
        "list",
        "code",
        "image",
        "paragraph",
    ]
    link = opened["blocks"][0]["spans"][3]
    assert (link["text"], link["href"]) == ("I said before", "https://lowtech.example/why")
    assert opened["blocks"][4]["text"] == "index:\n  may: 12"
    words = Item.objects.get().body
    assert "sponsors" not in words and "Privacy" not in words


def test_a_page_already_saved_is_not_fetched_again(owner_client: Client, web: Any) -> None:
    served = page()
    web(served)
    first = post(owner_client, "pages", {"url": "https://lowtech.example/notebook"}).json()
    owner_client.patch(
        f"/api/items/{first['id']}", {"later": False}, content_type="application/json"
    )
    again = post(owner_client, "pages", {"url": "https://lowtech.example/notebook#what-stayed"})
    assert again.status_code == 201
    assert (again.json()["id"], bool(again.json()["later_at"])) == (first["id"], True)
    assert len(served.asked) == 1 and Item.objects.count() == 1


def test_a_page_that_cannot_be_read_is_not_kept(owner_client: Client, web: Any) -> None:
    web(page(b"%PDF-1.7", "application/pdf"))
    refused = post(owner_client, "pages", {"url": "https://lowtech.example/paper.pdf"})
    assert (refused.status_code, refused.json()["detail"]) == (
        422,
        "That address is not a web page.",
    )

    web(page(b"<html><body><div id='app'></div><script>start()</script></body></html>"))
    refused = post(owner_client, "pages", {"url": "https://lowtech.example/app"})
    assert refused.status_code == 422 and "found no text" in refused.json()["detail"]

    refused = post(owner_client, "pages", {"url": "http://intranet.example/wiki"})
    assert refused.status_code == 422
    assert post(owner_client, "pages", {"url": "ftp://lowtech.example/x"}).status_code == 422
    assert Item.objects.count() == 0


def test_only_a_saved_page_has_an_icon_of_its_own(owner_client: Client, web: Any) -> None:
    web(page())
    story = Item.objects.create(source="HN", guid="1", title="A story", published_at=timezone.now())
    assert owner_client.get(f"/api/items/{story.pk}/icon").status_code == 404


def test_a_saved_page_can_be_removed_and_nothing_else_can(owner_client: Client, web: Any) -> None:
    web(page())
    saved = post(owner_client, "pages", {"url": "https://lowtech.example/notebook"}).json()
    story = Item.objects.create(source="HN", guid="1", title="A story", published_at=timezone.now())

    assert owner_client.delete(f"/api/items/{story.pk}").status_code == 404
    assert owner_client.delete(f"/api/items/{saved['id']}").status_code == 204
    assert list(Item.objects.all()) == [story]
    # Gone for good: saving it again fetches it again.
    assert (
        post(owner_client, "pages", {"url": "https://lowtech.example/notebook"}).status_code == 201
    )
