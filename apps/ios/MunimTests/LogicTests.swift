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

    private func links(_ href: String, title: String) -> [String: Api.LinkOut] {
        [href: Api.LinkOut(href: href, title: title, icon: "/icon")]
    }

    @MainActor @Test func aBareAddressIsDrawnAsItsPagesTitle() {
        let href = "https://www.example.com/posts/a-year"
        let drawn = compose([span(href, href: href)], size: 17, theme: Theme(), links: links(href, title: "A year of feeds"))
        #expect(drawn.text.string == "\u{2009}A year of feeds\u{2009}")
        #expect((drawn.text.attribute(.link, at: 1, effectiveRange: nil) as? URL)?.absoluteString == href)
        // Until the title is known, or if the page has none, its site and path.
        #expect(compose([span(href, href: href)], size: 17, theme: Theme()).text.string == "\u{2009}example.com/posts/a-year\u{2009}")
        // A long title does not take over the paragraph.
        let long = compose([span(href, href: href)], size: 17, theme: Theme(), links: links(href, title: String(repeating: "x", count: 90)))
        #expect(long.text.length == 63)
    }

    @MainActor @Test func onlyWebLinksAreLinks() {
        let drawn = compose([span("mail", href: "javascript:alert(1)"), span("page", href: "https://a.example")], size: 17, theme: Theme())
        #expect(drawn.text.attribute(.link, at: 0, effectiveRange: nil) == nil)
        #expect((drawn.text.attribute(.link, at: 4, effectiveRange: nil) as? URL)?.absoluteString == "https://a.example")
    }

    /// What is drawn is not the unit's own text where a title stands for an address, and a
    /// highlight is kept by the unit's own characters: places are carried both ways.
    @MainActor @Test func placesAreCarriedBetweenTheDrawingAndTheText() {
        let href = "https://a.example/page"
        // Own text: "See " (0..<4), the address (4..<26), " now" (26..<30).
        let drawn = compose([span("See "), span(href, href: href), span(" now")], size: 17, theme: Theme(), links: links(href, title: "Title"))
        #expect(drawn.text.string == "See \u{2009}Title\u{2009} now")
        // Words before and after the card are counted past it.
        #expect(drawn.source(of: NSRange(location: 0, length: 3)) == 0..<3)
        #expect(drawn.source(of: NSRange(location: 12, length: 3)) == 27..<30)
        // Any part of the title selected is the whole address.
        #expect(drawn.source(of: NSRange(location: 5, length: 2)) == 4..<26)
        #expect(drawn.source(of: NSRange(location: 2, length: 5)) == 2..<26)
        // And back: a highlight over "e <address> n" covers those words and the whole card.
        #expect(drawn.drawn(of: 2..<28) == [NSRange(location: 2, length: 2), NSRange(location: 4, length: 7), NSRange(location: 11, length: 2)])
    }

    @MainActor @Test func aHighlightAndASearchMatchAreMarked() {
        let theme = Theme()
        let marks = Marks(marked: [Marked(range: 4..<8, id: 9)], found: [0..<3])
        let drawn = compose([span("The read state is the feature.")], size: 17, theme: theme, marks: marks)
        #expect(drawn.text.attribute(.textItemTag, at: 4, effectiveRange: nil) as? String == "mark:9")
        #expect(drawn.text.attribute(.textItemTag, at: 9, effectiveRange: nil) == nil)
        #expect(drawn.text.attribute(.backgroundColor, at: 0, effectiveRange: nil) != nil)
        #expect(drawn.text.attribute(.backgroundColor, at: 10, effectiveRange: nil) == nil)
    }
}

/// The cases of the web app's own tests (reader/units.test.ts and reader/found.test.ts): the
/// phone must count units and find a highlight's place exactly as the web does.
@Suite struct UnitsAndMarks {
    private func span(_ text: String) -> Api.Span { Api.Span(text: text) }
    private func place(_ unit: Int, _ start: Int, _ quote: String, reply: Int? = nil) -> Api.HighlightPlace {
        Api.HighlightPlace(id: 1, reply: reply, unit: unit, start: start, end: start + (quote as NSString).length, quote: quote)
    }

    private var article: [Block] {
        [
            .paragraph([span("Incremental sync is "), span("fast"), span(" until it is wrong.")]),
            .code("sync --full"),
            .list(ordered: false, [[span("Check weekly")], [span("Keep a log")]]),
            .image(src: "/x", alt: ""),
            .quote([span("Wrong silently.")]),
        ]
    }

    @Test func eachParagraphListItemAndQuotationIsAUnit() {
        #expect(unitsOf(article).map { $0.map(\.text).joined() } == [
            "Incremental sync is fast until it is wrong.", "Check weekly", "Keep a log", "Wrong silently.",
        ])
    }

    @Test func aHighlightIsMarkedWhereItWasMade() {
        let text = marksFor(parts: [article], highlights: [place(0, 17, "is fast until"), place(2, 0, "Keep")], found: [])[0]
        #expect(text.map { $0.marked.map(\.range) } == [[17..<30], [], [0..<4], []])
    }

    @Test func ifTheTextHasChangedAHighlightIsFoundByItsWords() {
        let text = marksFor(parts: [article], highlights: [place(0, 3, "WRONG SILENTLY")], found: [])[0]
        #expect(text.map { $0.marked.map(\.range) } == [[], [], [], [0..<14]])
        // Words that are no longer anywhere are simply not marked.
        let gone = marksFor(parts: [article], highlights: [place(0, 0, "gone entirely")], found: [])[0]
        #expect(gone.flatMap(\.marked).isEmpty)
    }

    @Test func aHighlightInAReplyIsMarkedInThatReply() {
        let replies: [[Block]] = [[.paragraph([span("Agreed.")])], [.paragraph([span("Export first is right.")])]]
        let marks = marksFor(parts: [article] + replies, highlights: [place(0, 0, "Export first", reply: 1)], found: [])
        #expect(marks[2][0].marked.map(\.range) == [0..<12])
    }

    private func matched(_ texts: [String], _ found: [[String]]) -> [[String]] {
        zip(texts, findMatches(texts.map { $0 as NSString }, found)).map { text, ranges in
            ranges.map { (text as NSString).substring(with: NSRange(location: $0.lowerBound, length: $0.count)) }
        }
    }

    @Test func wordsThatAppearTogetherAreMarkedAsOnePlaceAndOnlyThere() {
        let texts = ["Data moves. The movements of data are tracked.", "More data here."]
        #expect(matched(texts, [["movements"], ["of"], ["data", "databases"]]) == [["movements of data"], []])
    }

    @Test func wordsThatAreNowhereTogetherAreEachMarked() {
        #expect(matched(["Sync is hard. Offline is harder."], [["offline"], ["sync"]]) == [["Sync", "Offline"]])
        #expect(matched(["Nothing here."], []) == [[]])
    }

    @Test func theFirstPlaceToShowIsTheHighlightOrTheMatch() {
        let marks = [[Marks()], [Marks(found: [0..<2])], [Marks(marked: [Marked(range: 0..<3, id: 7)])]]
        #expect(focus(in: marks, highlight: nil) == UnitPlace(reply: 0, unit: 0))
        #expect(focus(in: marks, highlight: 7) == UnitPlace(reply: 1, unit: 0))
        #expect(focus(in: [[Marks()]], highlight: nil) == nil)
    }
}

@Suite struct Following {
    /// The cases of the web app's own test (reader/copy.test.ts): the same words, to the letter.
    @Test func removingAFeedSaysWhatHappensToItsArticles() {
        #expect(removalOf(articles: 0, kept: 0) == "It has no articles.")
        #expect(removalOf(articles: 12, kept: 0) == "Its 12 articles are deleted.")
        #expect(removalOf(articles: 1, kept: 0) == "Its 1 article is deleted.")
        #expect(removalOf(articles: 12, kept: 2) == "10 articles are deleted. The 2 you saved, queued or highlighted are kept.")
        #expect(removalOf(articles: 2, kept: 1) == "1 article is deleted. The 1 you saved, queued or highlighted is kept.")
        #expect(removalOf(articles: 2, kept: 2) == "Its 2 articles you saved, queued or highlighted are kept. Nothing is deleted.")
    }

    @Test func aDigestIsHeadedByItsDayOrItsWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        #expect(digestTitle(kind: .daily, day: "2026-12-04", calendar: calendar) == "Friday 4 December")
        // A weekly digest is written on a Sunday for the week that began on the Monday before.
        #expect(digestTitle(kind: .weekly, day: "2026-12-06", calendar: calendar) == "Week of 30 November")
        #expect(digestTitle(kind: .daily, day: "not a day", calendar: calendar) == "not a day")
    }

    @Test func theOwnersOwnDateIsWrittenAsADigestsDayIs() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        // Half past midnight in India on the 5th is still the 4th in UTC.
        #expect(dayWritten(Date(timeIntervalSince1970: 1_796_411_800), calendar: calendar) == "2026-12-05")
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
