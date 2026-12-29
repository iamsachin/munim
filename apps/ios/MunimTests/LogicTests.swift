import Foundation
import Testing
import UIKit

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

    /// The cases of the web app's own test: the largest whole unit, in the short form.
    @Test func agesAreShort() {
        let now = try! Dates().decode("2026-11-14T12:00:00Z")
        func ago(_ written: String) -> String { age(of: try! Dates().decode(written), now: now) }
        #expect(ago("2026-11-14T11:59:40Z") == "0m")
        #expect(ago("2026-11-14T11:48:00Z") == "12m")
        #expect(ago("2026-11-14T06:00:00Z") == "6h")
        #expect(ago("2026-11-13T12:00:00Z") == "1d")
        #expect(ago("2026-10-01T12:00:00Z") == "44d")
        // A feed whose clock is ahead must not show a negative age.
        #expect(ago("2026-11-14T12:05:00Z") == "0m")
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
        // In oklab the two pull across the wheel: mostly gray, it still takes the colour's hue.
        #expect(abs(mixed.h - 75) < 0.0001 && abs(mixed.c - 0.00442) < 0.0001)
        #expect(abs(Oklch(0.5, 0.1, 350).mixed(0.5, into: Oklch(0.5, 0.1, 10)).h) < 0.0001)
    }
}

/// The cases of the web app's own test (reader/folds.test.ts).
@Suite struct Replies {
    private func drawn(_ replies: [(Int, Bool)], open: Set<Int> = []) -> String {
        foldsOf(replies.map { (depth: $0.0, folded: $0.1) }, open: open)
            .map { $0.hidden ? "." : $0.folded ? "+\($0.hides)" : "o" }
            .joined(separator: " ")
    }

    @Test func aFoldedReplyHidesItselfAndEveryReplyUnderItAndNothingAfter() {
        #expect(drawn([(0, true), (1, false), (2, false), (0, false), (1, true), (1, false)]) == "+3 . . o +1 o")
    }

    @Test func aFoldInsideAFoldedReplyIsHiddenWithIt() {
        #expect(drawn([(0, true), (1, true), (2, false), (0, false)]) == "+3 . . o")
    }

    /// The third reply is where a search matched: its two parents open, and the last reply stays as it was.
    @Test func aReplyThatMustBeSeenIsDrawnOpenWithThoseAboveIt() {
        #expect(drawn([(0, true), (1, true), (2, false), (1, false), (0, true)], open: [2]) == "o o o o +1")
    }
}

@Suite struct Text {
    private func span(_ text: String, href: String? = nil) -> Api.Span {
        Api.Span(text: text, href: href)
    }

    /// The cases of the web app's own test (apps/web/src/reader/links.test.ts).
    /// The web's cases (`links.test.ts`): a change to one is a change to both.
    @Test func aLineThatIsOnlyALinkToAPageShownUnderTheTextIsToldFromOneThatSaysMore() {
        let page = "https://a.example/post"
        let link = Api.Span(text: page, href: page)
        #expect(onlyLinks([link], to: [page]))
        #expect(onlyLinks([Api.Span(text: " "), Api.Span(text: "the post", href: page)], to: [page]))
        #expect(!onlyLinks([Api.Span(text: "See "), link], to: [page]))
        #expect(!onlyLinks([link], to: ["https://b.example/other"]))
        #expect(!onlyLinks([Api.Span(text: "No link at all")], to: [page]))
        #expect(!onlyLinks([], to: [page]))
    }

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

    /// The web app's words for a video without its transcript, and when there is a button.
    @Test func aVideoWithoutItsTranscriptSaysWhy() {
        #expect(TranscriptWords.button(.missing) == "Get transcript")
        #expect(TranscriptWords.says(.missing).isEmpty)
        #expect(TranscriptWords.button(.asked) == nil)
        #expect(TranscriptWords.says(.asked) == "Getting the transcript\u{2026}")
        #expect(TranscriptWords.says(.empty) == "This video has no English or Hindi captions.")
        #expect(TranscriptWords.button(.failed) == "Try again")
        #expect(TranscriptWords.button(.kept) == nil)
    }

    /// A table's cells are units, row by row, and its columns are as wide as their longest
    /// cell, within limits.
    @Test func aTablesCellsAreUnits() {
        let rows = [["Round", "What we changed"], ["1", "Fixed the half-pixel tolerance, twice over"]].map { $0.map { [Api.Span(text: $0)] } }
        let blocks: [Block] = [.paragraph([Api.Span(text: "Before")]), .table(head: true, rows: rows), .paragraph([Api.Span(text: "After")])]
        #expect(unitsOf(blocks).map { $0.map(\.text).joined() } == ["Before", "Round", "What we changed", "1", "Fixed the half-pixel tolerance, twice over", "After"])
        #expect(columnWidths(rows, size: 10) == [35, 110])
        #expect(columnWidths([], size: 10).isEmpty)
    }

    /// A link to another place in the same text carries the unit it leads to, and is drawn as
    /// its own words: no site's icon stands before it.
    @MainActor @Test func aLinkWithinTheTextCarriesItsUnit() {
        let drawn = compose([span("See "), Api.Span(text: "1", to: 12)], size: 17, theme: Theme())
        #expect(drawn.text.string == "See 1")
        #expect(drawn.text.attribute(.link, at: 0, effectiveRange: nil) == nil)
        #expect((drawn.text.attribute(.link, at: 4, effectiveRange: nil) as? URL).flatMap(Within.unit) == 12)
        #expect(Within.unit(URL(string: "https://a.example/12")!) == nil)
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

    @MainActor @Test func anIconTooDarkToSeeStandsOnALightSquare() {
        func icon(_ color: UIColor, of side: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in
                color.setFill()
                UIRectFill(CGRect(x: 16 - side / 2, y: 16 - side / 2, width: side, height: side))
            }
        }
        // How opaque it is near its edge, where only the square could be.
        func edge(_ image: UIImage, light: Bool = false) -> UInt8 {
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let drawn = SiteIcons.drawn(image, side: 20, light: light).cgImage!
            context.draw(drawn.cropping(to: CGRect(x: drawn.width / 2, y: 2, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return pixel[3]
        }
        #expect(edge(icon(.black, of: 16)) == 255)
        #expect(edge(icon(.black, of: 16), light: true) == 0)
        #expect(edge(icon(.white, of: 16)) == 0)
        #expect(edge(icon(.red, of: 16)) == 0)
    }

    @Test func whatAModelSaidIsMarkedInItsPlaceAndNowhereElse() {
        let marks = marksFor(parts: [article, [.paragraph([span("Agreed.")])]], highlights: [], found: [])
        let said = Api.WorthOut(status: .done, words: 9, tokens: 9, marks: [
            .init(reply: nil, unit: 0, start: 0, end: 4, kind: .low, why: "No."),
            .init(reply: 0, unit: 0, start: 0, end: 7, kind: .fluff, why: "Adds nothing."),
            // Places that are no longer there are left out.
            .init(reply: 5, unit: 0, start: 0, end: 7, kind: .good, why: "Gone."),
        ])
        let judged = marks.with(said, chosen: 1)
        #expect(judged[0][0].judged == [Judged(range: 0..<4, kind: .low, n: 0, why: "No.")])
        #expect(judged[1][0].judged == [Judged(range: 0..<7, kind: .fluff, n: 1, why: "Adds nothing.", chosen: true)])
        #expect(marks.with(nil, chosen: nil) == marks)
    }

    @Test func whatWasCheckedIsFoundByItsWordsAndOneIsOpen() {
        let fact = Api.FactOut(id: 7, reply: 0, unit: 4, start: 0, end: 6, quote: "Agreed", status: .done)
        let marks = marksFor(parts: [article, [.paragraph([span("Yes. Agreed.")])]], highlights: [], found: [], facts: [fact], open: 7)
        #expect(marks[1][0].checked == [Checked(range: 5..<11, fact: fact, open: true)])
    }

    /// The web's cases (`units.test.ts`).
    @Test func aHighlightOverSeveralUnitsHasAPieceInEachAndIsFoundAgainAsOne() {
        let over = Api.HighlightPlace(id: 3, reply: nil, unit: 1, start: 6, end: 5, endUnit: 3, quote: "weekly\nKeep a log\nWrong", note: "Yes")
        let made = marksFor(parts: [article], highlights: [over], found: [])[0]
        #expect(made.map { $0.marked.map(\.range) } == [[], [6..<12], [0..<10], [0..<5]])
        #expect(made.map { $0.marked.contains { $0.how != nil } } == [false, false, false, true])
        var moved = over
        (moved.unit, moved.endUnit) = (0, 2)
        #expect(marksFor(parts: [article], highlights: [moved], found: [])[0].map { $0.marked.map(\.range) } == [[], [6..<12], [0..<10], [0..<5]])
    }

    @Test func whatIsChosenBeginsAndEndsWithWords() {
        let chosen = Passage(reply: 2, [(4, 9, "  "), (5, 0, " One two"), (6, 0, ""), (7, 0, "three  "), (8, 0, "\n")])
        #expect(chosen == Passage(reply: 2, unit: 5, start: 1, end: 5, endUnit: 7, quote: "One two\n\nthree"))
        #expect(Passage(reply: nil, [(4, 3, "a word ")]) == Passage(reply: nil, unit: 4, start: 3, end: 9, quote: "a word"))
        #expect(Passage(reply: nil, [(4, 3, " ")]) == nil)
    }

    /// The web's cases (`shapes.test.ts`).
    @Test func linesShareNoLaneWhereTheyShareALineOfText() {
        func span(_ top: CGFloat, _ bottom: CGFloat) -> CGRect { CGRect(x: 0, y: top, width: 9, height: bottom - top) }
        #expect(Shapes.lanes([span(0, 20), span(0, 40), span(20, 40), nil, span(38, 60)]) == [0, 1, 0, 0, 0])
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

    @Test func wordsACitationRestsOnAreMarkedWhereverTheyAre() {
        let replies: [[Block]] = [[.paragraph([span("Agreed.")])], [.paragraph([span("Export first is right.")])]]
        // Looked for where they are said to be, then everywhere: replies move as a discussion grows.
        let marks = marksFor(parts: [article] + replies, highlights: [], found: [], cited: (reply: 0, quote: "export FIRST"))
        #expect(marks[2][0].found == [0..<12])
        #expect(focus(in: marks, highlight: nil) == UnitPlace(reply: 1, unit: 0))
    }

    @Test func theFirstPlaceToShowIsTheHighlightOrTheMatch() {
        let marks = [[Marks()], [Marks(found: [0..<2])], [Marks(marked: [Marked(range: 0..<3, id: 7)])]]
        #expect(focus(in: marks, highlight: nil) == UnitPlace(reply: 0, unit: 0))
        #expect(focus(in: marks, highlight: 7) == UnitPlace(reply: 1, unit: 0))
        #expect(focus(in: [[Marks()]], highlight: nil) == nil)
    }
}

@Suite struct Links {
    @Test func aLinkThatLeavesMunimAsksAndAnyOtherIsOpened() {
        let server = URL(string: "https://munim.example.com")
        #expect(leaves(URL(string: "https://lowtech.example/a-year")!, from: server))
        #expect(leaves(URL(string: "HTTP://Lowtech.example")!, from: server))
        // The owner's own Munim, in a browser, is not a page to save.
        #expect(!leaves(URL(string: "https://MUNIM.example.com/connections")!, from: server))
        #expect(!leaves(URL(string: "mailto:someone@example.com")!, from: server))
        #expect(!leaves(URL(string: "munim://item/3")!, from: server))
    }
}

@Suite struct Progress {
    /// The web app's cases (`reader/progress.test.ts`).
    @Test func aLongItemKeepsItsPlaceAndSaysWhatIsLeft() {
        #expect(tracked(minutes: 5, video: false))
        #expect(!tracked(minutes: 4, video: false))
        // A video is watched, not read: its place is not kept, however long its description.
        #expect(!tracked(minutes: 12, video: true))
        #expect(started(minutes: 8, video: false, progress: 0.64))
        // At the very top or the very end there is nowhere to go on from.
        #expect(!started(minutes: 8, video: false, progress: 0.01))
        #expect(!started(minutes: 8, video: false, progress: 0.99))
        #expect(!started(minutes: 3, video: false, progress: 0.5))
        // The end of a short one is its notes and links; of a long one, minutes of reading.
        #expect(started(minutes: 8, video: false, progress: 0.94))
        #expect(!started(minutes: 8, video: false, progress: 0.95))
        #expect(!started(minutes: 29, video: false, progress: 0.96))
        #expect(started(minutes: 30, video: false, progress: 0.96))
        #expect(!started(minutes: 30, video: false, progress: 0.98))
        #expect(minutesLeft(minutes: 8, progress: 0.64) == 3)
        #expect(minutesLeft(minutes: 7, progress: 0) == 7)
        #expect(minutesLeft(minutes: 5, progress: 0.97) == 1)
        #expect(lengthOf(words: 1670, minutes: 7) == "1,670 words · 7 min")
        #expect(lengthOf(words: 1, minutes: 1) == "1 word · 1 min")
    }
}

@Suite struct Sittings {
    // The web app's cases (`reader/sitting.test.ts`).
    private let begun = [Piece(id: 1, minutes: 14, progress: 0.3), Piece(id: 2, minutes: 11, progress: 0.75)]
    private let fresh = [
        Piece(id: 3, minutes: 14, replies: 388),
        Piece(id: 4, minutes: 3, video: true, sub: "video 12:07", picture: true),
        Piece(id: 5, minutes: 8, picture: true),
        Piece(id: 6, minutes: 6),
    ]
    private let later = [Piece(id: 7, minutes: 9, later: true)]
    private var all: [Piece] { Sitting.choices(begun: begun, fresh: fresh, later: later) }

    @Test func anItemTakesItsOwnTime() {
        #expect(Piece(id: 1, minutes: 3, video: true, sub: "video 18:24").takes == 19)
        #expect(Piece(id: 1, minutes: 3, video: true, sub: "video 1:02:33").takes == 63)
        #expect(Piece(id: 1, minutes: 3, video: true, sub: "video").takes == 3)
        #expect(Piece(id: 1, minutes: 11, progress: 0.75).takes == 3)
        #expect(Piece(id: 1, minutes: 0).takes == 1)
    }

    @Test func whatIsBegunComesFirstThenTheBusiestThenPicturesThenWhatWaits() {
        #expect(all.map(\.id) == [2, 1, 3, 4, 5, 7, 6])
        #expect(Sitting.choices(begun: begun, fresh: fresh + begun, later: begun).count == 6)
    }

    @Test func aVideoWithNoLengthYetIsNeverInASittingAndSaysWhatItIs() {
        let live = Piece(id: 8, minutes: 9, video: true, sub: "live now", replies: 500, picture: true)
        let soon = Piece(id: 9, minutes: 9, video: true, sub: "upcoming", later: true)
        #expect(Sitting.choices(begun: [], fresh: [live], later: [soon]).isEmpty)
        #expect([live, soon].map(\.time) == ["Live now", "Upcoming"])
        #expect(Piece(id: 4, minutes: 3, video: true, sub: "video 55:21").time == "56 min")
    }

    @Test func theTimeIsFilledAndNeverPassed() {
        #expect(Sitting.fill(all, 40) == [2, 1, 3, 4])
        #expect(Sitting.fill(all, 25) == [2, 1, 5])
        #expect(Sitting.fill(all, 5) == [2])
        #expect(Sitting.fill([Piece(id: 9, minutes: 30)], 10) == [])
        #expect(Sitting.fill([], 40) == [])
        #expect(Sitting.fill((0..<9).map { Piece(id: $0, minutes: 1) }, 60).count == 6)
    }

    @Test func aSwapPutsTheNextThatFitsInTheSamePlace() {
        let next = Sitting(day: "", minutes: 40, plan: [2, 1, 3, 4]).swapping(3, all)
        #expect(next?.plan == [2, 1, 5, 4])
        #expect(next?.passed == [3])
        #expect(Sitting(day: "", minutes: 5, plan: [2]).swapping(2, all) == nil)
    }

    @Test func aShuffleBringsOthersAndStartsOver() {
        let once = Sitting(day: "", minutes: 25, plan: [2, 1, 5]).shuffled(all)
        #expect(once.plan == [3, 7])
        let twice = once.shuffled(all)
        #expect(twice.plan != once.plan)
        #expect(!twice.plan.isEmpty)
        #expect(Sitting(day: "", minutes: 25).shuffled([]).plan == [])
    }

    @Test func thePartsOfTheStripFillItAndNoneIsTooShort() {
        #expect(lengths([10, 30], in: 400, least: 44) == [100, 300])
        let drawn = lengths([1, 10, 29], in: 400, least: 44)
        #expect(drawn[0] == 44)
        #expect(abs(drawn.reduce(0, +) - 400) < 0.001)
        #expect(lengths([1, 39], in: 400, least: 44, open: 0, wide: 280) == [280, 120])
        #expect(lengths([], in: 400, least: 44).isEmpty)
    }
}

@Suite struct Following {
    /// The web app's cases (`reader/copy.test.ts`).
    @Test func todaySaysWhenASourceWasLastCheckedAndHowManyLastWentWrong() {
        func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(minute) * 60) }
        #expect(lastChecked([]) == nil)
        // A call to a model is not a look at a source.
        #expect(lastChecked([(at(10), "AI", "")]) == nil)
        let checked = lastChecked([
            (at(10), "AI", ""),
            // Nor is a page the owner saved, and one that was refused is no source's trouble.
            (at(8), "WEB", "That page has no article in it."),
            (at(6), "RSS", "The Slow Server: The address answers 404."),
            (at(6), "HN", ""),
            // An earlier look that went wrong, since put right, is not a problem now.
            (at(-9), "HN", "Hacker News did not answer."),
            (at(-48), "X", "X answered 402, so nothing was fetched."),
            (at(-48), "X", ""),
        ])
        #expect(checked?.at == at(6))
        #expect(checked?.problems == 2)
    }

    @Test func aReadingTotalSwitchesToHoursAtSixtyMinutes() {
        #expect(readingTotal([9, 42, 14, 6, 11]) == "5 items · 1 h 22 min")
        #expect(readingTotal([9, 14, 11]) == "3 items · 34 min")
        #expect(readingTotal([60]) == "1 item · 1 h 0 min")
    }

    @Test func anOpenItemLeadsToTheOnesBesideItInItsList() {
        let opened = Opened(id: 5, search: "sync", highlight: 9, among: [3, 5, 8])
        #expect(opened.step(1) == Opened(id: 8, search: "sync", among: [3, 5, 8]))
        #expect(opened.step(-1)?.id == 3)
        #expect(opened.step(1)?.step(1) == nil)
        #expect(Opened(id: 5).step(1) == nil)
    }

    /// The web app's cases (`reader/copy.test.ts`).
    @Test func aLineOfTheActivityLogSaysWhatCameOfIt() {
        #expect(outcomeOf(source: "RSS", found: 2) == "2 new")
        #expect(outcomeOf(source: "HN", found: 0) == "Nothing new")
        #expect(outcomeOf(source: "X", found: 3) == "3 posts returned")
        #expect(outcomeOf(source: "X", found: 1) == "1 post returned")
        #expect(outcomeOf(source: "X", found: 0) == "No posts returned")
        #expect(outcomeOf(source: "WEB", found: 1) == "Saved")
        #expect(outcomeOf(source: "WEB", found: 0) == "Not saved")
        #expect(outcomeOf(source: "AI", found: 0, tokensIn: 900, tokensOut: 120, cost: 0.0042) == "1,020 tokens · $0.0042")
        #expect(outcomeOf(source: "AI", found: 0, tokensIn: 1, tokensOut: 0, cost: nil) == "1 token · cost unknown")
    }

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

@Suite struct Asking {
    private func asked(_ id: Int, follows: Int? = nil, item: Int? = nil, answer: String = "", cites: [Api.Cite] = []) -> Api.AskOut {
        Api.AskOut(
            id: id, question: "q", scope: .everything, named: "", follows: follows,
            about: item.map { Api.Cite(itemId: $0, source: .hn, title: "t", origin: "o") },
            status: .answered, answer: answer, problem: "", cites: cites, askedAt: .now
        )
    }

    private func ids(_ asks: [Api.AskOut]) -> [[Int]] { conversations(asks).map { $0.map(\.id) } }

    /// The cases of the web app's own test (reader/queries.test.ts).
    @Test func questionsAreGroupedIntoConversationsTheOneLastAddedToFirst() {
        #expect(ids([]) == [])
        #expect(ids([asked(1), asked(2)]) == [[2], [1]])
        // A follow-up joins its question's conversation even when another was asked in between,
        // and so does a follow-up to that follow-up.
        #expect(ids([asked(1), asked(2), asked(3, follows: 1), asked(4, follows: 3), asked(5, follows: 2)]) == [[2, 5], [1, 3, 4]])
        // What it follows is no longer listed: it stands by itself.
        #expect(ids([asked(7, follows: 3), asked(8, follows: 7)]) == [[7, 8]])
        // The questions about one item are one conversation, whether or not one follows another;
        // a question about nothing in particular is not part of it.
        #expect(ids([asked(1, item: 9), asked(2), asked(3, item: 9), asked(4, follows: 3, item: 9)]) == [[1, 3, 4], [2]])
    }

    @Test func saidPlainlyAnAnswerKeepsOnlyTheCitationsWithWordsToShow() {
        let quoted = Api.Cite(source: .hn, title: "t", origin: "o", quote: "the words")
        let bare = Api.Cite(source: .hn, title: "t", origin: "o")
        let answer = asked(1, answer: "One thing [1].\n\nAnother [2].\n   \nLast.", cites: [quoted, bare])
        #expect(answerLines(answer, plain: false) == ["One thing [1].", "Another [2].", "Last."])
        #expect(answerLines(answer, plain: true) == ["One thing [1].", "Another.", "Last."])
    }

    @Test func aHighlightInAnAnswerIsMarkedInItsLine() {
        func highlight(_ unit: Int, _ start: Int, _ quote: String) -> Api.HighlightOut {
            Api.HighlightOut(id: 5, unit: unit, start: start, end: start + quote.count, quote: quote, note: "", createdAt: .now, tags: [], askId: 1, title: "", origin: "")
        }
        #expect(answerMarks("One read state matters.", unit: 0, ask: 1, highlights: [highlight(0, 4, "read state")]).marked == [Marked(range: 4..<14, id: 5)])
        // If the line has changed, it is found by its words; another line's highlight is not this one's.
        #expect(answerMarks("A read state matters.", unit: 0, ask: 1, highlights: [highlight(0, 4, "read state")]).marked == [Marked(range: 2..<12, id: 5)])
        #expect(answerMarks("One read state matters.", unit: 0, ask: 1, highlights: [highlight(1, 4, "read state")]).marked.isEmpty)
    }
}

@Suite struct ShapesTests {
    private func box(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> CGRect { CGRect(x: left, y: top, width: right - left, height: bottom - top) }

    // The same cases as the web's `shapes.test.ts`.
    @Test func wordsOnOneLineMakeOneBox() {
        #expect(Shapes.lines([box(0, 0, 40, 20), box(45, 2, 90, 20), box(0, 30, 50, 50)]) == [box(0, 0, 90, 20), box(0, 30, 50, 50)])
    }

    @Test func oneRingGoesRoundLinesUnderEachOther() {
        #expect(Shapes.neat(.circle, [box(0, 0, 100, 20), box(0, 30, 90, 50)], seed: 1).count == 1)
        #expect(Shapes.neat(.circle, [box(80, 0, 100, 20), box(0, 30, 20, 50)], seed: 1).count == 2)
        let ring = Shapes.neat(.circle, [box(100, 100, 200, 120)], seed: 7)[0]
        #expect(Shapes.bounds(ring).minX < 100 && Shapes.bounds(ring).maxX > 200)
        #expect(Shapes.neat(.circle, [box(100, 100, 200, 120)], seed: 7)[0] == ring)
    }

    @Test func aLineGoesUnderEachLineAndABarBesideThem() {
        let lines = [box(20, 0, 100, 20), box(20, 30, 90, 50)]
        #expect(Shapes.neat(.underline, lines, seed: 1).count == 2)
        #expect(Shapes.neat(.bar, lines, seed: 1) == [[CGPoint(x: 8, y: 0), CGPoint(x: 6, y: 25), CGPoint(x: 8, y: 50)]])
        #expect(Shapes.neat(.highlight, lines, seed: 1).isEmpty)
        #expect(Shapes.neat(.underline, [], seed: 1).isEmpty)
    }

    /// Two lines of three words, each 40 wide with 10 between them.
    private var words: [WordBox] {
        (0..<6).map { n in
            let (x, y) = (Double(n % 3) * 50, Double(n / 3) * 30)
            return WordBox(range: n * 5..<n * 5 + 4, boxes: [box(x, y, x + 40, y + 20)])
        }
    }

    @Test func aLineUnderWordsUnderlinesThem() {
        let hit = struck([CGPoint(x: 52, y: 21), CGPoint(x: 135, y: 23)], over: words, highlighter: false)
        #expect(hit?.struck == Struck(kind: .underline, range: 5..<14))
        #expect(struck([CGPoint(x: 0, y: 200), CGPoint(x: 90, y: 200)], over: words, highlighter: false) == nil)
    }

    @Test func aLineThatClosesCirclesTheWordsInIt() {
        let ring = [CGPoint(x: 45, y: -6), CGPoint(x: 145, y: -6), CGPoint(x: 145, y: 24), CGPoint(x: 45, y: 24), CGPoint(x: 46, y: -4)]
        #expect(struck(ring, over: words, highlighter: false)?.struck == Struck(kind: .circle, range: 5..<14))
    }

    @Test func aLineDownTheSideMarksTheParagraph() {
        #expect(struck([CGPoint(x: -10, y: 0), CGPoint(x: -11, y: 50)], over: words, highlighter: false)?.struck == Struck(kind: .bar, range: 0..<29))
    }

    @Test func theHighlighterMarksWhatItCrosses() {
        #expect(struck([CGPoint(x: 5, y: 10), CGPoint(x: 70, y: 10)], over: words, highlighter: true)?.struck == Struck(kind: .highlight, range: 0..<9))
    }

    @Test func aThinnedLineKeepsItsShape() {
        let line = (0...100).map { CGPoint(x: Double($0), y: 0) } + [CGPoint(x: 100, y: 50)]
        #expect(Shapes.thinned(line) == [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 50)])
        let box = CGRect(x: 10, y: 20, width: 200, height: 100)
        #expect(Shapes.points(Shapes.flat([CGPoint(x: 60, y: 70)], in: box), in: box) == [CGPoint(x: 60, y: 70)])
    }
}

@Suite struct TidyTests {
    /// A stroke straight down, `tall` high, that ends at `foot`.
    private func letter(_ x: Double, foot: Double, tall: Double = 20) -> [CGPoint] { (0...10).map { CGPoint(x: x, y: foot - tall + tall * Double($0) / 10) } }
    private func feet(_ lines: [[CGPoint]]) -> [Double] { lines.map { Shapes.bounds($0).maxY } }
    private func spread(_ values: [Double]) -> Double { (values.max() ?? 0) - (values.min() ?? 0) }

    @Test func aLineThatClimbsIsMadeLevelByDegrees() {
        let climbing = (0..<8).map { letter(Double($0) * 12, foot: 60 - Double($0) * 4 + ($0 % 2 == 0 ? 2 : -2)) }
        let spreads = [0, 0.35, 0.65, 1].map { spread(feet(Tidy.writing(climbing, amount: $0))) }
        #expect(Tidy.writing(climbing, amount: 0) == climbing)
        #expect(spreads == spreads.sorted(by: >) && spreads[3] < 1.5)
    }

    @Test func linesOfWritingStayApartAndADotGoesWithItsLetter() {
        let two = [letter(0, foot: 30), letter(12, foot: 30), letter(0, foot: 66), letter(12, foot: 66), [CGPoint(x: 12, y: 5), CGPoint(x: 13, y: 5)]]
        #expect(Tidy.rows(two) == [[0, 1, 4], [2, 3]])
        let tidy = feet(Tidy.writing(two, amount: 1))
        #expect(abs(tidy[2] - tidy[0] - 36) < 1 && tidy[4] < tidy[1] - 20)
    }

    @Test func aLetterThatHangsBelowTheLineStillDoes() {
        let hanging = [letter(0, foot: 30), letter(12, foot: 30), letter(24, foot: 40, tall: 26), letter(36, foot: 30)].enumerated().map { n, line in line.map { CGPoint(x: $0.x - Double(n) * 6, y: $0.y) } }
        let tidy = feet(Tidy.writing(hanging, amount: 1))
        #expect(tidy[2] - tidy[1] > 8)
    }

    /// Joined writing: small letters in one stroke, as many humps as said, climbing by `climb`.
    private func joined(_ x: Double, foot: Double, humps: Int, tall: Double = 12, climb: Double = 0) -> [CGPoint] {
        (0...humps * 12).map { n in
            let along = Double(n) / 12
            return CGPoint(x: x + along * tall * 0.8, y: foot - (1 - cos(along * 2 * .pi)) / 2 * tall - along * tall * 0.8 * climb)
        }
    }

    @Test func joinedWordsStandLevelInOneSizeFromOneEdge() {
        let written = [joined(0, foot: 30, humps: 5, climb: 0.15), joined(62, foot: 22, humps: 4, tall: 16, climb: 0.15), joined(24, foot: 74, humps: 5, climb: 0.15)]
        let boxes = Tidy.writing(written, amount: 1).map { Shapes.bounds($0) }
        #expect(abs(boxes[0].maxY - boxes[1].maxY) < 2.5)
        #expect(boxes[0].height < 16 && boxes[1].height / boxes[0].height < 1.25)
        #expect(abs(boxes[0].minX - boxes[2].minX) < 2)
        #expect(boxes[1].minX > boxes[0].maxX + 5)
    }

    @Test func aNoteKeepsTheTidyingItWasGiven() {
        for how in Tidying.allCases { #expect(Tidying(Api.Ink(width: 1, height: 1, lines: [], tidy: how.kept)) == how) }
        // One from before there was a choice is as it was written.
        #expect(Tidying(Api.Ink(width: 1, height: 1, lines: [])) == .off)
    }

    @Test func nothingWrittenOrOneDotIsNoTrouble() {
        #expect(Tidy.writing([], amount: 1).isEmpty)
        #expect(Tidy.writing([[CGPoint(x: 3, y: 3)]], amount: 1) == [[CGPoint(x: 3, y: 3)]])
        #expect(Tidy.even([CGPoint(x: 1, y: 1)], count: 4).count == 4)
    }

    @Test func aMarkGoesFromAsDrawnToNeatWhicheverWayItWasDrawn() {
        let words = [CGRect(x: 0, y: 0, width: 100, height: 20)]
        let line = [CGPoint(x: 100, y: 34), CGPoint(x: 0, y: 26)]
        #expect(Tidy.mark(line, .underline, over: words, amount: 0) == line)
        let some = Tidy.mark(line, .underline, over: words, amount: 0.35)
        let all = Tidy.mark(line, .underline, over: words, amount: 1)
        #expect(Shapes.bounds(some).height < 8)
        #expect(Shapes.bounds(all).height < 4)
        #expect(all[0].x > 90)
        let rough = (0...30).map { CGPoint(x: 50 - cos(Double($0) / 5) * 75, y: 10 + sin(Double($0) / 5) * 30) }
        let ring = Shapes.bounds(Tidy.mark(rough, .circle, over: words, amount: 1))
        #expect(ring.minX < -5 && ring.maxX > 105)
        #expect(ring.height > 24 && ring.height < 30)
    }
}

@Suite struct SignsInText {
    /// A sign after noted words is no part of the text: every place in it is still found.
    @MainActor @Test func aSignMovesNoPlace() {
        let marks = Marks(marked: [Marked(range: 4..<8, id: 9, kind: .circle, how: .spoken)])
        let composed = compose([Api.Span(text: "One read state matters.")], size: 17, theme: Theme(), marks: marks, signs: true)
        let after = composed.drawn(of: 9..<14)
        #expect(after.map { (composed.text.string as NSString).substring(with: $0) }.joined() == "state")
        #expect(composed.text.length > 23)
        // Composed again it is the same text, so that a selection in it is not lost.
        #expect(composed.text.isEqual(to: compose([Api.Span(text: "One read state matters.")], size: 17, theme: Theme(), marks: marks, signs: true).text))
    }
}

@Suite struct Security {
    /// The web app's own words (account/auth.ts).
    @Test func whatIsSealedIsCountedInPlainWords() {
        #expect(sealedNow(keys: 0, signIns: 0) == "Nothing yet")
        #expect(sealedNow(keys: 1, signIns: 0) == "1 API key")
        #expect(sealedNow(keys: 2, signIns: 1) == "2 API keys, 1 source sign-in")
        #expect(sealedNow(keys: 0, signIns: 3) == "3 source sign-ins")
    }

    @Test func aPlainConnectionIsSaidToBeOne() {
        #expect(connection(to: URL(string: "https://munim.example.com")).plain == false)
        #expect(connection(to: URL(string: "https://munim.example.com")).says == "Encrypted (https)")
        #expect(connection(to: URL(string: "http://munim.local:8000")).plain)
        #expect(connection(to: URL(string: "http://munim.local:8000")).says == "Not encrypted (http): others on the network can read it")
    }
}

@Suite struct Sharing {
    @Test func theLinkSharedIsTheFirstWebAddressInTheText() {
        #expect(firstLink(in: "Worth reading: https://lowtech.example/a-year (via a friend)") == URL(string: "https://lowtech.example/a-year"))
        #expect(firstLink(in: "First https://a.example/1 then https://b.example/2") == URL(string: "https://a.example/1"))
        #expect(firstLink(in: "No address here.") == nil)
        // Only a web address can be saved.
        #expect(firstLink(in: "Write to someone@example.com") == nil)
    }

    /// Everything behind the tap, against the test server (`pnpm test-stack:server`, seeded): the
    /// sign-in left in the keychain, put back where a program with no cookies of its own finds
    /// it, and the call that saves. Passes without doing anything if no test server is running.
    @Test @MainActor func aLinkIsSavedWithTheSignInTheAppLeft() async throws {
        let server = URL(string: "http://localhost:8001")!
        let api = client(for: server)
        guard (try? await api.munimApiHealth().ok) != nil else { return }
        let jar = HTTPCookieStorage.shared
        func forget() { jar.cookies(for: server)?.forEach(jar.deleteCookie) }
        forget()

        // Nothing left for it: it says to sign in, and asks the server nothing.
        Handoff.clear()
        let unsigned = Saving()
        await unsigned.save(URL(string: "https://lowtech.example/never"), then: {})
        #expect(unsigned.stage == .failed("Open Munim and sign in first."))

        // As the app does when it is signed in: the server's cookies are left in the keychain.
        _ = try await api.accountApiSession().ok
        _ = try await api.accountApiSignIn(body: .json(.init(passphrase: "four unrelated words"))).ok
        let cookies = Dictionary((jar.cookies(for: server) ?? []).map { ($0.name, $0.value) }) { $1 }
        #expect(cookies["sessionid"] != nil)
        Handoff.keep(.init(server: server, cookies: cookies))
        // The extension is another program: it has none of the app's cookies.
        forget()

        // A page nowhere to be fetched: the server's own reason comes back, which it gives only
        // to a signed-in caller that sent Django's token. Nothing is stored.
        let saving = Saving()
        await saving.save(URL(string: "https://lowtech.example/nowhere"), then: {})
        #expect(saving.stage == .failed("The page's server could not be reached."))
        #expect(saving.address == "https://lowtech.example/nowhere")

        // Signed out, the same link is refused, and it says what to do.
        _ = try? await api.accountApiSignOut()
        forget()
        let after = Saving()
        await after.save(URL(string: "https://lowtech.example/nowhere"), then: {})
        #expect(after.stage == .failed("Munim has signed this \(thisDevice) out. Open the app and sign in."))
        Handoff.clear()
    }

    @Test func theSignInLeftForTheShareExtensionIsReadBackAndTakenAway() {
        Handoff.clear()
        #expect(Handoff.read() == nil)
        let kept = Handoff.Kept(server: URL(string: "https://munim.example.com")!, cookies: ["sessionid": "made-up", "csrftoken": "made-up-too"])
        Handoff.keep(kept)
        #expect(Handoff.read() == kept)
        // Kept again, the newer one is what is read.
        var newer = kept
        newer.cookies["sessionid"] = "another"
        Handoff.keep(newer)
        #expect(Handoff.read() == newer)
        Handoff.clear()
        #expect(Handoff.read() == nil)
    }

    /// An app killed a moment after signing in has lost its cookie, and takes it back.
    @Test func aSignInThatWasNotYetWrittenToDiskIsTakenBackFromTheKeychain() throws {
        let server = try #require(URL(string: "https://lost.example.com"))
        let cookies = HTTPCookieStorage.shared
        func held() -> [String: String] {
            Dictionary((cookies.cookies(for: server) ?? []).map { ($0.name, $0.value) }) { $1 }
        }
        cookies.cookies(for: server)?.forEach(cookies.deleteCookie)
        Handoff.keep(.init(server: server, cookies: ["sessionid": "kept", "csrftoken": "kept-too"]))

        // Another Munim's sign-in is not put anywhere.
        Handoff.restore(for: try #require(URL(string: "https://other.example.com")))
        #expect(held().isEmpty)
        // What is missing comes back, and what is there is left as it is.
        cookies.setCookie(try #require(HTTPCookie(properties: [.name: "csrftoken", .value: "newer", .domain: "lost.example.com", .path: "/"])))
        Handoff.restore(for: server)
        #expect(held() == ["sessionid": "kept", "csrftoken": "newer"])
        // Refused with an older one in hand, the app takes the whole of what was kept, and once only.
        cookies.setCookie(try #require(HTTPCookie(properties: [.name: "sessionid", .value: "older", .domain: "lost.example.com", .path: "/"])))
        #expect(Handoff.replace(for: server))
        #expect(held() == ["sessionid": "kept", "csrftoken": "kept-too"])
        #expect(!Handoff.replace(for: server))
        // Signed out, nothing is kept, so nothing comes back.
        cookies.cookies(for: server)?.forEach(cookies.deleteCookie)
        Handoff.clear()
        Handoff.restore(for: server)
        #expect(held().isEmpty)
    }
}

@Suite struct Wire {
    /// What the server really sends for an item: nulls where nothing is set, and a block of each kind.
    @Test func anItemIsReadWithItsNulls() throws {
        let sent = """
        {"id": 7, "tags": ["rust"], "source": "HN", "title": "A title", "origin": "ana", "sub": "3 points", "opening": "", "replies": 1,
         "published_at": "2026-12-03T22:46:45.123456Z", "words": 420, "minutes": 2, "progress": 0.25, "unread": true, "saved_at": null,
         "later_at": "2026-12-03T22:46:45Z", "media": null, "thumb": null, "icon": null, "url": "https://a.example", "contents": [],
         "blocks": [{"type": "paragraph", "spans": [{"text": "Hello", "marks": ["bold"], "href": null}]},
                    {"type": "list", "ordered": false, "items": [[{"text": "one"}]]},
                    {"type": "heading", "level": 2, "spans": []}, {"type": "code", "text": "x"}],
         "comments": [{"who": "ben", "meta": "1h", "depth": 0, "blocks": [], "folded": false}],
         "highlights": [], "found": [], "links": [], "links_pending": false, "described": 0,
         "pages_pending": 1,
         "pages": [{"href": "https://a.example/p", "title": "A page", "site": "a.example",
                    "blocks": [{"type": "paragraph", "spans": [{"text": "Its article"}]}]}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try Dates().decode($0.singleValueContainer().decode(String.self)) }
        let item = try decoder.decode(Api.ItemDetail.self, from: Data(sent.utf8))
        #expect(item.savedAt == nil && item.laterAt != nil && item.media == nil)
        #expect(item.tags == ["rust"])
        #expect(item.blocks.map(\.block).count == 4)
        #expect(item.blocks[0].block == .paragraph([Api.Span(text: "Hello", marks: [.bold])]))
        // A page the item links to comes with its article, as blocks like the item's own.
        #expect(item.pages.map(\.site) == ["a.example"])
        #expect(item.pages[0].blocks.map(\.block) == [.paragraph([Api.Span(text: "Its article")])])

        // An answer that was on its way when the owner changed the item does not undo the change.
        var held = item
        held.savedAt = Date(timeIntervalSince1970: 0)
        held.unread = false
        held.comments[0].folded = true
        let kept = Reader.kept(item, from: held)
        #expect(kept.savedAt == held.savedAt && !kept.unread && kept.comments[0].folded)
        #expect(kept.title == item.title)
    }
}

@Suite @MainActor struct TextSetting {
    @Test func theChoicesAreKeptAndAnythingElseIsTheDesigns() throws {
        let kept = try #require(UserDefaults(suiteName: "munim.tests.text"))
        kept.removePersistentDomain(forName: "munim.tests.text")
        #expect(Look(kept).text == TextLook())

        kept.set("serif", forKey: "munim.text.face")
        kept.set("larger", forKey: "munim.text.size")
        kept.set("not a choice", forKey: "munim.text.spacing")
        let look = Look(kept).text
        #expect(look == TextLook(face: .serif, size: .larger, spacing: .normal, width: .normal))
        #expect(look.size.scale == 1.2)
    }

    @Test func aFaceIsTheFontItSays() {
        #expect(plex(17).familyName == "IBM Plex Sans")
        // The system's serif and the system's own font are neither Plex nor each other.
        let serif = plex(17, face: .serif).fontName, system = plex(17, face: .system).fontName
        #expect(!serif.contains("Plex") && !system.contains("Plex") && serif != system)
        // Code is IBM Plex Mono whatever the text is read in.
        #expect(plex(17, mono: true, face: .serif).familyName == "IBM Plex Mono")
    }
}

@Suite struct Highlighted {
    /// The web's cases (`units.test.ts`).
    @Test func aHighlightIsFoundByItsWordsNoteTagsAndSource() {
        let one = Api.HighlightOut(id: 1, unit: 0, start: 0, end: 4, quote: "Backups you have not restored are wishes.", note: "Test ours in January", createdAt: .now, tags: ["ops"], title: "Running your own server", origin: "Small Web")
        for typed in ["", "  ", "WISHES", "january", "own server", "ops backups", "small"] {
            #expect(hasWords(one, typed), "\(typed)")
        }
        #expect(!hasWords(one, "ops cheese"))
    }
}

@Suite struct Tagging {
    /// As the server keeps a tag (`reader/tags.py`): what is shown until it has answered.
    @Test func aTagIsKeptInLowerCaseWithSingleSpaces() {
        #expect(tidyTag("  Slow   Web ") == "slow web")
        #expect(tidyTag("RUST") == "rust")
        #expect(tidyTag("   ") == "")
        #expect(tidyTag(String(repeating: "x", count: 90)).count == 40)
    }

    /// The web's cases (`queries.test.ts`): a change to one is a change to both.
    @Test func aTagHasOneOfFourColoursAlwaysTheSameForTheSameName() {
        #expect(["a", "b", "c", "d"].map(tagTone) == [1, 2, 3, 0])
        #expect(tagTone("rust") == tagTone("rust"))
    }
}

@Suite struct KeptOnThisIPhone {
    /// In a folder with a space in its name, as the app's own is ("Application Support").
    private func store() -> Kept {
        Kept(folder: URL.temporaryDirectory.appending(path: "kept here \(UUID().uuidString)"))
    }

    @Test func theItemsKeptAreToldFromTheirFilesAndTheStaleOnesDropped() throws {
        let kept = store()
        let items = kept.folder.appending(path: "items")
        try FileManager.default.createDirectory(at: items, withIntermediateDirectories: true)
        for id in [7, 12, 30] { try Data("{}".utf8).write(to: items.appending(path: "\(id).json")) }
        #expect(kept.items == [7, 12, 30])
        // What is in neither list any more is removed.
        kept.drop(except: [12, 99])
        #expect(kept.items == [12])
        kept.clear()
    }

    @Test func whatWaitsIsOneLineForAnItemWithItsLatestMarkAndPlace() {
        let kept = store()
        kept.wait(.init(id: 3, read: true))
        kept.wait(.init(id: 3, progress: 0.4))
        kept.wait(.init(id: 5, progress: 0.1))
        kept.wait(.init(id: 3, progress: 0.6))
        #expect(kept.waiting == [.init(id: 3, read: true, progress: 0.6), .init(id: 5, progress: 0.1)])
        // A later mark takes the earlier one's place; what was sent waits no more.
        kept.wait(.init(id: 3, read: false))
        kept.sent(5)
        #expect(kept.waiting == [.init(id: 3, read: false, progress: 0.6)])
        kept.clear()
    }

    @Test func nothingIsLeftOnceItIsCleared() {
        let kept = store()
        #expect(kept.about == Kept.About() && kept.items.isEmpty && kept.list(later: true) == nil)
        kept.about.open = true
        kept.wait(.init(id: 1, read: true))
        #expect(kept.about.open && kept.size > 0)
        // The owner signed out: with no session that was open, nothing is read with no connection.
        kept.clear()
        #expect(kept.about == Kept.About() && kept.waiting.isEmpty && kept.size == 0)
    }
}

/// A book's text as pages: its places are the server's (`reader/books.py`), in UTF-16 units.
@MainActor @Suite struct BookPages {
    private func span(_ text: String) -> Api.Span { Api.Span(text: text) }

    private func text(_ blocks: [BookBlock]) -> BookText {
        bookText(blocks, look: BookLook(), theme: Theme(), language: "en", width: 320, height: 600, pictures: [:])
    }

    @Test func placesAreUnitsAndLetters() {
        let made = text([
            .block(.heading(level: 2, [span("One")])),
            .block(.image(src: "/x", alt: "A clock")),
            .block(.paragraph([span("It "), span("began 😀.")])),
            .scene,
            .block(.list(ordered: false, [[span("first")], [span("second")]])),
        ])
        #expect(made.units.count == 4)
        // The face counts for two, as it does on the web and on the server.
        #expect(made.before == [0, 3, 15, 20])
        let whole = made.text.string as NSString
        #expect(made.units.map { whole.substring(with: $0) } == ["One", "It began 😀.", "first", "second"])
        for letters in [0, 2, 3, 9, 15, 24] { #expect(made.letters(at: made.index(letters: letters)) == letters) }
        // A picture and a list's mark belong to what comes after them.
        #expect(made.place(at: made.units[0].upperBound + 1) == (1, 0))
        #expect(made.place(at: made.units[2].location - 1) == (2, 0))
        #expect(made.place(at: whole.length) == (3, 6))
        #expect(made.index(unit: 1, char: 3) == made.units[1].location + 3)
    }

    @Test func everyLetterIsOnOnePage() {
        let long = (1...80).map { BookBlock.block(.paragraph([span("Paragraph \($0). " + String(repeating: "Nobody in the house spoke of it. ", count: 9))])) }
        let part = BookPart(text(long), page: CGSize(width: 320, height: 600))
        #expect(part.columns.count > 10)
        #expect(part.ranges.first?.location == 0)
        for (one, next) in zip(part.ranges, part.ranges.dropFirst()) { #expect(NSMaxRange(one) == next.location) }
        #expect(NSMaxRange(part.ranges.last!) == part.text.text.length)
        for n in part.ranges.indices { #expect(part.column(of: part.ranges[n].location) == n) }
    }

    /// The same cases as the web's (`reader/book.test.ts`).
    @Test func whatWasReadIsThePageLeftBehind() {
        let page = 1000..<3000
        #expect(BookMeasure.read(on: page, now: 3000..<5000, pages: true) == 1000..<3000)
        #expect(BookMeasure.read(on: page, now: 2000..<4000, pages: true) == 1000..<2000)
        #expect(BookMeasure.read(on: page, now: 0..<1000, pages: true) == 1000..<1000)
        #expect(BookMeasure.read(on: page, now: 3001..<5000, pages: true) == 1000..<1000)
        #expect(BookMeasure.read(on: page, now: 3400..<4300, pages: false) == 1000..<3400)
        #expect(BookMeasure.read(on: page, now: 90_000..<90_900, pages: false) == 1000..<1000)
    }

    @Test func aHighlightIsWhereItWasMadeOrNowhere() {
        let part = BookPart(text([.block(.heading(level: 2, [span("One")])), .block(.paragraph([span("It began.")])), .block(.paragraph([span("It ended.")]))]), page: CGSize(width: 320, height: 600))
        func made(_ unit: Int, _ start: Int, _ end: Int, to last: Int? = nil) -> Api.HighlightOut {
            Api.HighlightOut(id: 1, unit: unit, start: start, end: end, endUnit: last, quote: "", createdAt: .now, tags: [], bookId: 1, title: "", origin: "")
        }
        let words = part.text.text.string as NSString
        // The part's first unit is the tenth of the book.
        func marked(_ one: Api.HighlightOut) -> [String] { part.highlighted([one], first: 10).map { words.substring(with: $0.range) } }
        #expect(marked(made(11, 3, 8)) == ["began"])
        #expect(marked(made(11, 3, 2, to: 12)) == ["began.", "It"])
        #expect(marked(made(3, 0, 2)).isEmpty && marked(made(40, 0, 2)).isEmpty && marked(made(11, 3, 80)).isEmpty)
        // One that begins before the part is marked in it all the same.
        #expect(marked(made(9, 0, 2, to: 10)) == ["On"])
    }

    @Test func whatIsReadTwiceIsCountedOnce() {
        #expect(BookMeasure.covered([3000..<4000, 0..<1500, 1000..<2000]) == 3000)
        #expect([200, 3000, 1_800_000].map(BookMeasure.inPages) == ["1 page", "2 pages", "1,200 pages"])
    }

    @Test func lengthIsToldInPagesAndTime() {
        #expect([0, 1499, 1500].map(BookMeasure.page) == [1, 1, 2])
        #expect([1, 1500, 1501].map(BookMeasure.pages) == [1, 1, 2])
        #expect([1, 1311 * 8, 1311 * 111, 1311 * 120].map { BookMeasure.time($0) } == ["1 min", "8 min", "1 h 51 min", "2 h"])
    }
}

/// A part of a book in the sitting: the web's cases (`reader/sitting.test.ts`).
@Suite struct BookInASitting {
    private func stop(_ sitting: Int, _ minutes: Int, _ ends: Api.StopOut.EndsPayload) -> Api.StopOut {
        .init(sitting: sitting, minutes: minutes, to: 3000, ends: ends, chapter: ends == .chapter ? "The hall" : "")
    }

    private var offer: Api.BookSitting { .init(id: 9, at: 100, stops: [stop(10, 5, .page), stop(25, 12, .chapter)]) }
    private let all = Sitting.choices(
        begun: [Piece(id: 1, minutes: 14, progress: 0.3), Piece(id: 2, minutes: 11, progress: 0.75)],
        fresh: [Piece(id: 3, minutes: 14, replies: 388), Piece(id: 4, minutes: 3, video: true, sub: "video 12:07", picture: true), Piece(id: 5, minutes: 8, picture: true), Piece(id: 6, minutes: 6)],
        later: [Piece(id: 7, minutes: 9, later: true)]
    )

    @Test func itHasThePartItsLengthAllows() {
        #expect(BookPiece(offer, 5) == nil && BookPiece(nil, 40) == nil)
        let part = BookPiece(offer, 25)
        #expect(part?.says == "To the end of The hall" && part?.minutes == 12 && part?.from == 100 && part?.to == 3000)
        #expect(BookPiece(offer, 10)?.says == "To page 2")
    }

    @Test func theRestFitsBesideIt() {
        let now = Sitting(day: "2026-12-27").lasting(25, all, book: offer)
        #expect(now.plan == [2, 1] && now.book != nil)
        #expect(Sitting.fill((0..<9).map { Piece(id: $0, minutes: 1) }, 60, book: now.book).count == 5)
        #expect(now.swapping(1, all)?.plan == [2, 5])
    }

    @Test func swappedAwayItStaysOutUntilTheShuffleStartsOver() {
        var now = Sitting(day: "2026-12-27").lasting(25, all, book: offer).withoutBook(all)
        #expect(now.plan == [2, 1, 5] && now.book == nil && now.out == true)
        #expect(now.lasting(25, all, book: offer).book == nil)
        for plan in [[3, 7], [4, 6]] {
            now = now.shuffled(all, book: offer)
            #expect(now.plan == plan && now.book == nil)
        }
        now = now.shuffled(all, book: offer)
        #expect(now.book != nil && now.out == nil)
        // With nothing else to read it comes back by itself.
        #expect(Sitting(day: "2026-12-27", minutes: 25).shuffled([], book: offer).book != nil)
    }

    @Test func aSittingKeptBeforeThereWereBooksIsStillRead() throws {
        let kept = Data(#"{"day":"2026-12-27","minutes":30,"plan":[1],"opened":[],"passed":[]}"#.utf8)
        #expect(try JSONDecoder().decode(Sitting.self, from: kept).plan == [1])
    }
}

@MainActor @Suite struct ReadAloud {
    private func text(_ blocks: [BookBlock]) -> BookText {
        bookText(blocks, look: BookLook(), theme: Theme(), language: "en", width: 300, height: 500, pictures: [:])
    }

    @Test func aBookIsSaidSentenceBySentenceWithItsPauses() throws {
        let note = Api.Span(text: "*", to: 40)
        let made = text([
            .block(.heading(level: 1, [.init(text: "The hall")])),
            .block(.paragraph([.init(text: "The clock was slow."), note, .init(text: " Nobody spoke of it. “Is it late?” said Filby.")])),
            .scene,
            .block(.code("let x = 1", lang: "", parts: [])),
            .block(.paragraph([.init(text: "* * *")])),
            .block(.paragraph([.init(text: "Morning came 👨‍👩‍👧 at last.")])),
        ]).spoken(start: 100)
        #expect(made.map(\.line.text) == ["The hall", "The clock was slow.", "Nobody spoke of it.", "“Is it late?” said Filby.", "Morning came 👨‍👩‍👧 at last."])
        // Longest after a heading and between scenes, shorter after a paragraph, shortest between sentences.
        #expect(made.map(\.line.pause) == [1.7, 0.32, 0.32, 1.7, 0.72])
        #expect(made.map(\.line.alone) == [true, false, false, false, false])
        // Its place is counted as the server counts, the note's star with it.
        #expect(made[1].letters == 108)
        #expect(made[2].letters == 108 + 21)
    }

    /// "Read from here" begins with the sentence the words are in, or the first after them.
    @MainActor @Test func chosenWordsLeadToTheirSentence() {
        let lines = ItemReading.lines(title: "On clocks", [
            .paragraph([.init(text: "The clock was slow. Nobody spoke of it.")]),
            .paragraph([.init(text: "Morning came.")]),
        ]).lines
        #expect(ItemReading.letters(in: lines, unit: 0, at: 25) == lines.first { $0.line.text == "Nobody spoke of it." }?.letters)
        #expect(ItemReading.letters(in: lines, unit: 0, at: 3) == lines.first { $0.line.text == "The clock was slow." }?.letters)
        #expect(ItemReading.letters(in: lines, unit: 1, at: 0) == lines.last?.letters)
        #expect(ItemReading.letters(in: lines, unit: 5, at: 0) == nil)
    }

    @Test func eachWordSaidIsFoundOnThePage() throws {
        let part = text([.block(.paragraph([.init(text: "It was"), .init(text: "1", to: 3), .init(text: " very  late 🕰️ indeed.")]))])
        let one = try #require(part.spoken(start: 0).first)
        let whole = part.text.string as NSString
        let words = one.line.text.split(separator: " ").map(String.init)
        #expect(words.count == one.words.count)
        for (word, at) in zip(words, one.words) { #expect(whole.substring(from: at).hasPrefix(word)) }
    }

    /// The same sounds as espeak-ng gave for the recordings the owner chose the voices by.
    @Test func wordsBecomeTheSoundsTheVoiceKnows() throws {
        let sounds = try Sounds(data: #require(Bundle.main.url(forResource: "Voice", withExtension: nil)))
        let said = sounds.said("“That is all right,” said the Psychologist.", .british)
        #expect(said.ids == [14, 81, 43, 62, 16, 102, 68, 16, 156, 76, 158, 54, 16, 123, 156, 43, 102, 62, 3, 15, 16, 61, 156, 86, 46, 16, 81, 83, 16, 61, 43, 102, 53, 156, 71, 54, 83, 46, 147, 157, 102, 61, 62, 4])
        #expect(said.words == [0, 5, 8, 13, 21, 26, 29])
        // A word for each that is written, though it runs small ones together.
        let run = sounds.said("It was one of the two, and 1,250 of them.", .american)
        #expect(run.words.count == 10)
        #expect(run.words == run.words.sorted())
        #expect(sounds.said("", .british).ids.isEmpty)
    }

    /// A second voice garbled what was read, and one still at its sentence when the next began
    /// crashed the app (2026-12-29).
    @Test func twoVoicesAtOnceDoNotDisturbEachOther() throws {
        let data = try #require(Bundle.main.url(forResource: "Voice", withExtension: nil))
        let line = "It was one of the two, and 1,250 of them."
        let first = try Sounds(data: data)
        let british = first.said(line, .british), american = first.said(line, .american)
        #expect(british != american)
        DispatchQueue.concurrentPerform(iterations: 4) { n in
            let own = try? Sounds(data: data)
            for _ in 0..<50 { #expect(own?.said(line, n % 2 == 0 ? .british : .american) == (n % 2 == 0 ? british : american)) }
        }
    }

    @Test func theSleepTimerCountsOnlyWhatIsPlayedAndFadesAtTheEnd() {
        var timer = SleepTimer(.minutes(15))
        #expect(timer.volume == 1)
        let early = timer.played(15 * 60 - 5)
        #expect(!early)
        #expect(timer.volume == 0.5)
        let up = timer.played(5)
        #expect(up)
        #expect(timer.volume == 0)
        // At the end of a chapter there is a pause already: nothing to count or to fade.
        var chapter = SleepTimer(.chapter, chapterEnd: 900)
        #expect(chapter.end == 900 && chapter.volume == 1)
        let counted = chapter.played(9999)
        #expect(!counted)
        var off = SleepTimer()
        let never = off.played(9999)
        #expect(!never && off.volume == 1 && off.end == nil)
    }

    @Test func anItemIsReadWithoutItsCodeAndAddresses() {
        let made = ItemReading.lines(title: "A year of feeds", [
            .paragraph([.init(text: "See "), .init(text: "https://example.com/a", href: "https://example.com/a"), .init(text: " for more."), .init(text: "[1]", to: 9), .init(text: " It is long.")]),
            .code("let x = 1"),
            .heading(level: 2, [.init(text: "What broke")]),
            .table(head: true, rows: [[[.init(text: "Name")], [.init(text: "Size")]]]),
            .list(ordered: false, [[.init(text: "One thing.")], [.init(text: "Another.")]]),
        ])
        #expect(made.lines.map(\.line.text) == ["A year of feeds", "See for more.", "It is long.", "What broke", "One thing.", "Another."])
        // The title is no unit; the table's two cells are passed over but counted.
        #expect(made.lines.map(\.unit) == [-1, 0, 0, 1, 4, 5])
        #expect(made.lines.map(\.line.pause) == [1.7, 0.32, 0.72, 1, 0.72, 0.72])
        #expect(made.lines[3].letters == 15 + 50)
        #expect(made.letters == 15 + 50 + 10 + 8 + 10 + 8)
    }

    /// The web's rule (`parts` in `Discover.tsx`).
    @Test func whatWasFoundIsAPathWithLaterLooksFirst() {
        func piece(_ title: String, _ group: Api.Piece.GroupPayload, _ asked: String = "") -> Api.Piece {
            .init(url: title, title: title, site: "", minutes: 5, date: "", feed: "", group: group, asked: asked, why: "")
        }
        let parts = path(of: [piece("e", .week), piece("d", .more, "Newer"), piece("a", .start), piece("c", .other), piece("b", .start)])
        #expect(parts.map(\.name) == ["New this week", "Newer", "Start here", "Another view"])
        #expect(parts[2].pieces.map(\.title) == ["a", "b"])
    }

    @Test func aLongQuestionAboutWordsIsCutShort() {
        #expect(meaning(of: "sanguine") == "What does “sanguine” mean here?")
        #expect(meaning(of: String(repeating: "a", count: 200)).count == 120 + "What does “…” mean here?".count)
    }

    /// What lies on the page while the Pencil writes is a hand; a finger later is a finger.
    @Test func aHandIsToldFromAFinger() {
        #expect(PalmGuard.isPalm(radius: 12, since: 0.2))
        #expect(PalmGuard.isPalm(radius: 70, since: 60))
        #expect(!PalmGuard.isPalm(radius: 24, since: 60))
    }

    /// Against the test server, if it runs: a file really arrives there. It once came empty, since
    /// the form said no length (2026-12-28). A file that is no book is refused for what is in it.
    @Test func aBookFileArrivesAtTheServer() async throws {
        let server = URL(string: "http://localhost:8001")!
        guard (try? await client(for: server).munimApiHealth().ok) != nil else { return }
        let kept = try #require(UserDefaults(suiteName: "munim.tests.books"))
        kept.set(server.absoluteString, forKey: "munim.server")
        let session = Session(kept)
        _ = try await session.api?.accountApiSession().ok
        _ = try await session.api?.accountApiSignIn(body: .json(.init(passphrase: "four unrelated words"))).ok
        let file = URL.temporaryDirectory.appending(path: "no book.epub")
        try Data("not a book".utf8).write(to: file)
        do {
            _ = try await Reader(session: session).addBook(file)
            Issue.record("it was taken")
        } catch { #expect(reason(error).hasPrefix("This file is not a book Munim can read")) }
    }

    /// Each page is a text of its own on screen, so that words can be chosen on any of them, and
    /// must have the very lines the part was laid out with: else a word is lost between two pages.
    @Test(arguments: [CGSize(width: 340, height: 560), CGSize(width: 233, height: 301), CGSize(width: 470, height: 870)])
    func aPageAloneIsThePageItWas(_ size: CGSize) {
        let say = "The eddying clock was slow, and nobody in the uncomfortably extraordinary house spoke of it; the day went on as days do, incontrovertibly. "
        var blocks: [BookBlock] = [.block(.heading(level: 1, [.init(text: "The hall")]))]
        for n in 1..<40 {
            blocks.append(.block(.paragraph([.init(text: String(repeating: say, count: n % 5 + 1))])))
            if n % 7 == 0 { blocks.append(.scene) }
            if n % 9 == 0 { blocks.append(.block(.heading(level: 2, [.init(text: "Part \(n), in which the clock is wound")]))) }
            if n % 11 == 0 { blocks.append(.block(.quote([.init(text: say + say)]))) }
            if n % 13 == 0 { blocks.append(.block(.list(ordered: true, [[.init(text: say)], [.init(text: "Short.")]]))) }
        }
        let part = BookPart(bookText(blocks, look: BookLook(), theme: Theme(), language: "en", width: size.width, height: size.height, pictures: [:]), page: size)
        #expect(part.columns.count > 5)
        for n in part.columns.indices {
            let (storage, column) = part.alone(n)
            let (was, now) = (part.lines(of: n), BookPart.lines(column.layoutManager!, column, base: part.ranges[n].location))
            #expect(was.map(\.range) == now.map(\.range), "the words of page \(n)")
            for (a, b) in zip(was, now) { #expect(abs(a.rect.minX - b.rect.minX) < 0.5 && abs(a.rect.minY - b.rect.minY) < 0.5, "a line of page \(n): \(a.rect) \(b.rect)") }
            _ = storage
        }
    }

    @Test func aCallGivenUpIsNotALostConnection() {
        #expect(unreached(URLError(.notConnectedToInternet)))
        #expect(!unreached(URLError(.cancelled)) && !unreached(CancellationError()))
        #expect(!unreached(Refused(status: 404, detail: "")))
    }

    @Test func whatIsHeardIsOneStretchUntilTheVoiceGoesElsewhere() {
        var heard = Heard()
        var on = heard.said(100..<160)
        #expect(on && heard.letters == 100..<160)
        on = heard.said(161..<220)
        #expect(on && heard.letters == 100..<220)
        // The same again, slower: nothing is counted twice.
        on = heard.said(161..<220)
        #expect(on && heard.letters == 100..<220)
        on = heard.said(9000..<9100)
        #expect(!on && heard.letters == 100..<220)
        on = heard.said(10..<50)
        #expect(!on)
    }

    /// Only where the voices were downloaded: they are too big to be here for every run.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: VoiceFiles.folder.appending(path: "voices/bf_isabella.json").path)))
    func theVoiceJoinsShortSentencesAndPartsLongOnes() async throws {
        let voice = try Voice()
        let short = ["“That is all right,” said the Psychologist.", "“There I object,” said Filby.", "“So most people think.", "But wait a moment."].map { Utterance(text: $0, pause: 0.32) }
        let made = try await voice.say(short, as: .isabella, speed: 1)
        #expect(made.count == 4)
        for (sound, line) in zip(made, short) {
            #expect(sound.words.count == line.text.split(separator: " ").count)
            #expect(sound.words == sound.words.sorted())
            #expect((0.8...4).contains(sound.seconds), "\(line.text) took \(sound.seconds) s")
            // It ends in the quiet that was asked for.
            #expect(sound.samples.suffix(7000).allSatisfy { abs($0) < 0.02 })
        }
        let long = Array(repeating: "and the day went on as days do, with the doors open and the kettle on,", count: 8).joined(separator: " ")
        let one = try await voice.say([Utterance(text: long, pause: 0.7)], as: .george, speed: 0.7)
        #expect(one.count == 1)
        #expect(one[0].words.count == long.split(separator: " ").count)
        #expect(one[0].seconds > 25)
        #expect(try await voice.say([Utterance(text: "…", pause: 0.5)], as: .heart, speed: 2).count == 1)
    }
}
