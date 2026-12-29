import SwiftUI
import UIKit

/// One unit of text as it is drawn, and where each stretch of the drawing comes from in the
/// unit's own text. The two differ: a bare address is drawn as its page's title, and a link has
/// its site's icon before it. A highlight is stored by the unit's own characters, so a selection
/// is carried back to them, and a mark carried forward to the drawing.
struct Composed {
    struct Piece {
        var drawn: NSRange
        var source: NSRange
        /// One drawn character for each of the source's, in order. False for a title or an icon.
        var exact: Bool
    }

    var text = NSMutableAttributedString()
    var pieces: [Piece] = []

    /// The unit's own characters that a selection in the drawing covers.
    func source(of drawn: NSRange) -> Range<Int> {
        func place(_ at: Int, end: Bool) -> Int? {
            for piece in pieces where at >= piece.drawn.location && at <= NSMaxRange(piece.drawn) {
                // The boundary between two pieces belongs to the earlier one for an end, the later for a start.
                if at == NSMaxRange(piece.drawn), !end, piece.drawn.length > 0, piece.drawn.location != at { continue }
                if piece.exact { return piece.source.location + at - piece.drawn.location }
                return end && at > piece.drawn.location ? NSMaxRange(piece.source) : piece.source.location
            }
            return nil
        }
        let start = place(drawn.location, end: false) ?? 0
        let end = place(NSMaxRange(drawn), end: true) ?? start
        return start..<max(start, end)
    }

    /// Where some of the unit's own characters are in the drawing.
    func drawn(of source: Range<Int>) -> [NSRange] {
        pieces.compactMap { piece in
            let low = max(source.lowerBound, piece.source.location)
            let high = min(source.upperBound, NSMaxRange(piece.source))
            guard low < high else { return nil }
            return piece.exact ? NSRange(location: piece.drawn.location + low - piece.source.location, length: high - low) : piece.drawn
        }
    }

    /// Puts something that is no part of the unit's text after some of its characters. The
    /// pieces go round it, so that places in the text are still found.
    mutating func insert(_ extra: NSAttributedString, after end: Int) {
        guard let n = pieces.firstIndex(where: { $0.source.length > 0 && end > $0.source.location && end <= NSMaxRange($0.source) }) else { return }
        let piece = pieces[n]
        let before = piece.exact ? end - piece.source.location : piece.drawn.length
        let at = piece.drawn.location + before
        text.insert(extra, at: at)
        for later in pieces.indices where later > n { pieces[later].drawn.location += extra.length }
        pieces[n].drawn.length = before
        if piece.exact { pieces[n].source.length = before }
        var added = [Piece(drawn: NSRange(location: at, length: extra.length), source: NSRange(location: end, length: 0), exact: false)]
        if before < piece.drawn.length {
            added.append(Piece(drawn: NSRange(location: at + extra.length, length: piece.drawn.length - before), source: NSRange(location: end, length: NSMaxRange(piece.source) - end), exact: true))
        }
        pieces.insert(contentsOf: added, at: n + 1)
    }
}

/// IBM Plex at a size that follows the text size set in iOS.
/// `face` is the owner's choice for an open item's text: IBM Plex Sans as designed, the system's
/// serif (New York), or the system's own font. Code is always IBM Plex Mono.
@MainActor func plex(_ size: CGFloat, bold: Bool = false, italic: Bool = false, mono: Bool = false, face: TextLook.Face = .sans) -> UIFont {
    if !mono, face != .sans {
        var own = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular).fontDescriptor
        if face == .serif { own = own.withDesign(.serif) ?? own }
        if italic { own = own.withSymbolicTraits(own.symbolicTraits.union(.traitItalic)) ?? own }
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: own, size: size))
    }
    let family = UIFontDescriptor(fontAttributes: [
        .family: mono ? "IBM Plex Mono" : "IBM Plex Sans",
        .traits: [UIFontDescriptor.TraitKey.weight: bold ? UIFont.Weight.semibold : UIFont.Weight.regular],
    ])
    let face = italic ? family.withSymbolicTraits(bold ? [.traitItalic, .traitBold] : .traitItalic) ?? family : family
    return UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: face, size: size))
}

/// How an answer begins a paragraph of the model's own knowledge, which cites nothing.
let general = "From general knowledge:"
private let cites = try! NSRegularExpression(pattern: #"\[(\d+)\]"#)

/// Draws a unit's runs: their bold, italic and code, a link underlined with its site's icon
/// before it, a bare address as its page's title on the card colour, and over all of it the
/// owner's highlights and what a search matched.
@MainActor func compose(
    _ spans: [Api.Span],
    size: CGFloat,
    theme: Theme,
    quiet: Bool = false,
    heading: Bool = false,
    links: [String: Api.LinkOut] = [:],
    icons: [String: UIImage] = [:],
    marks: Marks = Marks(),
    look: TextLook = TextLook(),
    cited: Bool = false,
    signs: Bool = false
) -> Composed {
    var composed = Composed()
    let ink = UIColor(quiet ? theme.mute : theme.ink)
    let spacing = NSMutableParagraphStyle()
    // A heading's lines sit closer than a paragraph's: it is larger, and seldom more than two.
    spacing.lineSpacing = size * max(0, (heading ? 0.15 : 0.32) + look.spacing.lead)
    var at = 0

    func add(_ string: String, _ attributes: [NSAttributedString.Key: Any], source: NSRange, exact: Bool) {
        let run = NSAttributedString(string: string, attributes: attributes.merging([.paragraphStyle: spacing]) { own, _ in own })
        composed.pieces.append(.init(drawn: NSRange(location: composed.text.length, length: run.length), source: source, exact: exact))
        composed.text.append(run)
    }

    for span in spans {
        let length = (span.text as NSString).length
        let source = NSRange(location: at, length: length)
        let marked = span.marks ?? []
        let link = span.href.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }

        if let link, let href = span.href, let icon = icons[href] {
            let picture = InLine(icon, name: "\(href) \(theme.light)")
            let side = icon.size.width
            picture.bounds = CGRect(x: 0, y: -side * 0.15, width: side, height: side)
            let drawn = NSMutableAttributedString(attachment: picture)
            drawn.append(NSAttributedString(string: "\u{2009}"))
            drawn.addAttributes([.link: link, .paragraphStyle: spacing, .font: plex(size, face: look.face)], range: NSRange(location: 0, length: drawn.length))
            composed.pieces.append(.init(drawn: NSRange(location: composed.text.length, length: drawn.length), source: NSRange(location: at, length: 0), exact: false))
            composed.text.append(drawn)
        }

        if let link, let href = span.href, isBare(span.text, href: href) {
            // The page's title, or its site and path until that is known. It runs in the line
            // and is only as tall as it; the thin spaces are the card's padding.
            let known = links[href].flatMap { $0.title.isEmpty ? nil : $0.title } ?? nameOf(href)
            let name = known.count > 60 ? "\(known.prefix(60))…" : known
            add(
                "\u{2009}\(name)\u{2009}",
                [.font: plex(size * 0.94, face: look.face), .foregroundColor: UIColor(theme.accent), .backgroundColor: UIColor(theme.card), .link: link],
                source: source,
                exact: false
            )
        } else {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: marked.contains(.code)
                    ? plex(size * 0.9, mono: true)
                    : plex(size, bold: heading || marked.contains(.bold), italic: marked.contains(.italic), face: look.face),
                .foregroundColor: ink,
            ]
            if marked.contains(.code) { attributes[.backgroundColor] = UIColor(theme.card) }
            // A link to another page, or to another place in this text (a footnote, the way back).
            if let link = link ?? span.to.flatMap(Within.address) {
                attributes[.link] = link
                attributes[.foregroundColor] = UIColor(theme.accent)
                // Underlined as well as coloured, so a link does not depend on colour alone.
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            add(span.text, attributes, source: source, exact: true)
        }
        at += length
    }

    if cited {
        // A source's number is a chip that opens it. Its brackets are there, unseen: a highlight
        // is kept by the text's own characters.
        let whole = composed.text.string as NSString
        for found in cites.matches(in: composed.text.string, range: NSRange(location: 0, length: whole.length)) {
            guard let link = Cite.address(whole.substring(with: found.range(at: 1))) else { continue }
            composed.text.addAttributes([.link: link, .font: plex(size * 0.8, bold: true), .foregroundColor: UIColor(theme.ai), .backgroundColor: UIColor(theme.aiChip)], range: found.range)
            for at in [found.range.location, NSMaxRange(found.range) - 1] {
                composed.text.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: at, length: 1))
            }
        }
        if whole.hasPrefix(general) {
            composed.text.addAttribute(.font, value: plex(size, bold: true), range: NSRange(location: 0, length: (general as NSString).length))
        }
    }

    // The passage whose reason is shown, and words that were checked: under whatever else is
    // marked in them. A link keeps its own look.
    func lay(_ look: [NSAttributedString.Key: Any], on range: Range<Int>) {
        for drawn in composed.drawn(of: range) {
            composed.text.enumerateAttribute(.link, in: drawn) { link, part, _ in
                if link == nil { composed.text.addAttributes(look, range: part) }
            }
        }
    }
    for judged in marks.judged where judged.chosen { lay([.backgroundColor: UIColor(judged.kind.tone(theme).opacity(0.2))], on: judged.range) }
    for checked in marks.checked where checked.fact.status != .failed {
        lay([.underlineStyle: NSUnderlineStyle([.thick, .patternDot]).rawValue, .underlineColor: UIColor(theme.ai)], on: checked.range)
        if checked.open { lay([.backgroundColor: UIColor(theme.ai.opacity(0.2))], on: checked.range) }
    }
    for found in marks.found {
        for range in composed.drawn(of: found) {
            composed.text.addAttribute(.backgroundColor, value: UIColor(theme.found), range: range)
        }
    }
    for mark in marks.marked {
        for range in composed.drawn(of: mark.range) {
            // The tag makes the highlight something that can be tapped, to add a note or remove it.
            // The other marks are lines, which the text view draws round the words.
            if mark.kind == .highlight { composed.text.addAttribute(.backgroundColor, value: UIColor(mark.tint.mark(theme)), range: range) }
            if mark.kind != .note { composed.text.addAttribute(.textItemTag, value: "mark:\(mark.id)", range: range) }
        }
    }
    // Where there is no margin for a note, a small sign after the words says there is one. It
    // stands in the line, so it covers nothing.
    if signs {
        for mark in marks.marked.sorted(by: { $0.range.upperBound > $1.range.upperBound }) {
            guard let how = mark.how, let picture = UIImage(systemName: how.picture, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.82, weight: .semibold))?.withTintColor(UIColor(theme.accent), renderingMode: .alwaysOriginal) else { continue }
            let sign = InLine(picture, name: "\(how.name) \(theme.accent)")
            sign.bounds = CGRect(x: 0, y: -size * 0.12, width: picture.size.width, height: picture.size.height)
            sign.accessibilityLabel = "\(how.name) note"
            let drawn = NSMutableAttributedString(string: "\u{2009}\u{2009}")
            drawn.append(NSAttributedString(attachment: sign))
            drawn.append(NSAttributedString(string: "\u{2009}"))
            drawn.addAttributes([.textItemTag: "mark:\(mark.id)", .paragraphStyle: spacing, .font: plex(size, face: look.face)], range: NSRange(location: 0, length: drawn.length))
            composed.insert(drawn, after: mark.range.upperBound)
        }
    }
    return composed
}

/// A small picture in a line of text. Two of the same are equal: otherwise a text with one in it
/// is new each time it is composed, and setting it anew loses what was being selected.
final class InLine: NSTextAttachment {
    private let name: String

    init(_ picture: UIImage, name: String) {
        self.name = name
        super.init(data: nil, ofType: nil)
        image = picture
    }

    required init?(coder: NSCoder) { nil }

    override func isEqual(_ other: Any?) -> Bool {
        guard let other = other as? InLine else { return false }
        return name == other.name && bounds == other.bounds
    }

    override var hash: Int { name.hashValue }
}

/// What a reader can do in a piece of text: keep a selection as a highlight, and open one.
struct TextActions {
    /// Nil where nothing can be highlighted: a page that is only previewed.
    var highlight: ((Passage) -> Void)?
    /// Highlights the words and opens a note about them. Nil where that cannot be.
    var note: ((Passage) -> Void)?
    /// Reads aloud from the words on. Nil where that cannot be; never from a reply.
    var listen: ((Passage) -> Void)?
    var open: (_ highlight: Int) -> Void = { _ in }
    /// Has the words checked against the web. Nil where that cannot be.
    var check: ((Passage) -> Void)?
    /// Has the words said simply, and more simply still (`level` 1). Nil where that cannot be.
    var explain: ((Passage) -> Void)?
    var again: (Passage, _ level: Int) -> Void = { _, _ in }
    /// Asks a question about words that were explained.
    var more: (Passage) -> Void = { _ in }
    /// Shows why a passage was marked, by which of the model's marks it is, or puts that away.
    var why: (_ mark: Int?) -> Void = { _ in }
    /// Shows what was found about words that were checked, or puts that away.
    var fact: (_ id: Int?) -> Void = { _ in }
    /// A link to another place in the same text was pressed: the unit it leads to.
    var jump: (_ unit: Int) -> Void = { _ in }
    /// A source's number in an answer was pressed.
    var cite: (_ number: Int) -> Void = { _ in }
    /// A heading of the item's own text is at this height of the screen, as the text moves:
    /// its unit, and its top. For the contents to say which heading is being read.
    var heading: (_ unit: Int, _ top: CGFloat) -> Void = { _, _ in }
}

/// How a link to another place in the same text is carried through the text view: as an
/// address of a kind of its own, with the unit's number. The server says which unit (`to`).
enum Within {
    static let scheme = "munim-unit"
    static func address(_ unit: Int) -> URL? { URL(string: "\(scheme):\(unit)") }
    static func unit(_ url: URL) -> Int? {
        url.scheme == scheme ? Int(url.absoluteString.dropFirst(scheme.count + 1)) : nil
    }
}

/// A source's number in an answer, carried as an address of a kind of its own.
enum Cite {
    static let scheme = "munim-cite"
    static func address(_ number: String) -> URL? { URL(string: "\(scheme):\(number)") }
    static func number(_ url: URL) -> Int? {
        url.scheme == scheme ? Int(url.absoluteString.dropFirst(scheme.count + 1)) : nil
    }
}

/// One unit of an item's text. It is a text view of the system's, so that words in it can be
/// selected and the selection kept as a highlight; SwiftUI's own text does not say what was selected.
struct UnitText: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.textLook) private var look
    let spans: [Api.Span]
    var size: CGFloat = 17
    var quiet = false
    var heading = false
    var links: [String: Api.LinkOut] = [:]
    var marks = Marks()
    /// Which reply this is in, and which unit of it: nil where nothing can be highlighted.
    var place: (reply: Int?, unit: Int)?
    var actions: TextActions?
    /// An answer's text, whose numbers in brackets are its sources.
    var cited = false
    @State private var icons: [String: UIImage] = [:]
    @Environment(Look.self) private var chosen
    @Environment(\.paper) private var paper
    @Environment(\.markedOn) private var on
    @Environment(\.chosen) private var among
    @Environment(\.readAloud) private var aloud
    /// The lines of text that each passage a model judged is on, then each that was checked.
    @State private var lines: [[CGRect]] = []
    /// How far this is set in from the edge of the text.
    @State private var inset: CGFloat = 0
    /// Which of the passages in `lines` are too low on the screen for an answer under them.
    @State private var low: [Bool] = []

    var body: some View {
        // Read so that the text is drawn again when the text size set in iOS changes.
        let _ = typeSize
        let composed = compose(spans, size: size, theme: theme, quiet: quiet, heading: heading, links: links, icons: icons, marks: marks, look: look, cited: cited, signs: paper == nil)
        let spot = paper == nil ? nil : on.flatMap { on in place.map { Spot(on: on, reply: $0.reply, unit: $0.unit) } }
        Drawn(composed: composed, own: spans.map(\.text).joined() as NSString, marks: marks, place: place, actions: actions, accent: UIColor(theme.accent), tidying: paper == nil ? .strong : chosen.pencil.marks, paper: paper, spot: spot, among: among, aloud: place?.reply == nil ? aloud : nil) { lines = $0 }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if !marks.judged.isEmpty || !marks.checked.isEmpty {
                    Gutter(marks: marks, actions: actions, lines: lines, inset: inset)
                        .onGeometryChange(for: CGFloat.self) { max(0, $0.frame(in: .named(Blocks.edge)).minX) } action: { inset = $0 }
                        // Told only when one of them passes the place, not as the text moves.
                        .onGeometryChange(for: [Bool].self) { [lines, reasons = marks.judged.count] unit in
                            guard let seen = unit.bounds(of: .scrollView) else { return [] }
                            return lines.enumerated().map { n, passage in
                                guard let first = passage.first, let last = passage.last else { return false }
                                let under = seen.maxY - last.maxY
                                // A reason is a line or two; an answer has its sources too.
                                return under < (n < reasons ? 180 : 440) && first.minY - seen.minY > under
                            }
                        } action: { low = $0 }
                }
            }
            // Under the words, or above them where there is no room below.
            .popover(isPresented: shown, attachmentAnchor: .rect(.rect(anchor)), arrowEdge: above ? .bottom : .top) {
                Group {
                    if let said = marks.judged.first(where: \.chosen) {
                        Reason(said: said)
                    } else if let open = marks.checked.first(where: { $0.open && $0.last }) {
                        FactCard(fact: open.fact, actions: actions)
                    }
                }
                .presentationCompactAdaptation(.popover)
            }
            .onGeometryChange(for: CGRect?.self) { spot == nil ? nil : $0.frame(in: .named(Paper.space)) } action: { frame in
                if let spot, let frame { paper?.placed(spot, at: frame) }
            }
            .task(id: [wanted.description, "\(theme.light)"]) {
                for (href, path) in wanted {
                    guard let server = session.server, let url = URL(string: path, relativeTo: server) else { continue }
                    if let icon = await SiteIcons.icon(at: url.absoluteURL, side: size * 0.8, light: theme.light) { icons[href] = icon }
                }
            }
    }

    /// Which of the passages here is open, counted as `lines` are.
    private var open: Int? {
        marks.judged.firstIndex(where: \.chosen) ?? marks.checked.firstIndex { $0.open && $0.last }.map { $0 + marks.judged.count }
    }

    private var shown: Binding<Bool> {
        Binding { open.map { lines.indices.contains($0) && !lines[$0].isEmpty } ?? false } set: { up in
            guard !up else { return }
            if marks.judged.contains(where: \.chosen) { actions?.why(nil) } else { actions?.fact(nil) }
        }
    }

    private var above: Bool { open.map { low.indices.contains($0) && low[$0] } ?? false }

    /// The line of the open passage that its answer is beside: the last, or the first if it is above.
    private var anchor: CGRect {
        open.flatMap { lines.indices.contains($0) ? (above ? lines[$0].first : lines[$0].last) : nil } ?? .zero
    }

    /// The links here whose site's icon the server can be asked for: address and where.
    private var wanted: [String: String] {
        Dictionary(spans.compactMap { span in span.href.flatMap { href in links[href].map { (href, $0.icon) } } }, uniquingKeysWith: { first, _ in first })
    }
}

/// The text view of a unit, which draws the owner's lines round its words as well.
final class MarkedText: UITextView {
    var composed = Composed()
    /// The unit's own text, which places in it are counted in.
    var own: NSString = ""
    var marked: [Marked] = [] { didSet { if marked != oldValue { setNeedsLayout() } } }
    /// How far marks are from as the owner drew them, where their words still lie as they did.
    var tidying = Tidying.strong { didSet { if tidying != oldValue { setNeedsLayout() } } }
    var accent = UIColor.tintColor { didSet { if accent != oldValue { setNeedsLayout() } } }
    /// The mark whose note is open: its line is heavier.
    var chosen: Int? { didSet { if chosen != oldValue, marked.contains(where: { [chosen, oldValue].contains($0.id) }) { setNeedsLayout() } } }
    /// Each mark's lines as they are drawn now.
    private(set) var outlines: [Int: [[CGPoint]]] = [:]
    /// The passages whose lines of text are told, each time they are laid out anew.
    var told: [Range<Int>] = [] { didSet { if told != oldValue { setNeedsLayout() } } }
    var tell: ([[CGRect]]) -> Void = { _ in }
    private var last: [[CGRect]] = []
    /// Whether words are chosen in the whole text this is one unit of, not in this alone.
    var isAmong = false
    weak var paper: Paper?
    /// What the voice says of it: the sentence, and the word in it.
    var said: (sentence: Range<Int>, word: Range<Int>?)? { didSet { drawSaid() } }
    private let voice = SaidMarks()
    private let thin = CAShapeLayer()
    private let heavy = CAShapeLayer()

    /// Where some of the unit's own characters are drawn: the letters, not the space between lines.
    func boxes(of source: Range<Int>) -> [CGRect] {
        guard let manager = textLayoutManager, let content = manager.textContentManager else { return [] }
        var boxes: [CGRect] = []
        for range in composed.drawn(of: source) where NSMaxRange(range) <= textStorage.length {
            guard range.length > 0, let from = content.location(content.documentRange.location, offsetBy: range.location),
                  let to = content.location(from, offsetBy: range.length), let words = NSTextRange(location: from, end: to) else { continue }
            let size = (textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)?.pointSize ?? 17
            manager.enumerateTextSegments(in: words, type: .standard, options: []) { _, frame, base, _ in
                if frame.width > 0 { boxes.append(CGRect(x: frame.minX, y: frame.minY + base - size * 0.95, width: frame.width, height: size * 1.23)) }
                return true
            }
        }
        return boxes
    }

    private func drawSaid() {
        guard let said else { return voice.clear() }
        voice.show(boxes(of: said.sentence), word: said.word.map(boxes) ?? [], in: accent, on: self)
    }

    /// Every word, by the spaces between them, and where it is drawn.
    func words() -> [WordBox] {
        var words: [WordBox] = []
        var at = 0
        while at < own.length {
            let gap = own.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: at, length: own.length - at))
            let end = gap.location == NSNotFound ? own.length : gap.location
            if end > at { words.append(WordBox(range: at..<end, boxes: boxes(of: at..<end))) }
            at = max(end + 1, at + 1)
        }
        return words
    }

    /// Only a link or a mark is touched here then: the rest is for the choosing of words.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event), isAmong else { return isAmong ? false : super.point(inside: point, with: event) }
        guard let range = characterRange(at: point), firstRect(for: range).insetBy(dx: -4, dy: -4).contains(point) else { return false }
        let at = offset(from: beginningOfDocument, to: range.start)
        guard at >= 0, at < textStorage.length else { return false }
        return [.link, .textItemTag].contains { textStorage.attribute($0, at: at, effectiveRange: nil) != nil }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        paper?.settleSoon()
        if said != nil { drawSaid() }
        let now = told.map { Shapes.lines(boxes(of: $0)) }
        if now != last {
            last = now
            // Not while the text is being laid out.
            Task { tell(now) }
        }
        outlines = [:]
        let (light, strong) = (CGMutablePath(), CGMutablePath())
        for mark in marked where [.underline, .circle, .bar].contains(mark.kind) {
            let lines = tidying == .strong ? nil : hand(mark)
            outlines[mark.id] = lines ?? Shapes.neat(mark.kind, Shapes.lines(boxes(of: mark.range)), seed: mark.range.lowerBound)
            for line in outlines[mark.id] ?? [] { (mark.id == chosen ? strong : light).addPath(Shapes.path(line)) }
        }
        guard !outlines.isEmpty || thin.superlayer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, path, width) in [(thin, light, 2.2), (heavy, strong, 3.2)] {
            if layer.superlayer == nil { self.layer.addSublayer(layer) }
            layer.path = path
            layer.fillColor = nil
            layer.strokeColor = accent.cgColor
            layer.lineWidth = width
            (layer.lineCap, layer.lineJoin) = (.round, .round)
        }
        CATransaction.commit()
    }

    /// A mark's lines as they were drawn, if the words of each still lie on as many lines of text.
    private func hand(_ mark: Marked) -> [[CGPoint]]? {
        guard !mark.strokes.isEmpty else { return nil }
        // Words found again elsewhere in the text take their lines with them.
        let first = mark.strokes.compactMap(\.start).min() ?? 0
        var lines: [[CGPoint]] = []
        for stroke in mark.strokes {
            guard let start = stroke.start, let end = stroke.end, start < end else { return nil }
            let words = Shapes.lines(boxes(of: (mark.range.lowerBound + start - first)..<(mark.range.lowerBound + end - first)))
            guard !words.isEmpty, words.count == stroke.lines else { return nil }
            lines.append(Tidy.mark(Shapes.points(stroke.points, in: Shapes.union(words)), mark.kind, over: words, amount: tidying.amount))
        }
        return lines
    }
}

private struct Drawn: UIViewRepresentable {
    /// How the app opens a link: one that leaves Munim asks first.
    @Environment(\.openURL) var openURL
    let composed: Composed
    /// The unit's own text, which places in a highlight are counted in.
    let own: NSString
    let marks: Marks
    let place: (reply: Int?, unit: Int)?
    let actions: TextActions?
    let accent: UIColor
    let tidying: Tidying
    let paper: Paper?
    let spot: Spot?
    /// The text it is one unit of, where words are chosen over several.
    let among: Chosen?
    /// What tells it which of its words are said, if the item is read aloud.
    let aloud: ItemReading?
    let tell: ([[CGRect]]) -> Void

    func makeUIView(context: Context) -> MarkedText {
        let view = MarkedText()
        // A ring goes a little outside its words.
        view.clipsToBounds = false
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        // Links are coloured and underlined by the text itself, so that a card is not underlined.
        view.linkTextAttributes = [:]
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    static func dismantleUIView(_ view: MarkedText, coordinator: Coordinator) {
        if let unit = coordinator.parent.place?.unit { coordinator.parent.among?.gone(unit, view) }
        if let spot = coordinator.parent.spot { coordinator.parent.paper?.gone(spot, view) }
    }

    func updateUIView(_ view: MarkedText, context: Context) {
        context.coordinator.parent = self
        (view.composed, view.own, view.accent, view.tidying, view.paper) = (composed, own, accent, tidying, paper)
        view.marked = marks.marked
        view.isAmong = among != nil && place != nil
        if let unit = place?.unit { among?.placed(unit, view) }
        (view.tell, view.told) = (tell, marks.judged.map(\.range) + marks.checked.map(\.range))
        if let spot, let paper {
            paper.placed(spot, view)
            view.chosen = paper.chosen
        }
        if !view.attributedText.isEqual(to: composed.text) { view.attributedText = composed.text }
        if let aloud, let unit = place?.unit { aloud.placed(unit, view) } else if view.said != nil { view.said = nil }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkedText, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: ceil(uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: Drawn

        init(_ parent: Drawn) { self.parent = parent }

        /// Adds Highlight, Explain and Fact check to what can be done with selected words. No Highlight
        /// inside words that already are: that would keep a second, redundant one.
        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0, let place = parent.place, let actions = parent.actions else { return nil }
            let chosen = parent.composed.source(of: range)
            guard chosen.upperBound <= parent.own.length else { return nil }
            let words = parent.own.substring(with: NSRange(location: chosen.lowerBound, length: chosen.count))
            guard let passage = Passage(reply: place.reply, [(place.unit, chosen.lowerBound, words)]) else { return nil }
            let marked = parent.marks.marked.contains { $0.kind == .highlight && $0.range.overlaps(passage.start..<passage.end) }
            return choices(passage, actions, marked: marked, then: suggestedActions) { view.selectedRange = NSRange(location: 0, length: 0) }
        }

        /// A tap on a highlight opens it, for its note or to remove it. Anything else is as it was.
        func textView(_ view: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
            if case .tag(let tag) = item.content, tag.hasPrefix("mark:"), let id = Int(tag.dropFirst(5)), let actions = parent.actions {
                return UIAction { _ in actions.open(id) }
            }
            // A link is opened the app's way, which asks first, not straight by the system.
            if case .link(let url) = item.content {
                // To another place in this text: the screen moves there, and nothing is asked.
                if let unit = Within.unit(url) {
                    let jump = parent.actions?.jump
                    return UIAction { _ in jump?(unit) }
                }
                if let number = Cite.number(url) {
                    let cite = parent.actions?.cite
                    return UIAction { _ in cite?(number) }
                }
                let open = parent.openURL
                return UIAction { _ in open(url) }
            }
            return defaultAction
        }
    }
}
