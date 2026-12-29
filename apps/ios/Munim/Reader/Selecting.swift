import SwiftUI
import UIKit

/// Words chosen in a text: from a place in one unit to a place in the same or a later one, and
/// the words, each unit's on a line of its own (the web's `passageOf`, `SelectionHighlight.tsx`).
struct Passage: Equatable {
    var reply: Int?
    var unit: Int
    var start: Int
    var end: Int
    /// The unit it ends in, if that is a later one.
    var endUnit: Int?
    var quote: String

    init(reply: Int?, unit: Int, start: Int, end: Int, endUnit: Int? = nil, quote: String) {
        (self.reply, self.unit, self.start, self.end, self.endUnit, self.quote) = (reply, unit, start, end, endUnit, quote)
    }

    /// What is chosen of some units, without the space round it; nil if it has no words.
    init?(reply: Int?, _ pieces: [(unit: Int, start: Int, words: String)]) {
        let blank = { (piece: (unit: Int, start: Int, words: String)) in piece.words.allSatisfy(\.isWhitespace) }
        let kept = pieces.drop(while: blank).reversed().drop(while: blank).reversed()
        guard let first = kept.first, let last = kept.last else { return nil }
        let before = first.words.prefix { $0.isWhitespace }.utf16.count
        let after = last.words.reversed().prefix { $0.isWhitespace }.reduce(0) { $0 + String($1).utf16.count }
        self.init(
            reply: reply, unit: first.unit, start: first.start + before, end: last.start + last.words.utf16.count - after,
            endUnit: last.unit == first.unit ? nil : last.unit,
            quote: kept.map(\.words).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

/// The units of one text that are drawn, by their numbers: what a selection runs over.
@MainActor final class Chosen {
    fileprivate struct Unit { weak var view: MarkedText? }
    fileprivate var units: [Int: Unit] = [:]
    var reply: Int?
    var actions: TextActions?

    func placed(_ unit: Int, _ view: MarkedText) { units[unit] = Unit(view: view) }
    func gone(_ unit: Int, _ view: MarkedText) { if units[unit]?.view === view { units[unit] = nil } }

    /// Each unit in turn, with where it begins among all their characters: one stands between two.
    fileprivate var all: [(unit: Int, view: MarkedText, from: Int)] {
        var at = 0
        return units.sorted { $0.key < $1.key }.compactMap { number, unit in
            guard let view = unit.view, view.window != nil else { return nil }
            defer { at += view.own.length + 1 }
            return (number, view, at)
        }
    }
}

extension EnvironmentValues {
    /// The text this unit is one of, where words can be chosen over several.
    @Entry var chosen: Chosen?
}

extension View {
    /// Lets words be chosen across the units of text in it, as in one text.
    func choosing(reply: Int? = nil, _ actions: TextActions?) -> some View { modifier(Choosing(reply: reply, actions: actions)) }
}

private struct Choosing: ViewModifier {
    let reply: Int?
    let actions: TextActions?
    @State private var chosen = Chosen()

    func body(content: Content) -> some View {
        content
            .environment(\.chosen, actions?.highlight == nil ? nil : chosen)
            .background { if let actions, actions.highlight != nil { Ground(chosen: chosen, reply: reply, actions: actions).accessibilityHidden(true) } }
    }
}

private struct Ground: UIViewRepresentable {
    let chosen: Chosen
    let reply: Int?
    let actions: TextActions

    func makeUIView(context _: Context) -> ChoosingView { ChoosingView(chosen) }
    func updateUIView(_: ChoosingView, context _: Context) { (chosen.reply, chosen.actions) = (reply, actions) }
}

/// Lies under the units of a text and is, to iOS, one text with the words of them all: the
/// system's own selection, its handles and its menu then cross from one to the next. The units
/// let every touch through that is not on a link or a mark.
final class ChoosingView: UIView, @preconcurrency UITextInput {
    private final class Place: UITextPosition {
        let at: Int
        init(_ at: Int) { self.at = at }
    }

    private final class Span: UITextRange {
        let from: Int, to: Int
        init(_ a: Int, _ b: Int) { (from, to) = (min(a, b), max(a, b)) }
        override var start: UITextPosition { Place(from) }
        override var end: UITextPosition { Place(to) }
        override var isEmpty: Bool { from == to }
    }

    private final class Rect: UITextSelectionRect {
        private let box: CGRect, first: Bool, last: Bool
        init(_ box: CGRect, first: Bool, last: Bool) { (self.box, self.first, self.last) = (box, first, last) }
        override var rect: CGRect { box }
        override var writingDirection: NSWritingDirection { .natural }
        override var containsStart: Bool { first }
        override var containsEnd: Bool { last }
        override var isVertical: Bool { false }
    }

    private let chosen: Chosen
    private var range = Span(0, 0)

    init(_ chosen: Chosen) {
        self.chosen = chosen
        super.init(frame: .zero)
        backgroundColor = .clear
        let choosing = UITextInteraction(for: .nonEditable)
        choosing.textInput = self
        addInteraction(choosing)
    }

    required init?(coder _: NSCoder) { nil }

    // The units are read out: this would say every word of them a second time. UIKit answers these
    // anew for whatever takes text, so that setting them is not enough.
    override var isAccessibilityElement: Bool { get { false } set {} }
    override var accessibilityElementsHidden: Bool { get { true } set {} }
    override var accessibilityValue: String? { get { nil } set {} }
    override var accessibilityElements: [Any]? { get { [] } set {} }
    override var automationElements: [Any]? { get { [] } set {} }

    override var canBecomeFirstResponder: Bool { true }
    /// Nothing is typed here: no keyboard comes, nor the bar an iPad has for one.
    override var inputView: UIView? { nothing }
    private let nothing = UIView()
    var isEditable: Bool { false }

    override func resignFirstResponder() -> Bool {
        if !range.isEmpty { choose(Span(0, 0)) }
        return super.resignFirstResponder()
    }

    // MARK: What is chosen

    private func choose(_ now: Span) {
        inputDelegate?.selectionWillChange(self)
        range = now
        inputDelegate?.selectionDidChange(self)
    }

    /// The part of each unit in a range, with the space a paragraph ends in left out.
    private func pieces(_ span: Span) -> [(unit: Int, view: MarkedText, range: Range<Int>)] {
        chosen.all.compactMap { unit, view, from in
            let (a, b) = (max(span.from - from, 0), min(span.to - from, view.own.length))
            return a < b ? (unit, view, a..<b) : nil
        }
    }

    private var passage: Passage? {
        Passage(reply: chosen.reply, pieces(range).map { unit, view, range in
            (unit, range.lowerBound, view.own.substring(with: NSRange(location: range.lowerBound, length: range.count)))
        })
    }

    func editMenu(for _: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let passage, let actions = chosen.actions else { return UIMenu(children: suggestedActions) }
        // Not inside words that already are highlighted: that would keep a second, redundant one.
        let marked = passage.endUnit == nil && pieces(range).contains { _, view, range in
            view.marked.contains { $0.kind == .highlight && $0.range.overlaps(range) }
        }
        return choices(passage, actions, marked: marked, then: suggestedActions) { [weak self] in self?.choose(Span(0, 0)) }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(copy(_:)) ? !range.isEmpty : super.canPerformAction(action, withSender: sender)
    }

    override func copy(_: Any?) { UIPasteboard.general.string = passage?.quote }

    // MARK: What iOS asks of a text

    private var length: Int { chosen.all.last.map { $0.from + $0.view.own.length } ?? 0 }
    private func at(_ place: UITextPosition) -> Int { (place as? Place)?.at ?? 0 }
    private func span(_ range: UITextRange) -> Span { range as? Span ?? Span(at(range.start), at(range.end)) }

    var selectedTextRange: UITextRange? {
        get { range }
        set { choose(newValue.map(span) ?? Span(0, 0)) }
    }

    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var beginningOfDocument: UITextPosition { Place(0) }
    var endOfDocument: UITextPosition { Place(length) }
    var hasText: Bool { length > 0 }

    func text(in range: UITextRange) -> String? {
        let span = span(range)
        let whole = chosen.all.map { $0.view.own as String }.joined(separator: "\n") as NSString
        let to = min(span.to, whole.length)
        return span.from < to ? whole.substring(with: NSRange(location: span.from, length: to - span.from)) : ""
    }

    func textRange(from: UITextPosition, to: UITextPosition) -> UITextRange? { Span(at(from), at(to)) }

    func position(from: UITextPosition, offset: Int) -> UITextPosition? {
        let to = at(from) + offset
        return (0...length).contains(to) ? Place(to) : nil
    }

    func position(from: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: return position(from: from, offset: -offset)
        case .right: return position(from: from, offset: offset)
        default:
            let caret = caretRect(for: from)
            return closestPosition(to: CGPoint(x: caret.midX, y: caret.midY + CGFloat(direction == .up ? -offset : offset) * caret.height * 1.4))
        }
    }

    func compare(_ a: UITextPosition, to b: UITextPosition) -> ComparisonResult {
        at(a) < at(b) ? .orderedAscending : at(a) > at(b) ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to: UITextPosition) -> Int { at(to) - at(from) }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        [.left, .up].contains(direction) ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        [.left, .up].contains(direction) ? Span(0, at(position)) : Span(at(position), length)
    }

    // MARK: Where the words are

    /// The box of each line of text that a range is on.
    private func boxes(_ span: Span) -> [CGRect] {
        pieces(span).flatMap { _, view, range in Shapes.lines(view.boxes(of: range)).map { view.convert($0, to: self) } }
    }

    func firstRect(for range: UITextRange) -> CGRect { boxes(span(range)).first ?? .zero }

    func caretRect(for position: UITextPosition) -> CGRect {
        let at = at(position)
        guard let (_, view, from) = chosen.all.last(where: { $0.from <= at }) else { return .zero }
        let place = min(at - from, view.own.length)
        // Before the character there, or after the last one.
        let ahead = place < view.own.length ? view.boxes(of: place..<(place + 1)).first : nil
        let behind = ahead == nil && place > 0 ? view.boxes(of: (place - 1)..<place).last : nil
        guard let box = ahead ?? behind else { return view.convert(CGRect(x: 0, y: 0, width: 2, height: 20), to: self) }
        return view.convert(CGRect(x: ahead == nil ? box.maxX : box.minX, y: box.minY, width: 2, height: box.height), to: self)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        let boxes = boxes(span(range))
        return boxes.enumerated().map { Rect($1, first: $0 == 0, last: $0 == boxes.count - 1) }
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        func away(_ view: MarkedText) -> CGFloat {
            let frame = view.convert(view.bounds, to: self)
            let (up, side) = (max(frame.minY - point.y, point.y - frame.maxY, 0), max(frame.minX - point.x, point.x - frame.maxX, 0))
            return up * 1000 + side
        }
        guard let (_, view, from) = chosen.all.min(by: { away($0.view) < away($1.view) }) else { return nil }
        let here = convert(point, to: view)
        // Beside a unit is the end of its line there; above or below it, its start or its end.
        if here.y < 0 { return Place(from) }
        if here.y > view.bounds.maxY { return Place(from + view.own.length) }
        guard let near = view.closestPosition(to: here) else { return Place(from) }
        let drawn = view.offset(from: view.beginningOfDocument, to: near)
        return Place(from + min(view.composed.source(of: NSRange(location: drawn, length: 0)).lowerBound, view.own.length))
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        let span = span(range)
        return closestPosition(to: point).map { Place(min(max(at($0), span.from), span.to)) }
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let near = closestPosition(to: point) else { return nil }
        return at(near) < length ? Span(at(near), at(near) + 1) : nil
    }

    // MARK: What a text that is typed in needs

    var markedTextRange: UITextRange? { nil }
    var markedTextStyle: [NSAttributedString.Key: Any]?
    func setMarkedText(_: String?, selectedRange _: NSRange) {}
    func unmarkText() {}
    func replace(_: UITextRange, withText _: String) {}
    func insertText(_: String) {}
    func deleteBackward() {}
    func baseWritingDirection(for _: UITextPosition, in _: UITextStorageDirection) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_: NSWritingDirection, for _: UITextRange) {}
}

/// What can be done with chosen words, before what iOS offers itself.
@MainActor func choices(_ passage: Passage, _ actions: TextActions, marked: Bool, then others: [UIMenuElement], done: @escaping () -> Void) -> UIMenu {
    func action(_ title: String, _ picture: String, _ act: ((Passage) -> Void)?) -> UIAction? {
        act.map { act in
            UIAction(title: title, image: UIImage(systemName: picture)) { _ in
                act(passage)
                done()
            }
        }
    }
    let own = [action("Highlight", "highlighter", marked ? nil : actions.highlight), action("Note", "note.text", marked ? nil : actions.note), action("Explain", "lightbulb", actions.explain), action("Fact check", "checkmark.seal", actions.check), action("Read from here", "headphones", passage.reply == nil ? actions.listen : nil)]
    return UIMenu(children: own.compactMap(\.self) + others)
}
