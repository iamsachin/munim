import Foundation

/// A highlight where it is marked: the characters, which highlight it is, how it is marked and
/// drawn, and how its note was made if it has one.
struct Marked: Equatable {
    var range: Range<Int>
    var id: Int
    var kind = MarkKind.highlight
    var strokes: [Api.Stroke] = []
    var how: NoteHow?
    var tint = Tint.amber
}

extension Marked {
    /// `last` is whether its words end here: its note is told of once, there.
    init(_ place: Api.HighlightPlace, at range: Range<Int>, last: Bool = true) {
        self.init(range: range, id: place.id, kind: place.mark, strokes: place.strokes ?? [], how: place.noted && last ? place.made : nil, tint: place.tint)
    }
}

/// What to mark in one unit of text: the owner's highlights, and what a search matched. Places
/// are counted as the web app and the server count them, in UTF-16 units from the unit's start.
struct Marks: Equatable {
    var marked: [Marked] = []
    var found: [Range<Int>] = []
    /// What a model said of passages in it, when the owner asked if it is worth reading.
    var judged: [Judged] = []
    /// What was checked against the web in it.
    var checked: [Checked] = []
}

/// The units of some blocks, in reading order: each paragraph, heading, paragraph of a quotation
/// and list item is one; code, pictures and videos are none. A highlight is stored as a unit's
/// number and the characters within it (the web app's reader/units.ts is the same rule).
func unitsOf(_ blocks: [Block]) -> [[Api.Span]] {
    blocks.flatMap { block -> [[Api.Span]] in
        switch block {
        case .paragraph(let spans), .heading(_, let spans), .quote(let spans): [spans]
        case .list(_, let items): items
        case .table(_, let rows): rows.flatMap { $0 }
        case .code, .image, .video: []
        }
    }
}

extension Api.HighlightPlace {
    var tint: Tint { colour.flatMap { Tint(rawValue: $0.rawValue) } ?? .amber }
    var passage: Passage { Passage(reply: reply, unit: unit, start: start, end: end, endUnit: endUnit, quote: quote) }
}

extension Passage {
    /// The characters of a unit it has where it was made, if they are still its words (the web's
    /// `rangeIn`, `reader/units.ts`).
    func range(in unit: Int, _ text: NSString) -> Range<Int>? {
        let last = endUnit ?? self.unit
        guard unit >= self.unit, unit <= last else { return nil }
        let (from, to) = (unit == self.unit ? start : 0, unit == last ? end : text.length)
        guard from >= 0, from < to, to <= text.length else { return nil }
        let words = text.substring(with: NSRange(location: from, length: to - from))
        return (last == self.unit ? words == quote : quote.contains(words)) ? from..<to : nil
    }
}

/// Where a passage is now, a piece for each unit it is in: where it was made, or if the text has
/// changed since, wherever its words are (the web's `locate`).
func locate(_ texts: [[NSString]], _ passage: Passage) -> [(part: Int, unit: Int, range: Range<Int>)] {
    let part = passage.reply.map { $0 + 1 } ?? 0
    let last = passage.endUnit ?? passage.unit
    if texts.indices.contains(part), passage.unit >= 0, passage.unit <= last, last < texts[part].count {
        let made = (passage.unit...last).map { ($0, passage.range(in: $0, texts[part][$0])) }
        if made.first?.1 != nil, made.last?.1 != nil { return made.compactMap { unit, range in range.map { (part, unit, $0) } } }
    }
    let words = passage.quote.lowercased()
    for (p, units) in texts.enumerated() {
        let found = (units.map { $0 as String }.joined(separator: "\n").lowercased() as NSString).range(of: words)
        if found.location == NSNotFound { continue }
        var at = 0
        return units.enumerated().compactMap { unit, text in
            let (from, to) = (max(found.location - at, 0), min(found.location + found.length - at, text.length))
            at += text.length + 1
            return from < to ? (p, unit, from..<to) : nil
        }
    }
    return []
}

/// What to mark, for every unit of every part of an item. The parts are its own text, then each
/// reply in turn.
///
/// A highlight is marked where it was made if those characters are still its words. If the text
/// has changed since, it is found again by its words, wherever they now are. What a search
/// matched is marked in every part, the replies too. Words the item was opened at (`cited`) are
/// marked as a match is.
func marksFor(parts: [[Block]], highlights: [Api.HighlightPlace], found: [[String]], cited: (reply: Int?, quote: String)? = nil, facts: [Api.FactOut] = [], open: Int? = nil) -> [[Marks]] {
    let texts = parts.map { unitsOf($0).map { $0.map(\.text).joined() as NSString } }
    var marks = texts.map { $0.map { _ in Marks() } }

    // A drawing on a picture is on no words.
    for highlight in highlights where highlight.mark != .picture {
        let at = locate(texts, highlight.passage)
        for (n, piece) in at.enumerated() {
            marks[piece.part][piece.unit].marked.append(Marked(highlight, at: piece.range, last: n == at.count - 1))
        }
    }
    for fact in facts {
        let at = locate(texts, Passage(reply: fact.reply, unit: fact.unit, start: fact.start, end: fact.end, endUnit: fact.endUnit, quote: fact.quote))
        for (n, piece) in at.enumerated() {
            marks[piece.part][piece.unit].checked.append(Checked(range: piece.range, fact: fact, open: fact.id == open, first: n == 0, last: n == at.count - 1))
        }
    }

    // The search looks in the replies as well as the item's own text: all the units as one
    // list, then each range given back to its own unit.
    let ranges = findMatches(texts.flatMap { $0 }, found)
    var n = 0
    for p in marks.indices {
        for u in marks[p].indices {
            marks[p][u].found = ranges[n]
            n += 1
        }
    }

    // Words the item was opened at, from a citation: marked as a match is, wherever they are.
    if let cited, !cited.quote.isEmpty {
        let words = cited.quote.lowercased()
        // Looked for where they are said to be, then everywhere: replies move as a discussion grows.
        look: for p in [cited.reply.map { $0 + 1 } ?? 0] + Array(texts.indices) where texts.indices.contains(p) {
            for (u, text) in texts[p].enumerated() {
                let at = (text.lowercased as NSString).range(of: words)
                if at.location == NSNotFound { continue }
                marks[p][u].found.append(at.location..<(at.location + at.length))
                break look
            }
        }
    }
    return marks
}

/// For each text, the places to mark for a search. The server says which of the item's words
/// match each word searched for; this finds them. If the words appear together, in order,
/// anywhere in the texts, only those places are marked; if nowhere together, every one of them
/// is marked wherever it is (the web app's reader/found.ts).
func findMatches(_ texts: [NSString], _ found: [[String]]) -> [[Range<Int>]] {
    let forms = found.map(Set.init)
    let none = texts.map { _ in [Range<Int>]() }
    guard !forms.isEmpty, let word = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}]+") else { return none }

    let tokens = texts.map { text in
        word.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map {
            (word: text.substring(with: $0.range).lowercased(), at: $0.range.location, length: $0.range.length)
        }
    }
    let together = tokens.map { list -> [Range<Int>] in
        var ranges: [Range<Int>] = []
        var i = 0
        while i + forms.count <= list.count {
            if forms.indices.allSatisfy({ forms[$0].contains(list[i + $0].word) }) {
                let last = list[i + forms.count - 1]
                ranges.append(list[i].at..<(last.at + last.length))
                i += forms.count
            } else {
                i += 1
            }
        }
        return ranges
    }
    if together.contains(where: { !$0.isEmpty }) { return together }

    let any = Set(found.joined())
    return tokens.map { list in list.filter { any.contains($0.word) }.map { $0.at..<($0.at + $0.length) } }
}
