import Foundation
import Testing

@testable import Munim

@Suite struct ServerAddress {
    @Test(arguments: [
        ("munim.example.com", "https://munim.example.com"),
        ("  munim.example.com/stream?item=3 ", "https://munim.example.com"),
        ("http://munim.local:8000/", "http://munim.local:8000"),
        ("HTTPS://Munim.Example.com", "https://Munim.Example.com"),
        ("https://someone:secret@munim.example.com", "https://munim.example.com"),
    ])
    func isTheServersOwn(typed: String, address: String) {
        #expect(serverAddress(from: typed)?.absoluteString == address)
    }

    @Test(arguments: ["", "   ", "ftp://munim.example.com", "https://"])
    func refusesWhatIsNotOne(typed: String) {
        #expect(serverAddress(from: typed) == nil)
    }

    @Test func originIsSchemeHostAndPort() {
        #expect(origin(of: URL(string: "http://localhost:8001")!) == "http://localhost:8001")
        #expect(origin(of: URL(string: "https://munim.example.com")!) == "https://munim.example.com")
    }
}

@Suite struct Times {
    @Test(arguments: ["2026-12-03T22:46:45Z", "2026-12-03T22:46:45.123456Z", "2026-12-03T22:46:45.5+00:00"])
    func areReadWithOrWithoutAFraction(written: String) throws {
        #expect(try Dates().decode(written) == Date(timeIntervalSince1970: 1_796_338_005))
    }

    @Test func agesAreShort() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(age(of: now.addingTimeInterval(-30), now: now) == "1m")
        #expect(age(of: now.addingTimeInterval(-3 * 3600), now: now) == "3h")
        #expect(age(of: now.addingTimeInterval(-2 * 86400), now: now) == "2d")
        #expect(age(of: now.addingTimeInterval(-15 * 86400), now: now) == "2w")
        #expect(age(of: now.addingTimeInterval(60), now: now) == "1m")
    }
}

@Suite struct Colours {
    /// White and black are the same in any space, and the design's ground is a known dark blue-gray.
    @Test func comeOutOfOklchAsTheBrowserDrawsThem() {
        let white = Oklch(1, 0, 0).linear
        #expect(abs(white.r - 1) < 0.001 && abs(white.g - 1) < 0.001 && abs(white.b - 1) < 0.001)
        let black = Oklch(0, 0, 0).linear
        #expect(abs(black.r) < 0.001 && abs(black.g) < 0.001 && abs(black.b) < 0.001)
        // oklch(0.16 0.008 255) is rgb(11, 13, 17) in a browser: darkest in red, lightest in blue.
        let ground = Oklch(0.16, 0.008, 255).linear
        #expect(ground.r < ground.g && ground.g < ground.b && ground.b < 0.01)
    }

    @Test func mixAsCssDoes() {
        let mixed = Oklch(0.82, 0.13, 75).mixed(0.09, into: Oklch(0.225, 0.008, 255))
        #expect(abs(mixed.l - 0.27855) < 0.0001)
        // The hue goes the short way round: from 255 back towards 75 is 180 either way, here down.
        #expect(Oklch(0.5, 0.1, 350).mixed(0.5, into: Oklch(0.5, 0.1, 10)).h == 0)
    }
}

@Suite struct Replies {
    private func reply(_ depth: Int, folded: Bool = false) -> Api.Comment {
        Api.Comment(who: "ana", meta: "1h", depth: depth, blocks: [], folded: folded)
    }

    @Test func aFoldHidesWhatIsUnderIt() {
        let replies = [reply(0), reply(1, folded: true), reply(2), reply(3), reply(1), reply(0, folded: true)]
        #expect(shown(replies) == [
            ShownReply(index: 0, hidden: 0),
            ShownReply(index: 1, hidden: 2),
            ShownReply(index: 4, hidden: 0),
            ShownReply(index: 5, hidden: 0),
        ])
    }
}

@Suite struct Text {
    private func span(_ text: String, href: String? = nil) -> Api.Span {
        Api.Span(text: text, href: href)
    }

    /// The cases of the web app's own test (apps/web/src/reader/links.test.ts).
    @Test func aLinkIsBareWhenItsWordsAreItsAddress() {
        let href = "https://www.example.com/posts/a-year-of-feeds"
        for text in [href, " https://www.example.com/posts/a-yea... ", "example.com/posts/a-year…", "www.example.com"] {
            #expect(isBare(text, href: href), "\(text)")
        }
        for text in ["a year of feeds", "example.com has the story", "other.org/page", "here", ""] {
            #expect(!isBare(text, href: href), "\(text)")
        }
    }

    @Test func aCardIsNamedByItsSiteAndPath() {
        #expect(nameOf("https://www.example.com/posts/a-year/?ref=hn#top") == "example.com/posts/a-year")
        #expect(nameOf("http://example.com/") == "example.com")
        #expect(nameOf("https://example.com/\(String(repeating: "x", count: 80))") == "example.com/\(String(repeating: "x", count: 36))…")
    }

    @Test func aBareAddressIsDrawnAsItsPagesTitle() {
        let href = "https://www.example.com/posts/a-year"
        let known = chip(href, title: "A year of feeds", size: 17, theme: Theme())
        #expect(String(known.characters) == "\u{2009}A year of feeds\u{2009}")
        #expect(known.runs.first?.link?.absoluteString == href)
        // Until the title is known, or if the page has none, its site and path.
        #expect(String(chip(href, title: "", size: 17, theme: Theme()).characters) == "\u{2009}example.com/posts/a-year\u{2009}")
        // A long title does not take over the paragraph.
        #expect(chip(href, title: String(repeating: "x", count: 90), size: 17, theme: Theme()).characters.count == 63)
    }

    @Test func onlyWebLinksAreLinks() {
        let text = styled([span("mail", href: "javascript:alert(1)"), span("page", href: "https://a.example")], size: 17, theme: Theme())
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://a.example"])
    }
}

@Suite struct Wire {
    /// What the server really sends for an item: nulls where nothing is set, and a block of each kind.
    @Test func anItemIsReadWithItsNulls() throws {
        let sent = """
        {"id": 7, "source": "HN", "title": "A title", "origin": "ana", "sub": "3 points", "replies": 1,
         "published_at": "2026-12-03T22:46:45.123456Z", "minutes": 2, "unread": true, "saved_at": null,
         "later_at": "2026-12-03T22:46:45Z", "media": null, "thumb": null, "icon": null, "url": "https://a.example",
         "blocks": [{"type": "paragraph", "spans": [{"text": "Hello", "marks": ["bold"], "href": null}]},
                    {"type": "list", "ordered": false, "items": [[{"text": "one"}]]},
                    {"type": "heading", "level": 2, "spans": []}, {"type": "code", "text": "x"}],
         "comments": [{"who": "ben", "meta": "1h", "depth": 0, "blocks": [], "folded": false}],
         "highlights": [], "found": [], "links": [], "links_pending": false}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try Dates().decode($0.singleValueContainer().decode(String.self)) }
        let item = try decoder.decode(Api.ItemDetail.self, from: Data(sent.utf8))
        #expect(item.savedAt == nil && item.laterAt != nil && item.media == nil)
        #expect(item.blocks.map(\.block).count == 4)
        #expect(item.blocks[0].block == .paragraph([Api.Span(text: "Hello", marks: [.bold])]))
    }
}
