import NaturalLanguage
import SwiftUI

/// Something the voice can read: an open book or an item. It gives its sentences in order, and
/// shows on its own screen, if that is up, where the voice is.
@MainActor protocol Sayable: AnyObject {
    /// Where it is opened again from the small player.
    var home: Home { get }
    var title: String { get }
    /// The language it says it is in, if it says.
    var language: String { get }
    var cover: URL? { get }
    /// What its speed is kept under: a book has its own, and all items share one.
    var speedKey: String { get }
    /// "chapter", "article": what the time left is told of.
    var stretch: String { get }
    /// The letters before what is on its screen now: where listening begins.
    var begins: Int { get }
    var parts: Int { get }
    /// While it is read aloud, its pages are heard and not read.
    var heard: Bool { get set }
    /// Called when the owner goes elsewhere in it by themselves.
    var looked: (() -> Void)? { get set }

    func part(at letters: Int) -> Int
    func spoken(_ part: Int) async throws -> [Spoken]
    /// The chapter so many letters are in, or the whole of an item.
    func chapter(at letters: Int) -> (name: String, start: Int, end: Int)
    /// The voice has come to a word. `show` is false with the screen off, `turn` once the owner
    /// looks elsewhere.
    func hear(_ part: Int, _ spoken: Spoken, word: Int?, show: Bool, turn: Bool)
    /// The voice has stopped: its marks go.
    func hush()
    /// It rests: the place is told at once.
    func rest()
    func count(_ heard: Heard) async
}

enum Home: Hashable { case book(Int), item(Int) }

/// A stretch that was read aloud, for the owner's reading.
struct Heard: Equatable {
    var seconds = 0.0
    var letters: Range<Int>?
    var speed = 1.0

    /// Adds a sentence that was said to its end. False if it does not go on from the last one:
    /// what there is so far is then a stretch of its own.
    mutating func said(_ sentence: Range<Int>) -> Bool {
        guard let letters else {
            self.letters = sentence
            return true
        }
        // A little is passed over between two sentences: a line's end, a note's mark, a picture.
        guard sentence.lowerBound >= letters.lowerBound, sentence.lowerBound - letters.upperBound < 200 else { return false }
        self.letters = letters.lowerBound..<max(letters.upperBound, sentence.upperBound)
        return true
    }
}

/// An item as the voice reads it: its title, then its own text. Code, tables, pictures and
/// addresses are passed over, and so is the discussion.
@MainActor final class ItemReading: Sayable {
    let id: Int
    let title: String
    /// Its own words say which it is: the few hundred first are enough.
    lazy var language = NLLanguageRecognizer.dominantLanguage(for: String(lines.map(\.line.text).joined(separator: " ").prefix(1200)))?.rawValue ?? ""
    var home: Home { .item(id) }
    var cover: URL? { nil }
    var speedKey: String { "articles" }
    var stretch: String { "article" }
    let parts = 1
    var heard = false
    var looked: (() -> Void)?

    /// Worked out once it is wanted: most items are never read aloud.
    private lazy var made = Self.lines(title: title, blocks)
    private var lines: [Spoken] { made.lines }
    private var letters: Int { made.letters }
    private let blocks: [Block]
    private let reader: Reader
    /// The units that are drawn, by number.
    private var views: [Int: Weakly] = [:]
    private var now: Spoken?
    private var said: (unit: Int, sentence: Range<Int>, word: Range<Int>?)?
    private var telling: Task<Void, Never>?
    private var share = 0.0

    private struct Weakly { weak var view: MarkedText? }

    init(_ item: Api.ItemDetail, reader: Reader) {
        (id, title, blocks, self.reader) = (item.id, item.title, item.blocks.map(\.block), reader)
    }

    /// From the first line on the screen, or from the title if the text's beginning is there.
    var begins: Int {
        for (unit, held) in views.sorted(by: { $0.key < $1.key }) {
            guard let view = held.view, view.window != nil, let scroll = view.superview?.closest(UIScrollView.self) else { continue }
            let top = scroll.contentOffset.y + scroll.adjustedContentInset.top
            let place = view.convert(view.bounds, to: scroll)
            guard place.maxY > top + 12 else { continue }
            if unit == 0, place.minY >= top { return 0 }
            // The sentence whose end is the first to be seen.
            let own = lines.filter { $0.unit == unit }
            let first = own.first { one in (view.boxes(of: Range(one.range)!).last.map { view.convert($0, to: scroll).midY } ?? 0) > top }
            if let line = first ?? lines.first(where: { $0.unit >= unit }) { return line.letters }
        }
        return 0
    }

    /// The sentence that some words are in, or the first after them that is read.
    func letters(unit: Int, at start: Int) -> Int? { Self.letters(in: lines, unit: unit, at: start) }

    static func letters(in lines: [Spoken], unit: Int, at start: Int) -> Int? {
        (lines.last { $0.unit == unit && $0.range.location <= start } ?? lines.first { $0.unit >= unit })?.letters
    }

    /// Whether there is anything to read in an item. What came from X never goes to a model, not
    /// even one on this device, and a video says its own words.
    static func can(_ item: Api.ItemDetail) -> Bool {
        item.source != .x && item.media != .video && unitsOf(item.blocks.map(\.block)).contains { $0.contains { $0.text.contains(where: \.isLetter) } }
    }

    static func lines(title: String, _ blocks: [Block]) -> (lines: [Spoken], letters: Int) {
        // The title belongs to no unit.
        var out = sentences(of: title as NSString).map { Spoken(line: Utterance(text: $0.text, pause: 1.7, alone: true), unit: -1, range: $0.range, words: $0.words, letters: 0) }
        var unit = 0, letters = (title as NSString).length
        for block in blocks {
            var heading = false, table = false
            if case .heading = block { heading = true }
            if case .table = block { table = true }
            for spans in unitsOf([block]) {
                defer { unit += 1 }
                let own = spans.map(\.text).joined() as NSString
                defer { letters += own.length }
                guard !table else { continue }
                var silent = IndexSet(), at = 0
                for span in spans {
                    let long = (span.text as NSString).length
                    let mark = span.to != nil && long <= 5 && !span.text.contains(where: \.isLetter)
                    if mark || span.href.map({ isBare(span.text, href: $0) }) == true { silent.insert(integersIn: at..<at + long) }
                    at += long
                }
                var said = sentences(of: own, without: silent).map { Spoken(line: Utterance(text: $0.text, pause: 0.32, alone: heading), unit: unit, range: $0.range, words: $0.words, letters: letters + $0.range.location) }
                guard !said.isEmpty else { continue }
                said[said.count - 1].line.pause = heading ? 1 : 0.72
                out += said
            }
        }
        return (out, letters)
    }

    func part(at _: Int) -> Int { 0 }
    func spoken(_: Int) async throws -> [Spoken] { lines }
    func chapter(at _: Int) -> (name: String, start: Int, end: Int) { ("", 0, letters) }

    func placed(_ unit: Int, _ view: MarkedText) {
        views[unit] = Weakly(view: view)
        if said?.unit == unit { view.said = said.map { ($0.sentence, $0.word) } }
    }

    func hear(_: Int, _ spoken: Spoken, word: Int?, show: Bool, turn: Bool) {
        share = Double(spoken.letters) / Double(max(1, letters))
        guard show else { return tellSoon() }
        let another = now != spoken
        now = spoken
        let sentence = Range(spoken.range)!
        var part: Range<Int>?
        if let word, spoken.words.indices.contains(word) {
            // To the next word, less the space before it.
            let end = spoken.words.indices.contains(word + 1) ? spoken.words[word + 1] - 1 : sentence.upperBound
            part = spoken.words[word]..<max(spoken.words[word] + 1, end)
        }
        if let was = said?.unit, was != spoken.unit { views[was]?.view?.said = nil }
        said = (spoken.unit, sentence, part)
        guard let view = views[spoken.unit]?.view else { return }
        view.said = (sentence, part)
        if turn, let part { bring(part, in: view, quick: !another) }
    }

    /// Scrolls so that the line that is read stands in the upper half, once it nears the foot.
    private func bring(_ word: Range<Int>, in view: MarkedText, quick _: Bool) {
        guard let scroll = view.superview?.closest(UIScrollView.self), !scroll.isTracking, !scroll.isDecelerating, let box = view.boxes(of: word).first else { return }
        let line = view.convert(box, to: scroll)
        let (top, foot) = (scroll.contentOffset.y + scroll.adjustedContentInset.top, scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset.bottom)
        guard line.minY < top + 8 || line.maxY > foot - 60 else { return }
        let most = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        let to = min(most, max(-scroll.adjustedContentInset.top, line.minY - scroll.adjustedContentInset.top - (foot - top) * 0.25))
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: to), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func hush() {
        if let said { views[said.unit]?.view?.said = nil }
        (said, now) = (nil, nil)
    }

    /// With its screen up, scrolling tells the place. With none, the voice does, now and then.
    private func tellSoon() {
        guard telling == nil else { return }
        telling = Task {
            try? await Task.sleep(for: .seconds(20))
            telling = nil
            if heard { await reader.note(id, progress: share) }
        }
    }

    func rest() {}
    /// The figures of the owner's reading are of books.
    func count(_: Heard) async {}
}

extension EnvironmentValues {
    /// The item that is read aloud, on its own screen: its units tell it where they are drawn.
    @Entry var readAloud: ItemReading?
}
