from typing import Any

import pytest

from reader import blocks
from reader.blocks import MAX_BLOCKS, from_html, from_text, text_of


def p(*spans: Any) -> dict[str, Any]:
    return {
        "type": "paragraph",
        "spans": [s if isinstance(s, dict) else {"text": s} for s in spans],
    }


def test_paragraphs_keep_their_words_and_lose_their_tags() -> None:
    assert from_html("<p>One  two\n three.</p><p>Four.</p>") == [p("One two three."), p("Four.")]
    assert from_html("Just   text") == [p("Just text")]
    assert from_html("") == []
    assert from_html("<p>  </p><div></div>") == []


def test_bold_italic_code_and_links_are_kept_as_marks() -> None:
    html = (
        '<p>Plain <b>bold</b> <em>italic</em> <code>x = 1</code> <a href="/about">a link</a>.</p>'
    )
    assert from_html(html, "https://site.example/post") == [
        p(
            "Plain ",
            {"text": "bold", "marks": ["bold"]},
            " ",
            {"text": "italic", "marks": ["italic"]},
            " ",
            {"text": "x = 1", "marks": ["code"]},
            " ",
            {"text": "a link", "href": "https://site.example/about"},
            ".",
        )
    ]
    nested = from_html("<p><strong>very <i>much</i></strong> so</p>")
    assert nested == [
        p(
            {"text": "very ", "marks": ["bold"]},
            {"text": "much", "marks": ["bold", "italic"]},
            " so",
        )
    ]


def test_marks_closed_in_the_wrong_order_do_not_stick() -> None:
    assert from_html("<p><b>bold <i>both</b> italic</i> plain</p><p>next</p>") == [
        p(
            {"text": "bold ", "marks": ["bold"]},
            {"text": "both", "marks": ["bold", "italic"]},
            {"text": " italic", "marks": ["italic"]},
            " plain",
        ),
        p("next"),
    ]
    # Closing something that was never opened changes nothing.
    assert from_html("</b></i></a><p>fine</p>") == [p("fine")]


@pytest.mark.parametrize(
    "href",
    ["javascript:alert(1)", "data:text/html,<script>x</script>", "vbscript:x", " JaVaScRiPt:x", ""],
)
def test_a_link_that_is_not_a_web_or_mail_address_loses_its_address(href: str) -> None:
    assert from_html(f'<p><a href="{href}">click</a></p>') == [p("click")]


def test_mail_links_are_kept() -> None:
    assert from_html('<a href="mailto:a@b.example">write</a>') == [
        p({"text": "write", "href": "mailto:a@b.example"})
    ]


def test_scripts_styles_and_embeds_leave_nothing_behind() -> None:
    html = (
        "<p>Before</p><script>steal()</script><style>p{display:none}</style>"
        "<iframe src='https://x.example'>fallback</iframe><svg><text>drawn</text></svg>"
        "<form><input value='typed'><button>Send</button></form><p>After</p>"
    )
    assert from_html(html) == [p("Before"), p("After")]
    assert from_html('<p onclick="x()" style="color:red" class="a">Clean</p>') == [p("Clean")]


def test_headings_are_two_levels() -> None:
    blocks = from_html("<h1>Top</h1><h2>Also top</h2><h3>Under</h3><h6>Deep</h6><p>Text</p>")
    assert [(b["type"], b.get("level")) for b in blocks] == [
        ("heading", 2),
        ("heading", 2),
        ("heading", 3),
        ("heading", 3),
        ("paragraph", None),
    ]
    assert blocks[0]["spans"] == [{"text": "Top"}]


def test_lists_keep_their_items_and_their_order() -> None:
    assert from_html("<ul><li>one</li><li><b>two</b></li></ul><ol><li>first</li></ol>") == [
        {
            "type": "list",
            "ordered": False,
            "items": [[{"text": "one"}], [{"text": "two", "marks": ["bold"]}]],
        },
        {"type": "list", "ordered": True, "items": [[{"text": "first"}]]},
    ]
    # A list inside a list is read as more items of the outer one.
    nested = from_html("<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul>")
    assert [text_of([{"type": "paragraph", "spans": item}]) for item in nested[0]["items"]] == [
        "a",
        "b",
        "c",
    ]
    assert from_html("<ul><li></li></ul>") == []
    # An item outside any list is still read.
    assert from_html("<li>stray</li>") == [p("stray")]


def test_quotes_and_code_blocks() -> None:
    assert from_html("<blockquote><p>First.</p><p>Second.</p></blockquote><p>Mine.</p>") == [
        {"type": "quote", "spans": [{"text": "First."}]},
        {"type": "quote", "spans": [{"text": "Second."}]},
        p("Mine."),
    ]
    code = from_html("<pre><code>def f():\n    return  1\n</code></pre>")
    assert code == [{"type": "code", "text": "def f():\n    return  1"}]
    assert from_html("<pre>  </pre>") == []


def test_line_breaks_stay_inside_the_paragraph() -> None:
    assert from_html("<p>Roses are red<br>Violets are blue</p>") == [
        p("Roses are red\nViolets are blue")
    ]
    assert from_html("<br><p>Leading break</p>") == [p("Leading break")]


def test_images_become_blocks_with_absolute_addresses() -> None:
    html = '<p>Look:</p><img src="/pic.png" alt=" A   chart "><p>Done.</p>'
    assert from_html(html, "https://site.example/a/b") == [
        p("Look:"),
        {"type": "image", "src": "https://site.example/pic.png", "alt": "A chart"},
        p("Done."),
    ]
    inline = from_html('<p>Before <img src="https://x.example/i.jpg"> after</p>')
    assert [b["type"] for b in inline] == ["paragraph", "image", "paragraph"]


@pytest.mark.parametrize(
    "tag",
    [
        '<img src="https://t.example/p.gif" width="1" height="1">',
        '<img src="https://t.example/p.gif" height="0">',
        '<img src="https://t.example/p.gif" width="1px">',
        '<img src="data:image/png;base64,AAAA">',
        '<img src="javascript:x">',
        "<img>",
    ],
)
def test_tracking_pixels_and_images_without_a_web_address_are_dropped(tag: str) -> None:
    assert from_html(f"<p>Text</p>{tag}") == [p("Text")]


def test_a_table_of_words_is_kept_as_a_table() -> None:
    html = (
        "<p>Before.</p><table><caption>Sizes</caption><thead><tr><th>Name</th><th>Size</th>"
        "<th>Note</th></tr></thead><tbody>"
        '<tr><td><div><p>index</p></div></td><td><b>400</b> MB</td><td><a href="/why">why</a></td>'
        "</tr><tr><td>cache<style>.x{}</style></td><td><p>1 GB</p><p>at most</p></td></tr>"
        "</tbody></table><p>After.</p>"
    )
    before, caption, table, after = from_html(html, "https://example.com/a")
    assert (before, caption, after) == (p("Before."), p("Sizes"), p("After."))
    assert table == {
        "type": "table",
        # Its first row is headings.
        "head": True,
        "rows": [
            [[{"text": "Name"}], [{"text": "Size"}], [{"text": "Note"}]],
            [
                [{"text": "index"}],
                [{"text": "400", "marks": ["bold"]}, {"text": " MB"}],
                [{"text": "why", "href": "https://example.com/why"}],
            ],
            # Two paragraphs in a cell are two lines of it; a short row is filled out.
            [[{"text": "cache"}], [{"text": "1 GB\nat most"}], []],
        ],
    }
    # As plain text a row is a line, its cells separated; and every cell is a unit.
    assert text_of([table]) == "Name | Size | Note\nindex | 400 MB | why\ncache | 1 GB\nat most | "
    assert len(blocks.runs_of(table)) == 9
    # With no heading cells, it has no heading row. A table left open at the end still counts.
    plain = from_html("<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d")
    assert plain == [
        {
            "type": "table",
            "head": False,
            "rows": [[[{"text": "a"}], [{"text": "b"}]], [[{"text": "c"}], [{"text": "d"}]]],
        }
    ]


@pytest.mark.parametrize(
    "html",
    [
        # A table inside a table, as an email is laid out.
        "<table><tr><td><table><tr><td>Name</td><td>Size</td></tr></table></td><td>x</td></tr>"
        "<tr><td>index</td><td>400 MB</td></tr></table>",
        # Said to be for layout.
        '<table role="presentation"><tr><td>Name</td><td>Size</td></tr>'
        "<tr><td>index</td><td>400 MB</td></tr></table>",
        # One column, or one row.
        "<table><tr><td>Name</td></tr><tr><td>index</td></tr></table>",
        "<table><tr><td>Name</td><td>Size</td></tr></table>",
        # More columns than can be drawn.
        "<table>" + ("<tr>" + "<td>n</td>" * 13 + "</tr>") * 2 + "</table>",
    ],
)
def test_a_table_that_lays_a_page_out_is_read_as_its_words(html: str) -> None:
    found = from_html(html)
    assert found and all(block["type"] == "paragraph" for block in found)


def test_a_layout_table_keeps_the_blocks_in_its_cells() -> None:
    html = (
        '<table><tr><td><img src="https://example.com/a.png" alt="A"></td>'
        "<td><h2>News</h2><p>Words.</p><ul><li>One</li></ul></td></tr>"
        "<tr><td>Name</td><td>Size</td></tr></table>"
    )
    assert [block["type"] for block in from_html(html)] == [
        "image",
        "heading",
        "paragraph",
        "list",
        "paragraph",
    ]
    assert text_of(from_html(html)[-1:]) == "Name | Size"


def test_a_link_within_the_page_is_found_in_a_table_too() -> None:
    page = "https://example.com/essay"
    found = from_html(
        '<table><tr><td>Costs<a href="#fn1">1</a></td><td>Low</td></tr>'
        "<tr><td>Speed</td><td>High</td></tr></table>"
        '<ol><li>In the first year. <a href="#fnref1">back</a></li><li>Other.</li></ol>',
        page,
    )
    shown = blocks.within(found, page)
    # The table's cells are units 0 to 3, the notes 4 and 5.
    assert shown[0]["rows"][0][0][1] == {"text": "1", "to": 4}
    assert shown[1]["items"][0][1] == {"text": "back", "to": 0}
    assert shown[0]["rows"][1] == found[0]["rows"][1]


def test_unknown_elements_are_read_through_to_their_words() -> None:
    assert from_html("<p>A <span>span</span>, <mark>mark</mark> and <u>underline</u>.</p>") == [
        p("A span, mark and underline.")
    ]
    assert from_html("<figure><figcaption>A caption</figcaption></figure>") == [p("A caption")]


def test_unfinished_html_still_gives_its_text() -> None:
    assert from_html("<p>Open <b>bold") == [p("Open ", {"text": "bold", "marks": ["bold"]})]
    assert from_html("<ul><li>one<li>two") == [
        {"type": "list", "ordered": False, "items": [[{"text": "one"}], [{"text": "two"}]]}
    ]
    # A non-breaking space is read as an ordinary one.
    assert from_html("<p>Entities: &amp; &lt;b&gt; &#8212; &nbsp;done</p>") == [
        p("Entities: & <b> — done")
    ]


def test_a_huge_document_is_cut_off_not_refused() -> None:
    assert len(from_html("<p>x</p>" * (MAX_BLOCKS + 500))) == MAX_BLOCKS


def test_plain_text_becomes_paragraphs() -> None:
    # A line break inside a paragraph is kept: in plain text it is how a list is written.
    assert from_text("One  line\n  same paragraph.\n\nSecond.\n \n\n") == [
        p("One line\nsame paragraph."),
        p("Second."),
    ]
    assert from_text("") == []
    assert from_text(" \n\n ") == []


def test_an_address_written_out_in_plain_text_becomes_a_link() -> None:
    [block] = from_text("Slides: https://example.com/a?b=1. More (https://x.example/y) here")
    assert block["spans"] == [
        {"text": "Slides: "},
        {"text": "https://example.com/a?b=1", "href": "https://example.com/a?b=1"},
        {"text": ". More ("},
        {"text": "https://x.example/y", "href": "https://x.example/y"},
        {"text": ") here"},
    ]
    [www] = from_text("See www.example.com/talks, or example.com/talks")
    assert www["spans"] == [
        {"text": "See "},
        {"text": "www.example.com/talks", "href": "https://www.example.com/talks"},
        {"text": ", or example.com/talks"},
    ]
    # Only http and https are addresses; anything else stays as written.
    [plain] = from_text("javascript:alert(1) and ftp://files.example/x")
    assert plain["spans"] == [{"text": "javascript:alert(1) and ftp://files.example/x"}]


def test_the_words_can_be_read_back_as_plain_text() -> None:
    html = (
        "<h2>Title</h2><p>Some <b>bold</b> text.</p><ul><li>one</li><li>two</li></ul>"
        '<pre>code()</pre><img src="https://x.example/a.png" alt="A chart">'
        "<blockquote>Said.</blockquote>"
    )
    assert text_of(from_html(html)) == (
        "Title\n\nSome bold text.\n\none\ntwo\n\ncode()\n\nA chart\n\nSaid."
    )
    assert text_of([]) == ""


def test_an_address_that_cannot_be_read_is_dropped_not_fatal() -> None:
    blocks = from_html('<p><a href="http://[::1/x">link</a></p><img src="http://[::1/bad.png">', "")
    assert [block["type"] for block in blocks] == ["paragraph"]
    assert not blocks[0]["spans"][0].get("href")


def test_a_list_cannot_grow_without_limit() -> None:
    [block] = from_html("<ul>" + "<li>x</li>" * 5000 + "</ul>", "")
    assert len(block["items"]) == 500


def test_a_link_within_the_page_leads_to_the_unit_it_points_at() -> None:
    page = "https://example.com/essay?from=feed"
    found = blocks.from_html(
        "<h2>Contents</h2>"
        '<ul><li><a href="#what-broke">What broke</a></li>'
        '<li><a href="#nowhere">Nowhere</a></li></ul>'
        '<p>It held up<a href="#fn1">1</a>, mostly<a href="#fn2">2</a>. '
        'See <a href="https://example.com/other#fn1">another page</a>.</p>'
        '<h2>What broke</h2><p>Two feeds<a href="#fn1">1</a>.</p>'
        '<ol><li>A year of it. <a href="#fnref1">back</a> <a href="#fnref1:1">again</a></li>'
        '<li>Not the search. <a href="#fnref2">back</a></li></ol>',
        page,
    )
    shown = blocks.within(found, page)

    def links(spans: list[dict[str, object]]) -> list[tuple[object, object, object]]:
        return [
            (span["text"], span.get("to"), span.get("href"))
            for span in spans
            if "to" in span or "href" in span
        ]

    # The units: the heading 0, the contents 1 and 2, the paragraph 3, the heading 4, its
    # paragraph 5, the footnotes 6 and 7.
    # A line of the contents leads to the heading with its words. One that names no place the
    # text has is plain words: it would lead nowhere.
    assert links(shown[1]["items"][0]) == [("What broke", 4, None)]
    assert links(shown[1]["items"][1]) == []
    assert shown[1]["items"][1][0]["text"] == "Nowhere"
    # A footnote's mark leads to the footnote, and a link to another page is left as it was.
    assert links(shown[2]["spans"]) == [
        ("1", 6, None),
        ("2", 7, None),
        ("another page", None, "https://example.com/other#fn1"),
    ]
    # The way back leads to where the mark is; of two ways back, the second to the second mark.
    assert links(shown[5]["items"][0]) == [("back", 3, None), ("again", 5, None)]
    assert links(shown[5]["items"][1]) == [("back", 3, None)]
    assert links(shown[4]["spans"]) == [("1", 6, None)]
    # The words are what they were, so a highlight keeps its place; and what is stored is untouched.
    assert blocks.text_of(shown) == blocks.text_of(found)
    assert found[2]["spans"][1]["href"] == page + "#fn1"
    # Text with no such link is given back as it is.
    plain = blocks.from_html('<p>See <a href="https://example.com/other">it</a>.</p>', page)
    assert blocks.within(plain, page) is plain
