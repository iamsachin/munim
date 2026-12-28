import SwiftUI
import UIKit

/// A book's pages, turned with a finger. Each page is a text of the system's own, so its words
/// can be chosen, looked at closely and read aloud.
struct BookPager: UIViewControllerRepresentable {
    let reading: BookReading
    /// Read here, so that SwiftUI calls again when it changes.
    let version: Int
    /// The room beside the words, which is part of the page: a thumb turns it from there.
    let margin: CGFloat
    let gap: CGFloat
    let accent: UIColor
    let tapped: (Tap) -> Void
    /// A page was turned with a finger.
    let turned: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    enum Tap { case back, on, middle }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        pager.view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.delegate = context.coordinator
        pager.view.addGestureRecognizer(tap)
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        let its = context.coordinator
        its.parent = self
        guard its.version != version, reading.laidOut(reading.leaf.part) != nil else { return }
        its.version = version
        let by = reading.turning
        pager.setViewControllers([its.leaf(reading.leaf)], direction: by < 0 ? .reverse : .forward, animated: by != 0 && !still)
    }

    @MainActor final class Coordinator: BookTextDelegate, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: BookPager
        var version = -1
        /// A page is made once for each laying out: a column of text belongs to one view.
        private var made: [BookReading.Leaf: LeafController] = [:]

        init(_ parent: BookPager) {
            self.parent = parent
            super.init(parent.reading)
        }

        func leaf(_ leaf: BookReading.Leaf) -> LeafController {
            guard let part = parent.reading.laidOut(leaf.part) else { return LeafController(leaf, part: nil, across: 1, margin: 0, gap: 0, accent: parent.accent, delegate: self) }
            if let ready = made[leaf], ready.part === part { return ready }
            // Those of an earlier size, and of parts long passed, are let go.
            made = made.filter { $0.value.part === parent.reading.laidOut($0.key.part) && abs($0.key.part - leaf.part) < 2 }
            let page = LeafController(leaf, part: part, across: parent.reading.across, margin: parent.margin, gap: parent.gap, accent: parent.accent, delegate: self)
            made[leaf] = page
            return page
        }

        func pageViewController(_: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
            (page as? LeafController).flatMap { parent.reading.before($0.leaf) }.map(leaf)
        }

        func pageViewController(_: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
            (page as? LeafController).flatMap { parent.reading.after($0.leaf) }.map(leaf)
        }

        func pageViewController(_ pager: UIPageViewController, didFinishAnimating _: Bool, previousViewControllers _: [UIViewController], transitionCompleted done: Bool) {
            guard done, let page = pager.viewControllers?.first as? LeafController, page.leaf != parent.reading.leaf else { return }
            parent.reading.looked?()
            parent.reading.settle(page.leaf, keep: true)
            parent.turned()
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view, !pressed(tap) else { return }
            let x = tap.location(in: view).x / max(1, view.bounds.width)
            parent.tapped(x < 0.2 ? .back : x > 0.8 ? .on : .middle)
        }
    }
}

/// What the pages and the scrolled text do alike: links, the menu over chosen words, and a tap on
/// a highlight.
@MainActor class BookTextDelegate: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
    let reading: BookReading

    init(_ reading: BookReading) { self.reading = reading }

    /// The text under a tap, and the character there, if a word is really under it.
    private func under(_ tap: UIGestureRecognizer) -> (text: PageText, index: Int)? {
        guard let view = tap.view, let text = view.hitTest(tap.location(in: view), with: nil)?.closest(PageText.self) else { return nil }
        let at = tap.location(in: text)
        let point = CGPoint(x: at.x - text.textContainerInset.left, y: at.y - text.textContainerInset.top)
        guard text.textStorage.length > 0 else { return nil }
        let index = text.layoutManager.characterIndex(for: point, in: text.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        let glyph = NSRange(location: text.layoutManager.glyphIndexForCharacter(at: min(index, text.textStorage.length - 1)), length: 1)
        return text.layoutManager.boundingRect(forGlyphRange: glyph, in: text.textContainer).insetBy(dx: -6, dy: -4).contains(point) ? (text, index) : nil
    }

    /// Whether a tap was on a highlight, whose note is then shown.
    func pressed(_ tap: UIGestureRecognizer) -> Bool {
        guard let (text, index) = under(tap), let part = text.part, let id = reading.highlight(at: text.base + index, in: part) else { return false }
        reading.noting = id
        return true
    }

    /// When the finger came down, and whether words were chosen then.
    private var down = (at: Date.distantPast, chosen: false)

    func gestureRecognizer(_ tap: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        down = (.now, (touch.view?.closest(PageText.self)?.selectedRange.length ?? 0) > 0)
        return true
    }

    /// A tap on a link, or one that lets go of chosen words, is the text's own. A long press is no
    /// tap: it has just chosen a word.
    func gestureRecognizerShouldBegin(_ tap: UIGestureRecognizer) -> Bool {
        guard Date.now.timeIntervalSince(down.at) < 0.4 else { return false }
        guard let view = tap.view, let text = view.hitTest(tap.location(in: view), with: nil)?.closest(PageText.self) else { return true }
        if down.chosen {
            text.selectedRange = NSRange(location: text.selectedRange.location, length: 0)
            return false
        }
        return under(tap).map { $0.text.textStorage.attribute(.link, at: min($0.index, $0.text.textStorage.length - 1), effectiveRange: nil) == nil } ?? true
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    func textView(_: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = item.content else { return defaultAction }
        guard url.scheme == "munim-place" else { return UIAction { [weak self] _ in self?.reading.leaving = url } }
        let unit = Int(url.absoluteString.dropFirst("munim-place:".count)) ?? 0
        return UIAction { [weak self] _ in self?.reading.jump(unit: unit) }
    }

    /// The book's own actions come first; Copy, Look Up and the rest are the system's.
    func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let page = view as? PageText, let part = page.part, let passage = reading.passage(page.there(range), in: part) else { return nil }
        let done = { view.selectedRange = NSRange(location: range.location, length: 0) }
        return UIMenu(children: [
            UIAction(title: "Highlight") { [reading] _ in done(); reading.highlight(passage) },
            UIAction(title: "Note") { [reading] _ in done(); reading.highlight(passage, note: true) },
            UIAction(title: "Explain") { [reading] _ in
                let words = view.selectedTextRange.map { view.selectionRects(for: $0).map(\.rect).filter { !$0.isEmpty } } ?? []
                let at = words.dropFirst().reduce(words.first ?? view.bounds) { $0.union($1) }
                done()
                reading.explaining = BookWords(passage: passage, at: view.convert(at, to: nil))
            },
            UIAction(title: "Ask") { [reading] _ in done(); reading.asking = passage },
            UIAction(title: "Read from here") { [reading] _ in done(); reading.aloud = reading.letters(at: page.base + range.location, in: part) },
        ] + suggestedActions)
    }
}

extension UIView {
    func closest<V: UIView>(_: V.Type) -> V? { (self as? V) ?? superview?.closest(V.self) }
}

extension UITextView {
    /// A page of a book: read and chosen from, and never typed in. `range` is what is on it.
    static func page(_ frame: CGRect, of part: BookPart, column n: Int, accent: UIColor, delegate: any UITextViewDelegate) -> UITextView {
        let (storage, column) = part.alone(n)
        let text = PageText(frame: frame, textContainer: column)
        text.held = storage
        text.range = part.ranges[n]
        text.part = part
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.adjustsFontForContentSizeCategory = false
        text.linkTextAttributes = [.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        text.tintColor = accent
        text.delegate = delegate
        part.drawn(on: text)
        return text
    }
}

/// The view of one page, with a text of its own that begins at `range` in the part's. The text
/// runs on a little out of sight, which is neither read out nor chosen.
final class PageText: UITextView {
    var range = NSRange()
    /// A text view does not keep its own text alive.
    var held: NSTextStorage?
    var base: Int { range.location }

    /// Some characters of the part, as this page's own text counts them.
    func here(_ range: NSRange) -> NSRange {
        let both = NSIntersectionRange(range, self.range)
        return both.length == 0 ? NSRange(location: 0, length: 0) : NSRange(location: both.location - base, length: both.length)
    }

    /// Some characters of this page, as the part counts them.
    func there(_ own: NSRange) -> NSRange { NSIntersectionRange(NSRange(location: own.location + base, length: own.length), range) }
    weak var part: BookPart?
    let said = SaidMarks()

    override var accessibilityValue: String? {
        get { (textStorage.string as NSString).substring(with: here(range)) }
        set {}
    }
}

/// One page, or two side by side.
final class LeafController: UIViewController {
    let leaf: BookReading.Leaf
    let part: BookPart?
    private let across: Int
    private let margin: CGFloat
    private let gap: CGFloat
    private let accent: UIColor
    private weak var delegate: (any UITextViewDelegate)?

    init(_ leaf: BookReading.Leaf, part: BookPart?, across: Int, margin: CGFloat, gap: CGFloat, accent: UIColor, delegate: any UITextViewDelegate) {
        (self.leaf, self.part, self.across, self.margin, self.gap, self.accent, self.delegate) = (leaf, part, across, margin, gap, accent, delegate)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("made in code alone") }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let part, let delegate else { return }
        for n in 0..<across where part.columns.indices.contains(leaf.first + n) {
            let frame = CGRect(origin: CGPoint(x: margin + CGFloat(n) * (part.page.width + gap), y: 0), size: part.page)
            view.addSubview(UITextView.page(frame, of: part, column: leaf.first + n, accent: accent, delegate: delegate))
        }
    }
}

/// The same book scrolled: one part at a time, as one long page.
struct BookScroll: UIViewRepresentable {
    let reading: BookReading
    let version: Int
    let accent: UIColor
    let margin: CGFloat
    let tapped: () -> Void
    /// Whether its last line is in sight, which is when the way on is shown.
    @Binding var atEnd: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Room {
        let room = Room()
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.delegate = context.coordinator
        room.addGestureRecognizer(tap)
        return room
    }

    func updateUIView(_ room: Room, context: Context) {
        let its = context.coordinator
        its.parent = self
        guard its.version != version, let part = reading.laidOut(reading.leaf.part), !part.columns.isEmpty else { return }
        its.version = version
        let start = reading.book.parts[reading.leaf.part].start
        let index = part.text.index(letters: reading.target - start)
        // Only once it has a size: until then there is no place to scroll to.
        room.settled = { [weak its] in its?.text.map { its?.go(to: index, in: $0) } }
        if its.part === part {
            room.setNeedsLayout()
            return
        }
        its.text?.removeFromSuperview()
        let text = UITextView.page(room.bounds, of: part, column: 0, accent: accent, delegate: its)
        text.isScrollEnabled = true
        text.alwaysBounceVertical = true
        text.showsVerticalScrollIndicator = false
        text.textContainerInset = UIEdgeInsets(top: 12, left: margin, bottom: 140, right: margin)
        (text as? PageText).map(part.drawn)
        text.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        room.addSubview(text)
        (its.part, its.text, its.number) = (part, text, reading.leaf.part)
        room.setNeedsLayout()
    }

    final class Room: UIView {
        var settled: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.height > 0, let settled else { return }
            self.settled = nil
            settled()
        }
    }

    @MainActor final class Coordinator: BookTextDelegate {
        var parent: BookScroll
        var version = -1
        var part: BookPart?
        var number = 0
        weak var text: UITextView?

        init(_ parent: BookScroll) {
            self.parent = parent
            super.init(parent.reading)
        }

        @objc func tap(_ tap: UITapGestureRecognizer) { if !pressed(tap) { parent.tapped() } }

        func go(to index: Int, in text: UITextView) {
            let glyph = text.layoutManager.glyphIndexForCharacter(at: min(index, max(0, text.textStorage.length - 1)))
            let line = text.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            text.layoutIfNeeded()
            // Its own height is told late; the text's is known.
            let height = text.layoutManager.usedRect(for: text.textContainer).height + text.textContainerInset.top + text.textContainerInset.bottom
            if text.contentSize.height < height { text.contentSize.height = height }
            let most = max(0, height - text.bounds.height)
            text.setContentOffset(CGPoint(x: 0, y: index == 0 ? 0 : min(most, line.minY)), animated: false)
            tell(text, keep: false)
        }

        private func tell(_ text: UITextView, keep: Bool) {
            func character(_ y: CGFloat) -> Int {
                text.layoutManager.characterIndex(for: CGPoint(x: 1, y: y - text.textContainerInset.top), in: text.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            }
            let (top, foot) = (text.contentOffset.y, text.contentOffset.y + text.bounds.height)
            let end = foot >= text.contentSize.height - text.textContainerInset.bottom
            if keep { parent.reading.looked?() }
            parent.reading.scrolled(from: character(top + 14), to: end ? text.textStorage.length : character(foot), in: number, keep: keep)
            // Not while SwiftUI is drawing.
            Task { if self.parent.atEnd != end { self.parent.atEnd = end } }
        }

        func scrollViewDidEndDecelerating(_ view: UIScrollView) { (view as? UITextView).map { tell($0, keep: true) } }
        func scrollViewDidEndDragging(_ view: UIScrollView, willDecelerate goes: Bool) { if !goes { (view as? UITextView).map { tell($0, keep: true) } } }
    }
}
