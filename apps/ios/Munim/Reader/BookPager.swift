import SwiftUI
import UIKit

/// A book's pages, turned with a finger. Each page is a text of the system's own, so its words
/// can be chosen, looked at closely and read aloud.
struct BookPager: UIViewControllerRepresentable {
    let reading: BookReading
    /// Read here, so that SwiftUI calls again when it changes.
    let version: Int
    let gap: CGFloat
    let accent: UIColor
    let tapped: (Tap) -> Void
    /// A page was turned with a finger.
    let turned: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    enum Tap { case back, on, middle }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 40])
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

    @MainActor final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate, UITextViewDelegate {
        var parent: BookPager
        var version = -1
        /// A page is made once for each laying out: a column of text belongs to one view.
        private var made: [BookReading.Leaf: LeafController] = [:]

        init(_ parent: BookPager) { self.parent = parent }

        func leaf(_ leaf: BookReading.Leaf) -> LeafController {
            guard let part = parent.reading.laidOut(leaf.part) else { return LeafController(leaf, part: nil, across: 1, gap: 0, accent: parent.accent, delegate: self) }
            if let ready = made[leaf], ready.part === part { return ready }
            // Those of an earlier size, and of parts long passed, are let go.
            made = made.filter { $0.value.part === parent.reading.laidOut($0.key.part) && abs($0.key.part - leaf.part) < 2 }
            let page = LeafController(leaf, part: part, across: parent.reading.across, gap: parent.gap, accent: parent.accent, delegate: self)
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
            parent.reading.settle(page.leaf, keep: true)
            parent.turned()
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view else { return }
            let x = tap.location(in: view).x / max(1, view.bounds.width)
            parent.tapped(x < 0.2 ? .back : x > 0.8 ? .on : .middle)
        }

        /// A tap on a link, or one that lets go of chosen words, is the text's own.
        func gestureRecognizerShouldBegin(_ tap: UIGestureRecognizer) -> Bool {
            guard let view = tap.view, let text = view.hitTest(tap.location(in: view), with: nil)?.closest(UITextView.self) else { return true }
            if text.selectedRange.length > 0 {
                text.selectedRange = NSRange(location: text.selectedRange.location, length: 0)
                return false
            }
            return text.link(at: tap.location(in: text)) == nil
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

        func textView(_: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = item.content, url.scheme == "munim-place", let unit = Int(url.absoluteString.dropFirst("munim-place:".count)) else { return defaultAction }
            return UIAction { [weak self] _ in self?.parent.reading.jump(unit: unit) }
        }
    }
}

extension UIView {
    func closest<V: UIView>(_: V.Type) -> V? { (self as? V) ?? superview?.closest(V.self) }
}

extension UITextView {
    /// The link under a point, if there is one.
    func link(at point: CGPoint) -> Any? {
        let index = layoutManager.characterIndex(for: point, in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < textStorage.length else { return nil }
        let line = layoutManager.boundingRect(forGlyphRange: NSRange(location: layoutManager.glyphIndexForCharacter(at: index), length: 1), in: textContainer)
        return line.insetBy(dx: -8, dy: -8).contains(point) ? textStorage.attribute(.link, at: index, effectiveRange: nil) : nil
    }

    /// A page of a book: read and chosen from, and never typed in. `range` is what is on it.
    static func page(_ frame: CGRect, column: NSTextContainer, range: NSRange, accent: UIColor, delegate: any UITextViewDelegate) -> UITextView {
        let text = PageText(frame: frame, textContainer: column)
        text.range = range
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.adjustsFontForContentSizeCategory = false
        text.linkTextAttributes = [.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        text.tintColor = accent
        text.delegate = delegate
        return text
    }
}

/// The view of one page. All pages of a part share one text, which the system would read out whole
/// on each of them.
private final class PageText: UITextView {
    var range = NSRange()

    override var accessibilityValue: String? {
        get { (textStorage.string as NSString).substring(with: NSIntersectionRange(range, NSRange(location: 0, length: textStorage.length))) }
        set {}
    }
}

/// One page, or two side by side.
final class LeafController: UIViewController {
    let leaf: BookReading.Leaf
    let part: BookPart?
    private let across: Int
    private let gap: CGFloat
    private let accent: UIColor
    private weak var delegate: (any UITextViewDelegate)?

    init(_ leaf: BookReading.Leaf, part: BookPart?, across: Int, gap: CGFloat, accent: UIColor, delegate: any UITextViewDelegate) {
        (self.leaf, self.part, self.across, self.gap, self.accent, self.delegate) = (leaf, part, across, gap, accent, delegate)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("made in code alone") }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let part, let delegate else { return }
        for n in 0..<across where part.columns.indices.contains(leaf.first + n) {
            let frame = CGRect(origin: CGPoint(x: CGFloat(n) * (part.page.width + gap), y: 0), size: part.page)
            view.addSubview(UITextView.page(frame, column: part.columns[leaf.first + n], range: part.ranges[leaf.first + n], accent: accent, delegate: delegate))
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

    func makeUIView(context: Context) -> UIView {
        let room = UIView()
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.delegate = context.coordinator
        room.addGestureRecognizer(tap)
        return room
    }

    func updateUIView(_ room: UIView, context: Context) {
        let its = context.coordinator
        its.parent = self
        guard its.version != version, let part = reading.laidOut(reading.leaf.part), let column = part.columns.first else { return }
        its.version = version
        let start = reading.book.parts[reading.leaf.part].start
        let index = part.text.index(letters: reading.seen.lowerBound - start)
        if its.part === part, let text = its.text {
            its.go(to: index, in: text)
            return
        }
        its.text?.removeFromSuperview()
        let text = UITextView.page(room.bounds, column: column, range: part.ranges[0], accent: accent, delegate: its)
        text.isScrollEnabled = true
        text.alwaysBounceVertical = true
        text.showsVerticalScrollIndicator = false
        text.textContainerInset = UIEdgeInsets(top: 12, left: margin, bottom: 140, right: margin)
        text.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        room.addSubview(text)
        (its.part, its.text, its.number) = (part, text, reading.leaf.part)
        text.layoutIfNeeded()
        its.go(to: index, in: text)
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: BookScroll
        var version = -1
        var part: BookPart?
        var number = 0
        weak var text: UITextView?

        init(_ parent: BookScroll) { self.parent = parent }

        @objc func tap() { parent.tapped() }

        func gestureRecognizerShouldBegin(_ tap: UIGestureRecognizer) -> Bool {
            guard let text else { return true }
            if text.selectedRange.length > 0 {
                text.selectedRange = NSRange(location: text.selectedRange.location, length: 0)
                return false
            }
            return text.link(at: tap.location(in: text).inside(text)) == nil
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

        func go(to index: Int, in text: UITextView) {
            let glyph = text.layoutManager.glyphIndexForCharacter(at: min(index, max(0, text.textStorage.length - 1)))
            let line = text.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let most = max(0, text.contentSize.height - text.bounds.height)
            text.setContentOffset(CGPoint(x: 0, y: index == 0 ? 0 : min(most, line.minY)), animated: false)
            tell(text, keep: false)
        }

        private func tell(_ text: UITextView, keep: Bool) {
            func character(_ y: CGFloat) -> Int {
                text.layoutManager.characterIndex(for: CGPoint(x: 1, y: y - text.textContainerInset.top), in: text.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            }
            let (top, foot) = (text.contentOffset.y, text.contentOffset.y + text.bounds.height)
            let end = foot >= text.contentSize.height - text.textContainerInset.bottom
            parent.reading.scrolled(from: character(top + 14), to: end ? text.textStorage.length : character(foot), in: number, keep: keep)
            // Not while SwiftUI is drawing.
            Task { if self.parent.atEnd != end { self.parent.atEnd = end } }
        }

        func scrollViewDidEndDecelerating(_ view: UIScrollView) { (view as? UITextView).map { tell($0, keep: true) } }
        func scrollViewDidEndDragging(_ view: UIScrollView, willDecelerate goes: Bool) { if !goes { (view as? UITextView).map { tell($0, keep: true) } } }

        func textView(_: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = item.content, url.scheme == "munim-place", let unit = Int(url.absoluteString.dropFirst("munim-place:".count)) else { return defaultAction }
            return UIAction { [weak self] _ in self?.parent.reading.jump(unit: unit) }
        }
    }
}

@MainActor private extension CGPoint {
    /// A point of a scrolled text, in its text's own measure.
    func inside(_ text: UITextView) -> CGPoint { CGPoint(x: x - text.textContainerInset.left, y: y - text.textContainerInset.top) }
}
