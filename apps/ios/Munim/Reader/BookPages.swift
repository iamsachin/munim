import NaturalLanguage
import SwiftUI
import UIKit

/// What a part of a book is made of: the blocks an item has, and the gap between two scenes.
enum BookBlock {
    case block(Block)
    case scene
}

extension Api.PartText {
    var drawn: [BookBlock] {
        blocks.map { block in
            switch block {
            case .paragraph(let it): .block(.paragraph(it.spans))
            case .heading(let it): .block(.heading(level: it.level.rawValue, it.spans))
            case .quote(let it): .block(.quote(it.spans))
            case .list(let it): .block(.list(ordered: it.ordered, it.items))
            case .table(let it): .block(.table(head: it.head, rows: it.rows))
            case .code(let it): .block(.code(it.text, lang: it.lang ?? "", parts: it.parts ?? []))
            case .image(let it): .block(.image(src: it.src, alt: it.alt))
            case ._break: .scene
            }
        }
    }
}

/// A part of a book as one text, and where in it each of the part's units is. Places are counted
/// as the server counts them: a unit of the whole book, a character in it, and the letters
/// before that, in UTF-16 units, which are also what the text itself is counted in.
struct BookText {
    let text: NSMutableAttributedString
    /// Where each unit is in `text`, in order.
    let units: [NSRange]
    /// The letters of the part before each unit.
    let before: [Int]
    /// The units that are headings, and those a gap between two scenes comes after.
    var headings: Set<Int> = []
    var scenes: Set<Int> = []

    /// The unit within the part, and the character in it, that a place in the text is at. What is
    /// between two units (a line's end, a list's mark, a picture) belongs to the one after it.
    func place(at index: Int) -> (unit: Int, char: Int) {
        guard let last = units.indices.last else { return (0, 0) }
        for (n, range) in units.enumerated() where index < NSMaxRange(range) || (index <= range.location) {
            return (n, max(0, index - range.location))
        }
        return (last, units[last].length)
    }

    /// The letters of the part before a place in the text.
    func letters(at index: Int) -> Int {
        guard !units.isEmpty else { return 0 }
        let (unit, char) = place(at: index)
        return before[unit] + char
    }

    /// Where in the text so many letters of the part are.
    func index(letters: Int) -> Int {
        guard let n = before.lastIndex(where: { $0 <= max(0, letters) }) else { return 0 }
        // A unit with nothing in it begins where the one after it does.
        return units[n].location + min(units[n].length, letters - before[n])
    }

    func index(unit: Int, char: Int) -> Int {
        guard !units.isEmpty else { return 0 }
        let range = units[min(max(0, unit), units.count - 1)]
        return range.location + min(max(0, char), range.length)
    }
}

/// A sentence of a book as it is read aloud, and where on its pages it is.
struct Spoken: Equatable, Sendable {
    var line: Utterance
    /// The unit of the part it is in.
    var unit: Int
    /// Where in the part's text it is, and where each of its words begins there. For an item,
    /// whose units are drawn apart, where in the unit.
    var range: NSRange
    var words: [Int]
    /// The letters of the book before it.
    var letters: Int
}

/// The sentences of one unit of text as they are said: the words, where the sentence is and where
/// each word begins. `without` are characters that are not said, such as the mark of a note.
func sentences(of own: NSString, without notes: IndexSet = []) -> [(text: String, range: NSRange, words: [Int])] {
    let text = own as String
    let cutter = NLTokenizer(unit: .sentence)
    cutter.string = text
    var places: [NSRange] = []
    for token in cutter.tokens(for: text.startIndex..<text.endIndex) {
        // “Is it late?” said Filby: what goes on with a small letter is the same sentence.
        if text[token].first(where: \.isLetter)?.isLowercase == true, let last = places.popLast() {
            places.append(NSUnionRange(last, NSRange(token, in: text)))
        } else {
            places.append(NSRange(token, in: text))
        }
    }
    return places.compactMap { place in
        var words: [String] = [], begins: [Int] = [], word = "", end = place.location
        var next = place.location
        while next < NSMaxRange(place) {
            let at = next, one = own.substring(with: own.rangeOfComposedCharacterSequence(at: at))
            next += (one as NSString).length
            let gap = one.allSatisfy(\.isWhitespace)
            if gap || notes.contains(at) {
                if gap, !word.isEmpty { words.append(word); word = "" }
                continue
            }
            if word.isEmpty { begins.append(at) }
            word += one
            end = next
        }
        if !word.isEmpty { words.append(word) }
        guard words.contains(where: { $0.contains { $0.isLetter || $0.isNumber } }), let first = begins.first else { return nil }
        return (words.joined(separator: " "), NSRange(location: first, length: end - first), begins)
    }
}

extension BookText {
    /// The part's sentences in order, with the quiet after each: a third of a second, longer after
    /// a paragraph, longest after a heading and between two scenes (the owner's choice, by ear).
    /// Code, pictures and the marks of notes are not said.
    func spoken(start: Int) -> [Spoken] {
        let whole = text.string as NSString
        var out: [Spoken] = []
        for (n, unit) in units.enumerated() where unit.length > 0 {
            var notes = IndexSet()
            text.enumerateAttribute(.link, in: unit) { link, range, _ in
                // A star or a number that leads to a note, and not the name of a chapter.
                let words = whole.substring(with: range).trimmingCharacters(in: .whitespaces)
                if (link as? URL)?.scheme == "munim-place", words.count <= 5, !words.contains(where: \.isLetter) { notes.insert(integersIn: Range(range)!) }
            }
            let own = whole.substring(with: unit) as NSString
            var said = sentences(of: own, without: IndexSet(notes.map { $0 - unit.location })).map { one in
                Spoken(line: Utterance(text: one.text, pause: 0.32), unit: n, range: NSRange(location: unit.location + one.range.location, length: one.range.length), words: one.words.map { $0 + unit.location }, letters: start + before[n] + one.range.location)
            }
            guard !said.isEmpty else { continue }
            let heading = headings.contains(n)
            said[said.count - 1].line.pause = heading || scenes.contains(n) ? 1.7 : 0.72
            if heading { for k in said.indices { said[k].line.alone = true } }
            out += said
        }
        return out
    }
}

/// Puts a part's blocks together as one text in the owner's way of setting it.
@MainActor func bookText(_ blocks: [BookBlock], look: BookLook, theme: Theme, language: String, width: CGFloat, height: CGFloat, pictures: [String: UIImage]) -> BookText {
    let text = NSMutableAttributedString()
    var units: [NSRange] = [], before: [Int] = []
    var headings: Set<Int> = [], scenes: Set<Int> = []
    var letters = 0
    let size = 19 * look.size.scale
    let body = plex(size, face: look.face)
    let ink = UIColor(theme.ink)

    func style(_ change: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.18 + look.spacing.lead
        style.hyphenationFactor = 0.9
        style.lineBreakStrategy = .pushOut
        change(style)
        return style
    }
    /// The words of one unit, which is noted, with the look of each run.
    func unit(_ spans: [Api.Span], size own: CGFloat? = nil, bold: Bool = false, _ style: NSParagraphStyle) {
        let start = text.length
        for span in spans {
            let marked = span.marks ?? []
            let code = marked.contains(.code)
            var look: [NSAttributedString.Key: Any] = [
                .font: plex(own ?? size, bold: bold || marked.contains(.bold), italic: marked.contains(.italic), mono: code, face: look.face),
                .foregroundColor: ink, .paragraphStyle: style,
            ]
            if !language.isEmpty { look[.languageIdentifier] = language }
            // A note, the way back from it, another chapter; or a page on the web.
            if let to = span.to { look[.link] = URL(string: "munim-place:\(to)") } else if let href = span.href, let url = URL(string: href) { look[.link] = url }
            text.append(NSAttributedString(string: span.text, attributes: look))
        }
        units.append(NSRange(location: start, length: text.length - start))
        before.append(letters)
        letters += text.length - start
    }
    func more(_ words: String, _ style: NSParagraphStyle) {
        text.append(NSAttributedString(string: words, attributes: [.font: body, .foregroundColor: ink, .paragraphStyle: style]))
    }

    // As a printed novel: a paragraph begins with an indent and no gap, but for the first after a
    // heading, a gap or a picture.
    var first = true
    for (n, block) in blocks.enumerated() {
        if n > 0 { more("\n", (text.attribute(.paragraphStyle, at: max(0, text.length - 1), effectiveRange: nil) as? NSParagraphStyle) ?? style()) }
        switch block {
        case .scene:
            if !units.isEmpty { scenes.insert(units.count - 1) }
            more("⁂", style { $0.alignment = .center; $0.paragraphSpacingBefore = size * 0.6; $0.paragraphSpacing = size * 0.6 })
            first = true
        case .block(.heading(let level, let spans)):
            headings.insert(units.count)
            let big = size * (level <= 2 ? 1.3 : 1.1)
            unit(spans, size: big, bold: true, style {
                $0.paragraphSpacingBefore = n == 0 ? size * 1.2 : size * 1.4
                $0.paragraphSpacing = size
                $0.hyphenationFactor = 0
                $0.lineHeightMultiple = 1.05
            })
            first = true
        case .block(.paragraph(let spans)):
            unit(spans, style { $0.firstLineHeadIndent = first ? 0 : size * 1.3 })
            first = false
        case .block(.quote(let spans)):
            unit(spans, style {
                $0.firstLineHeadIndent = size * 1.3; $0.headIndent = size * 1.3; $0.tailIndent = -size * 0.8
                $0.paragraphSpacingBefore = size * 0.5; $0.paragraphSpacing = size * 0.5
            })
            first = true
        case .block(.list(let ordered, let items)):
            for (i, item) in items.enumerated() {
                let own = style { $0.headIndent = size * 1.6; $0.tabStops = [NSTextTab(textAlignment: .left, location: size * 1.6)]; $0.paragraphSpacing = size * 0.3 }
                if i > 0 { more("\n", own) }
                more(ordered ? "\(i + 1).\t" : "•\t", own)
                unit(item, own)
            }
            first = true
        case .block(.table(_, let rows)):
            // shortcut: a row is one line of cells, which is right for the small tables novels
            // have; draw a grid if books of tables are read here.
            for (i, row) in rows.enumerated() {
                let own = style { $0.headIndent = size; $0.paragraphSpacing = size * 0.3; $0.hyphenationFactor = 0 }
                if i > 0 { more("\n", own) }
                for (k, cell) in row.enumerated() {
                    if k > 0 { more("   ", own) }
                    unit(cell, own)
                }
            }
            first = true
        case .block(.code(let words, _, _)):
            text.append(NSAttributedString(string: words, attributes: [.font: plex(size * 0.8, mono: true), .foregroundColor: ink, .paragraphStyle: style { $0.hyphenationFactor = 0 }]))
            first = true
        case .block(.image(let src, let alt)), .block(.video(let src, let alt, _)):
            let own = style { $0.alignment = .center; $0.lineHeightMultiple = 1; $0.paragraphSpacingBefore = size * 0.5; $0.paragraphSpacing = size * 0.5 }
            if let picture = pictures[src] {
                let fit = min(1, width / picture.size.width, height * 0.85 / picture.size.height)
                let held = NSTextAttachment(image: picture)
                held.bounds = CGRect(x: 0, y: 0, width: picture.size.width * fit, height: picture.size.height * fit)
                held.accessibilityLabel = alt
                let shown = NSMutableAttributedString(attachment: held)
                shown.addAttribute(.paragraphStyle, value: own, range: NSRange(location: 0, length: shown.length))
                text.append(shown)
            } else {
                text.append(NSAttributedString(string: alt.isEmpty ? "A picture that could not be loaded" : alt, attributes: [.font: plex(size * 0.8, italic: true, face: look.face), .foregroundColor: UIColor(theme.mute), .paragraphStyle: own]))
            }
            first = true
        }
    }
    return BookText(text: text, units: units, before: before, headings: headings, scenes: scenes)
}

/// A part laid out as pages: one text flowing through as many columns as it takes.
@MainActor final class BookPart {
    let text: BookText
    let page: CGSize
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    /// The pages of it that are drawn, on which the voice's marks are.
    private let shown = NSHashTable<PageText>.weakObjects()
    private var said: (sentence: NSRange, word: NSRange?, color: UIColor)?
    private(set) var columns: [NSTextContainer] = []
    /// The characters each column holds.
    private(set) var ranges: [NSRange] = []

    init(_ text: BookText, page: CGSize) {
        self.text = text
        self.page = page
        storage = NSTextStorage(attributedString: text.text)
        manager.usesFontLeading = false
        storage.addLayoutManager(manager)
        repeat {
            let column = NSTextContainer(size: page)
            column.lineFragmentPadding = 0
            manager.addTextContainer(column)
            let glyphs = manager.glyphRange(for: column)
            // Nothing fits: the page is too small for a line, and more of them would not help.
            if glyphs.length == 0, !columns.isEmpty { break }
            columns.append(column)
            ranges.append(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        } while NSMaxRange(ranges[ranges.count - 1]) < storage.length && columns.count < 2000
    }

    /// The column a character is in.
    func column(of index: Int) -> Int {
        ranges.lastIndex { $0.location <= index } ?? 0
    }

    /// Where the highlights are that touch this part, whose first unit is number `first` of the
    /// book. A book's text never changes, so one is where it was made or nowhere.
    func highlighted(_ all: [Api.HighlightOut], first: Int) -> [(range: NSRange, highlight: Api.HighlightOut)] {
        all.flatMap { highlight -> [(range: NSRange, highlight: Api.HighlightOut)] in
            let last = highlight.endUnit ?? highlight.unit
            return (max(first, highlight.unit)...max(first, last)).compactMap { unit in
                guard unit >= highlight.unit, unit <= last, text.units.indices.contains(unit - first) else { return nil }
                let own = text.units[unit - first]
                let (from, to) = (unit == highlight.unit ? highlight.start : 0, unit == last ? highlight.end : own.length)
                return from < to && to <= own.length ? (NSRange(location: own.location + from, length: to - from), highlight) : nil
            }
        }
    }

    /// Marks what is read aloud: the sentence, and the word in it more strongly.
    func say(_ sentence: NSRange?, word: NSRange?, in color: UIColor) {
        said = sentence.map { ($0, word, color) }
        for page in shown.allObjects { mark(page) }
    }

    func drawn(on page: PageText) {
        shown.add(page)
        paint(page)
        mark(page)
    }

    /// A page's words as a text of its own, laid out as they are here. iOS lets words be chosen
    /// only in the first of several views of one text (found 2026-12-28: no other page could be
    /// highlighted). It runs on to the end of its last paragraph, out of sight, so that its last
    /// lines break and are hyphenated as they are here.
    func alone(_ n: Int) -> (storage: NSTextStorage, column: NSTextContainer) {
        let whole = storage.string as NSString, range = ranges[n]
        let end = range.length == 0 ? range.location : NSMaxRange(whole.paragraphRange(for: NSRange(location: NSMaxRange(range) - 1, length: 0)))
        let own = NSTextStorage(attributedString: storage.attributedSubstring(from: NSRange(location: range.location, length: end - range.location)))
        if own.length > 0, range.location > 0, whole.character(at: range.location - 1) != 10 {
            // It goes on from the page before: no indent, and no room above.
            let rest = (own.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
            if let style = (own.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                style.firstLineHeadIndent = style.headIndent
                style.paragraphSpacingBefore = 0
                own.addAttribute(.paragraphStyle, value: style, range: rest)
            }
        }
        let manager = NSLayoutManager()
        manager.usesFontLeading = false
        own.addLayoutManager(manager)
        let column = NSTextContainer(size: columns[n].size)
        column.lineFragmentPadding = 0
        manager.addTextContainer(column)
        return (own, column)
    }

    /// Each line of a page: where it is, and the characters of the part it holds.
    func lines(of n: Int) -> [(rect: CGRect, range: NSRange)] {
        Self.lines(manager, columns[n], base: 0)
    }

    static func lines(_ manager: NSLayoutManager, _ column: NSTextContainer, base: Int) -> [(rect: CGRect, range: NSRange)] {
        var lines: [(rect: CGRect, range: NSRange)] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: column)) { _, used, _, glyphs, _ in
            let own = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            lines.append((used, NSRange(location: own.location + base, length: own.length)))
        }
        return lines
    }

    private func mark(_ page: PageText) {
        guard let said, NSIntersectionRange(said.sentence, page.range).length > 0 else { return page.said.clear() }
        page.said.show(boxes(of: said.sentence, on: page), word: said.word.map { boxes(of: $0, on: page) } ?? [], in: said.color, on: page)
    }

    /// Where some characters are on a page, line by line: as tall as the letters, not the line.
    private func boxes(of range: NSRange, on page: PageText) -> [CGRect] {
        let (manager, storage, inset) = (page.layoutManager, page.textStorage, page.textContainerInset)
        let here = page.here(range)
        guard here.length > 0 else { return [] }
        let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: here, actualCharacterRange: nil), manager.glyphRange(for: page.textContainer))
        guard glyphs.length > 0 else { return [] }
        var boxes: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, _, column, own, _ in
            let part = NSIntersectionRange(own, glyphs)
            guard part.length > 0, let font = storage.attribute(.font, at: manager.characterIndexForGlyph(at: part.location), effectiveRange: nil) as? UIFont else { return }
            let words = manager.boundingRect(forGlyphRange: part, in: column)
            let base = line.minY + manager.location(forGlyphAt: part.location).y
            boxes.append(CGRect(x: words.minX + inset.left, y: base - font.ascender * 0.98 + inset.top, width: words.width, height: font.ascender * 0.98 - font.descender * 1.05))
        }
        return boxes
    }

    /// Colours some characters, or takes the colour off all of them.
    func paint(_ marks: [(NSRange, UIColor)]) {
        painted = marks
        for page in shown.allObjects { paint(page) }
    }

    private var painted: [(NSRange, UIColor)] = []

    private func paint(_ page: PageText) {
        let own = page.textStorage
        own.beginEditing()
        own.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: own.length))
        for (range, color) in painted {
            let here = page.here(range)
            if here.length > 0 { own.addAttribute(.backgroundColor, value: color, range: here) }
        }
        own.endEditing()
    }
}
