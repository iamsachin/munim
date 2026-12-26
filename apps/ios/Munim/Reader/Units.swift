import Foundation

/// A highlight where it is marked: the characters, which highlight it is, how it is marked and
/// drawn, and how its note was made if it has one.
struct Marked: Equatable {
    var range: Range<Int>
    var id: Int
    var kind = MarkKind.highlight
    var strokes: [Api.Stroke] = []
    var how: NoteHow?
}

extension Marked {
    init(_ place: Api.HighlightPlace, at range: Range<Int>) {
        self.init(range: range, id: place.id, kind: place.mark, strokes: place.strokes ?? [], how: place.noted ? place.made : nil)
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

    /// The part and unit some words are in now, and where in it.
    func locate(_ reply: Int?, _ unit: Int, _ start: Int, _ end: Int, _ quote: String) -> (Int, Int, Range<Int>)? {
        let part = reply.map { $0 + 1 } ?? 0
        if texts.indices.contains(part), texts[part].indices.contains(unit), start >= 0, start < end, end <= texts[part][unit].length,
           texts[part][unit].substring(with: NSRange(location: start, length: end - start)) == quote
        {
            return (part, unit, start..<end)
        }
        let words = quote.lowercased()
        for (p, units) in texts.enumerated() {
            for (u, text) in units.enumerated() {
                let at = (text.lowercased as NSString).range(of: words)
                if at.location != NSNotFound { return (p, u, at.location..<(at.location + (quote as NSString).length)) }
            }
        }
        return nil
    }
    // A drawing on a picture is on no words.
    for highlight in highlights where highlight.mark != .picture {
        guard let (p, u, range) = locate(highlight.reply, highlight.unit, highlight.start, highlight.end, highlight.quote) else { continue }
        marks[p][u].marked.append(Marked(highlight, at: range))
    }
    for fact in facts {
        guard let (p, u, range) = locate(fact.reply, fact.unit, fact.start, fact.end, fact.quote) else { continue }
        marks[p][u].checked.append(Checked(range: range, fact: fact, open: fact.id == open))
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
