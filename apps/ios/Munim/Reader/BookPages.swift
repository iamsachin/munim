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

/// Puts a part's blocks together as one text in the owner's way of setting it.
@MainActor func bookText(_ blocks: [BookBlock], look: BookLook, theme: Theme, language: String, width: CGFloat, height: CGFloat, pictures: [String: UIImage]) -> BookText {
    let text = NSMutableAttributedString()
    var units: [NSRange] = [], before: [Int] = []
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
            more("⁂", style { $0.alignment = .center; $0.paragraphSpacingBefore = size * 0.6; $0.paragraphSpacing = size * 0.6 })
            first = true
        case .block(.heading(let level, let spans)):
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
    return BookText(text: text, units: units, before: before)
}

/// A part laid out as pages: one text flowing through as many columns as it takes.
@MainActor final class BookPart {
    let text: BookText
    let page: CGSize
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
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

    /// Colours some characters, or takes the colour off all of them.
    func paint(_ marks: [(NSRange, UIColor)]) {
        let all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: all)
        for (range, color) in marks { storage.addAttribute(.backgroundColor, value: color, range: NSIntersectionRange(range, all)) }
        storage.endEditing()
    }
}
