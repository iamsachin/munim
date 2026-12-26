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
    cited: Bool = false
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
            let picture = NSTextAttachment(image: icon)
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

    // What a model said of passages, under whatever else is marked in them. A link keeps its own
    // look and is still a link.
    for judged in marks.judged {
        for range in composed.drawn(of: judged.range) {
            composed.text.enumerateAttribute(.link, in: range) { link, part, _ in
                guard link == nil else { return }
                var look: [NSAttributedString.Key: Any] = [.why: judged.n]
                switch judged.kind {
                case .good, .selling:
                    let line: NSUnderlineStyle = judged.kind == .good ? .thick : [.thick, .patternDash]
                    look[.underlineStyle] = line.rawValue
                    look[.underlineColor] = UIColor(judged.kind.tone(theme))
                case .fluff: look[.foregroundColor] = UIColor(theme.mute)
                case .low: look[.backgroundColor] = UIColor(theme.low)
                }
                // The one whose reason is being shown.
                if judged.chosen { look[.backgroundColor] = UIColor(judged.kind.tone(theme).opacity(0.35)) }
                composed.text.addAttributes(look, range: part)
            }
        }
    }
    for found in marks.found {
        for range in composed.drawn(of: found) {
            composed.text.addAttribute(.backgroundColor, value: UIColor(theme.found), range: range)
        }
    }
    for mark in marks.marked {
        for range in composed.drawn(of: mark.range) {
            // The tag makes the highlight something that can be tapped, to add a note or remove it.
            composed.text.addAttributes([.backgroundColor: UIColor(theme.mark), .textItemTag: "mark:\(mark.id)"], range: range)
        }
    }
    return composed
}

/// What a reader can do in a piece of text: keep a selection as a highlight, and open one.
struct TextActions {
    /// The part of the item (nil for its own text, or a reply's number), the unit, the
    /// characters within it, and their words.
    /// Nil where nothing can be highlighted: a page that is only previewed.
    var highlight: ((_ reply: Int?, _ unit: Int, _ start: Int, _ end: Int, _ quote: String) -> Void)?
    var open: (_ highlight: Int) -> Void = { _ in }
    /// A passage a model marked was tapped: which of its marks, to say why.
    var why: (_ mark: Int) -> Void = { _ in }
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

    var body: some View {
        // Read so that the text is drawn again when the text size set in iOS changes.
        let _ = typeSize
        let composed = compose(spans, size: size, theme: theme, quiet: quiet, heading: heading, links: links, icons: icons, marks: marks, look: look, cited: cited)
        Drawn(composed: composed, own: spans.map(\.text).joined() as NSString, marks: marks, place: place, actions: actions)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: [wanted.description, "\(theme.light)"]) {
                for (href, path) in wanted {
                    guard let server = session.server, let url = URL(string: path, relativeTo: server) else { continue }
                    if let icon = await SiteIcons.icon(at: url.absoluteURL, side: size * 0.8, light: theme.light) { icons[href] = icon }
                }
            }
    }

    /// The links here whose site's icon the server can be asked for: address and where.
    private var wanted: [String: String] {
        Dictionary(spans.compactMap { span in span.href.flatMap { href in links[href].map { (href, $0.icon) } } }, uniquingKeysWith: { first, _ in first })
    }
}

private extension NSAttributedString.Key {
    /// Which of a model's marks these characters are in.
    static let why = NSAttributedString.Key("munim.why")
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

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        // Links are coloured and underlined by the text itself, so that a card is not underlined.
        view.linkTextAttributes = [:]
        view.delegate = context.coordinator
        // A passage a model marked takes a tap of its own. As one of the system's text items it
        // took a hold as well, and holding is for selecting words to highlight.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if !view.attributedText.isEqual(to: composed.text) { view.attributedText = composed.text }
        // What a tap does, for whoever cannot see where to tap.
        view.accessibilityCustomActions = marks.judged.map { judged in
            UIAccessibilityCustomAction(name: "Why \(judged.kind.name.lowercased())") { [actions] _ in
                actions?.why(judged.n)
                return true
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: ceil(uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: Drawn

        init(_ parent: Drawn) { self.parent = parent }

        /// The mark at a place in the text, unless a highlight there takes the tap.
        private func mark(at point: CGPoint, in view: UITextView) -> Int? {
            guard let range = view.characterRange(at: point), view.firstRect(for: range).insetBy(dx: -4, dy: -4).contains(point) else { return nil }
            let at = view.offset(from: view.beginningOfDocument, to: range.start)
            guard at >= 0, at < view.textStorage.length, view.textStorage.attribute(.textItemTag, at: at, effectiveRange: nil) == nil else { return nil }
            return view.textStorage.attribute(.why, at: at, effectiveRange: nil) as? Int
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view as? UITextView, view.selectedRange.length == 0, let n = mark(at: tap.location(in: view), in: view) else { return }
            parent.actions?.why(n)
        }

        /// The system's own taps and holds go on as they were beside this one.
        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

        /// Adds Highlight to what can be done with selected words. Not inside words that are
        /// already highlighted: that would keep a second, redundant highlight.
        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0, let place = parent.place, let keep = parent.actions?.highlight else { return nil }
            let chosen = parent.composed.source(of: range)
            guard chosen.upperBound <= parent.own.length else { return nil }
            let selected = parent.own.substring(with: NSRange(location: chosen.lowerBound, length: chosen.count))
            let quote = selected.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = chosen.lowerBound + selected.prefix { $0.isWhitespace }.utf16.count
            let end = start + (quote as NSString).length
            guard !quote.isEmpty, !parent.marks.marked.contains(where: { $0.range.overlaps(start..<end) }) else { return nil }
            let highlight = UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { _ in
                keep(place.reply, place.unit, start, end, quote)
                view.selectedRange = NSRange(location: 0, length: 0)
            }
            return UIMenu(children: [highlight] + suggestedActions)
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
