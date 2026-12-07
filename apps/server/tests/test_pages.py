import os
import time
from typing import Any, cast

import httpx
from django.db import connection
from django.test import Client
from django.utils import timezone

from reader import blocks, links, pages
from reader.models import Activity, Item, Link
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


PNG = b"\x89PNG\r\n\x1a\n picture"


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


def test_a_page_can_be_kept_among_the_saved_instead(owner_client: Client, web: Any) -> None:
    """A link in an item is kept either way: for later, or saved."""
    served = page()
    web(served)
    saved = post(owner_client, "pages", {"url": "lowtech.example/notebook", "to": "saved"})
    assert saved.status_code == 201
    row = saved.json()
    assert row["saved_at"] and row["later_at"] is None
    assert [r["id"] for r in owner_client.get("/api/items?show=saved").json()] == [row["id"]]
    # What is saved is kept whole: its pictures are queued for the worker.
    with connection.cursor() as cursor:
        cursor.execute("select task_name from procrastinate_jobs")
        assert ("reader.tasks.keep_pictures",) in cursor.fetchall()

    # The same page for later too: still one item, fetched once, now on both lists.
    later = post(owner_client, "pages", {"url": "https://lowtech.example/notebook"}).json()
    assert later["id"] == row["id"] and later["saved_at"] and later["later_at"]
    assert len(served.asked) == 1
    assert post(owner_client, "pages", {"url": "a.example", "to": "shelf"}).status_code == 422


def test_a_page_is_previewed_without_being_kept_and_kept_without_being_fetched_again(
    owner_client: Client, web: Any
) -> None:
    served = page()
    web(served)
    shown = post(owner_client, "pages/preview", {"url": "lowtech.example/notebook#top"})
    assert shown.status_code == 200
    seen = shown.json()["page"]
    assert (seen["href"], seen["title"]) == (
        "https://lowtech.example/notebook",
        "Keeping a paper notebook",
    )
    assert (seen["site"], shown.json()["minutes"]) == ("Low Tech Notes", 1)
    assert shown.json()["words"] > 60
    # The article as a saved page has it. Its picture is asked of Munim, never of its site.
    kinds = [b["type"] for b in seen["blocks"]]
    assert kinds == ["paragraph", "heading", "paragraph", "list", "code", "image", "paragraph"]
    assert seen["blocks"][5]["src"] == (
        "/api/pages/images/0?url=https%3A%2F%2Flowtech.example%2Fnotebook"
    )
    assert Item.objects.count() == 0
    assert [(line.what, line.found) for line in Activity.objects.all()] == [
        ("Preview of https://lowtech.example/notebook", 0)
    ]

    # Looked at again, and then kept: its site is asked once in all.
    post(owner_client, "pages/preview", {"url": "https://lowtech.example/notebook"})
    kept = post(owner_client, "pages", {"url": "https://lowtech.example/notebook"})
    assert kept.status_code == 201 and len(served.asked) == 1
    opened = owner_client.get(f"/api/items/{kept.json()['id']}").json()
    assert "image" in [b["type"] for b in opened["blocks"]]

    # A page that is kept is previewed from what is kept, with the icon it has as an item.
    again = post(owner_client, "pages/preview", {"url": "https://lowtech.example/notebook"})
    assert again.json()["icon"] == f"/api/items/{kept.json()['id']}/icon"
    assert len(served.asked) == 1 and Activity.objects.count() == 2


def test_a_preview_says_why_a_page_cannot_be_shown(owner_client: Client, web: Any) -> None:
    web(page(b"<html><body><div id='app'></div><script>start()</script></body></html>"))
    refused = post(owner_client, "pages/preview", {"url": "https://lowtech.example/app"})
    assert refused.status_code == 422 and "too little text" in refused.json()["detail"]
    assert (
        post(owner_client, "pages/preview", {"url": "http://intranet.example/"}).status_code == 422
    )


def test_a_previewed_page_is_held_for_a_day_and_only_it_has_an_icon(
    owner_client: Client, web: Any
) -> None:
    def site(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/favicon.ico":
            return httpx.Response(200, content=b"icon", headers={"Content-Type": "image/x-icon"})
        if request.url.path == "/desk.jpg":
            return httpx.Response(200, content=PNG, headers={"Content-Type": "image/png"})
        return httpx.Response(200, content=PAGE, headers={"Content-Type": "text/html"})

    web(site)
    url = "https://lowtech.example/notebook"
    # Not a way to have the server ask any site for its icon, or for anything else.
    assert owner_client.get("/api/pages/icon", {"url": url}).status_code == 404
    assert owner_client.get("/api/pages/images/0", {"url": url}).status_code == 404
    seen = post(owner_client, "pages/preview", {"url": url}).json()
    assert owner_client.get(seen["icon"]).content == b"icon"
    # Its one picture is served through Munim; there is no second.
    picture = owner_client.get(seen["page"]["blocks"][5]["src"])
    assert (picture.status_code, picture.content) == (200, PNG)
    assert owner_client.get("/api/pages/images/1", {"url": url}).status_code == 404

    assert pages.held(url)
    pages.forget()
    assert pages.held(url)
    a_day_ago = time.time() - pages.HELD_SECONDS
    os.utime(pages._held(url), (a_day_ago, a_day_ago))
    assert not pages.held(url)
    pages.forget()
    assert not pages._held(url).exists()
    # Its pictures go with it.
    assert owner_client.get("/api/pages/images/0", {"url": url}).status_code == 404


def test_a_page_that_cannot_be_read_is_not_kept(owner_client: Client, web: Any) -> None:
    web(page(b"%PDF-1.7", "application/pdf"))
    refused = post(owner_client, "pages", {"url": "https://lowtech.example/paper.pdf"})
    assert (refused.status_code, refused.json()["detail"]) == (
        422,
        "That address is not a web page.",
    )

    web(page(b"<html><body><div id='app'></div><script>start()</script></body></html>"))
    refused = post(owner_client, "pages", {"url": "https://lowtech.example/app"})
    assert refused.status_code == 422 and "too little text" in refused.json()["detail"]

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


SHELL = b"""<html><head><title>App</title></head><body><div id="root"></div>
<noscript><p>We have detected that JavaScript is disabled in this browser. Please enable
JavaScript or switch to a supported browser to continue using this site. You can see a list of
supported browsers in our Help Center, which is linked from every page of the site.</p></noscript>
<footer><p>By continuing, you agree to our Terms of Service and Privacy Policy.</p></footer>
<script src="/app.js"></script></body></html>"""


def test_a_page_that_only_says_to_switch_javascript_on_is_not_kept(
    owner_client: Client, web: Any
) -> None:
    web(page(SHELL))
    refused = post(owner_client, "pages", {"url": "https://app.example/home"})
    assert refused.status_code == 422 and "too little text" in refused.json()["detail"]
    assert Item.objects.count() == 0


def test_a_page_with_no_stated_date_is_dated_when_it_was_saved(
    owner_client: Client, web: Any
) -> None:
    undated = PAGE.replace(
        b'<meta property="article:published_time" content="2026-05-01T10:00:00Z">', b""
    ).replace(
        b"</article>", b"<p>Copyright 2019 Low Tech Notes, written in July 2019.</p></article>"
    )
    web(page(undated))
    # The address is given without its scheme, as people type them.
    saved = post(owner_client, "pages", {"url": "lowtech.example/notebook"})
    assert saved.status_code == 201
    # Not the first of January 2019, guessed from the copyright line.
    assert saved.json()["published_at"][:10] == timezone.now().date().isoformat()
    assert Item.objects.get().url == "https://lowtech.example/notebook"


POST = b"""<html><head><title>Ada Example (@ada) on Chirp</title>
<meta property="og:image" content="https://chirp.example/media/abc?format=webp&amp;name=large">
</head><body><main><article>
<a href="/ada"><div class="x-avatar"><img src="/faces/ada_normal.jpg" alt="@ada"></div></a>
<div class="text-lead whitespace-pre-wrap" lang="en"><span>I spent two days reading what people keep
in notebooks, and what they do with it later.

My observations:

1. Most people never read their notes again, however carefully they were written.
One line under it, kept on its own line.

2. The ones who do read them again keep far fewer, and
<a href="https://example.com/fewer">write them by hand</a>.

They say it is because writing is slow.

3. Nobody kept an index.</span></div>
<div class="carousel"><img src="/media/abc?format=jpg&amp;name=large" alt="Image"></div>
</article></main></body></html>"""


def test_text_that_keeps_its_line_breaks_becomes_paragraphs() -> None:
    def cleaned(page: bytes) -> list[Any]:
        return cast(list[Any], pages.clean(page, "https://chirp.example/ada/status/1")["blocks"])

    found = cleaned(POST)
    # The writer's portrait is left out, and the post's own photo, which the page shows and
    # publishes for previews, leads in its place.
    assert found[0] == {
        "type": "image",
        "src": "https://chirp.example/media/abc?format=webp&name=large",
        "alt": "",
    }
    assert [block["type"] for block in found[1:]] == ["paragraph", "paragraph", "list"]
    said = [blocks.text_of([block]) for block in found[1:3]]
    # A single line break stays one, inside its paragraph.
    assert said[0] == (
        "I spent two days reading what people keep\nin notebooks, and what they do with it later."
    )
    assert said[1] == "My observations:"
    # Paragraphs numbered from one are a list, without the numbers they were written with.
    # What is written under a number, before the next, is kept in its item.
    assert found[3]["ordered"] is True
    first, second, third = (
        blocks.text_of([{"type": "paragraph", "spans": item}]) for item in found[3]["items"]
    )
    assert first == (
        "Most people never read their notes again, however carefully they were written."
        "\nOne line under it, kept on its own line."
    )
    assert second.startswith("The ones who do read them again keep far fewer")
    assert second.endswith("\nThey say it is because writing is slow.")
    assert third == "Nobody kept an index."
    # A link in the text is still a link.
    assert any(span.get("href") == "https://example.com/fewer" for span in found[3]["items"][1])

    # A list written on lines that follow one another, under the line that leads to it.
    lines = POST.replace(b"My observations:\n\n", b"What they keep:\n- lists\n- quotations\n\n")
    made = cleaned(lines)
    assert blocks.text_of(made[2:3]) == "What they keep:"
    assert made[3]["ordered"] is False
    assert [item[0]["text"] for item in made[3]["items"]] == ["lists", "quotations"]
    assert made[4]["type"] == "list" and len(made[4]["items"]) == 3

    # Numbers that do not begin at one are no list: "3." may only be how a sentence starts.
    late = POST.replace(b"\n1. Most", b"\n4. Most").replace(b"\n2. The", b"\n5. The")
    assert all(block["type"] != "list" for block in cleaned(late))

    # Written on the element instead of as a class, it is the same.
    styled = POST.replace(
        b'class="text-lead whitespace-pre-wrap"', b'style="white-space: pre-wrap"'
    )
    assert len(cleaned(styled)) == 4

    # A preview picture the page does not show is a card drawn for sharing: it is not added.
    card = POST.replace(b"media/abc?format=webp", b"cards/abc?format=webp")
    assert [block["type"] for block in cleaned(card)] == ["paragraph", "paragraph", "list"]


def test_a_table_in_a_saved_page_stays_a_table_where_it_stood() -> None:
    # As a page builder writes one: styles between the rows, and each cell wrapped many times.
    table = (
        b"<div><table><thead><tr><th>Round</th><th>Time</th></tr></thead><tbody>"
        b"<tr><style>.c{padding:1px}</style><td><div><div><p>1</p></div></div></td>"
        b"<td><div><p>34 min</p></div></td></tr>"
        b"<tr><td><div><p>2</p></div></td><td><div><p>9 min</p></div></td></tr>"
        b"</tbody></table></div>"
    )
    # A table of the site's own, outside the article, is not part of what is kept.
    aside = (
        b"<footer><table><tr><td>Terms</td><td>Privacy</td></tr>"
        b"<tr><td>Jobs</td><td>Press</td></tr></table>"
    )
    page = PAGE.replace(b"<h2>What stayed</h2>", table + b"<h2>What stayed</h2>").replace(
        b"<footer>", aside
    )
    found = cast(list[Any], pages.clean(page, "https://example.com/a")["blocks"])
    kinds = [block["type"] for block in found]
    assert kinds.count("table") == 1
    # Between the paragraph before it and the heading after it, as on the page.
    at = kinds.index("table")
    assert kinds[at - 1 : at + 2] == ["paragraph", "table", "heading"]
    assert found[at] == {
        "type": "table",
        "head": True,
        "rows": [
            [[{"text": "Round"}], [{"text": "Time"}]],
            [[{"text": "1"}], [{"text": "34 min"}]],
            [[{"text": "2"}], [{"text": "9 min"}]],
        ],
    }
    words = blocks.text_of(found)
    # Nothing of the made-up word that held its place is left, nor of the site's own table.
    assert "munimtable" not in words and "Privacy" not in words
    assert "Round | Time\n1 | 34 min" in words


def test_code_in_the_middle_of_a_sentence_stays_in_the_sentence() -> None:
    html = b"""<html><head><title>How it works</title></head><body><article>
    <p>To send an instruction in the middle of a conversation, pass the last turn in
    <code>previous_interaction_id</code> and place a <code>system_input</code> step directly
    before <code>user_input</code> in the input array, so that the prefix stays in the cache.</p>
    <ul><li>Keep <code>system_instruction</code> unchanged across turns.</li>
    <li>Nothing else.</li></ul>
    <pre><code>from google import genai

client = genai.Client()</code></pre>
    <p>That is the whole of it, and the rest of this page says the same thing at more length.</p>
    </article></body></html>"""
    found = cast(list[Any], pages.clean(html, "https://docs.example/how")["blocks"])
    # The sentence is one paragraph, with its three names marked as code where they stand.
    first = found[0]
    assert first["type"] == "paragraph"
    marked = [span["text"] for span in first["spans"] if "code" in span.get("marks", [])]
    assert marked == ["previous_interaction_id", "system_input", "user_input"]
    assert "step directly before" in blocks.text_of([first])
    # So is the one in a list item; and code that stands alone is still a block.
    assert [block["type"] for block in found] == ["paragraph", "list", "code", "paragraph"]
    assert "system_instruction" in blocks.text_of([found[1]])
    assert found[2]["text"].startswith("from google import genai")


def test_a_footnotes_mark_stays_in_its_sentence() -> None:
    """A page that sets its footnote marks in a colour of their own had each mark cut out of
    its paragraph, onto a line by itself."""
    opening = (
        b"The way to find out is by working, on anything, for long enough to tell whether it"
        b" suits you, which is longer than most people give it before they stop."
    )
    essay = (
        b"<html><head><title>On choosing work</title></head><body><table><tr><td>"
        # The site's menu, drawn as one picture with places to press: not the article's.
        b'<img src="/menu.gif" width="69" height="357" usemap="#menu">'
        b"<font size=2 face=verdana>" + opening + b"<br /><br />"
        b"The first step is to decide what to work on, and the work you choose needs three"
        b" qualities that are seldom found together in one field.\n"
        b'<font color=#dddddd>[<a href="#f1n"><font color=#dddddd>1</font></a>]</font>'
        b"<br /><br />That sounds straightforward, but it is often quite difficult, and most"
        b" people take years to find out what they are good at and what kinds of work exist."
        b"</font></td></tr></table></body></html>"
    )
    found = cast(list[Any], pages.clean(essay, "https://essays.example/work")["blocks"])
    said = [blocks.text_of([block]) for block in found]
    assert len(found) == 3
    assert said[1].endswith("in one field. [1]")
    assert said[2].startswith("That sounds straightforward")
    mark = found[1]["spans"][-2]
    assert (mark["text"], mark["href"]) == ("1", "https://essays.example/work#f1n")


def test_a_page_kept_under_a_post_that_links_to_it_is_previewed_without_a_fetch(
    owner_client: Client, web: Any
) -> None:
    served = page()
    web(served)
    words = [{"type": "paragraph", "spans": [{"text": "Kept under the post.", "marks": []}]}]
    Link.objects.create(
        key=links.key_of("https://lowtech.example/notebook"),
        url="https://lowtech.example/notebook",
        title="Keeping a paper notebook",
        read_at=timezone.now(),
        blocks=words,
    )
    shown = post(owner_client, "pages/preview", {"url": "https://lowtech.example/notebook"})
    assert shown.status_code == 200 and served.asked == []
    seen = shown.json()
    assert (seen["page"]["title"], seen["page"]["site"]) == (
        "Keeping a paper notebook",
        "lowtech.example",
    )
    assert seen["words"] == 4
    assert seen["page"]["blocks"][0]["spans"][0]["text"] == "Kept under the post."
    assert Activity.objects.count() == 0
