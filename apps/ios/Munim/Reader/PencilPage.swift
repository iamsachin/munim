import SwiftUI
import UIKit

// MARK: The line being drawn

/// Follows one touch of the Pencil (or of a finger, if the owner chose so) as a line. It waits
/// until the touch moves, so that a tap is still a tap; one held still is left to the text,
/// which selects words by it.
final class StrokeRecognizer: UIGestureRecognizer {
    var starts: (CGPoint) -> Paper.Start = { _ in .moved }
    var moved: ([CGPoint]) -> Void = { _ in }
    var ended: ([CGPoint]?) -> Void = { _ in }
    /// Where the touch being read is, on the page.
    var place: () -> CGPoint = { .zero }
    private var touch: UITouch?
    private var read: UITouch?
    private var points: [CGPoint] = []
    private var began: TimeInterval = 0

    override func location(in view: UIView?) -> CGPoint { (read ?? touch)?.preciseLocation(in: view) ?? super.location(in: view) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // A second finger is there to scroll.
        guard touch == nil, let first = touches.first, touches.count == 1 else { return state = state == .possible ? .failed : .cancelled }
        touch = first
        began = first.timestamp
        pencilIsHere(first)
        points = [place()]
        switch starts(points[0]) {
        case .ignore: state = .failed
        case .now:
            state = .began
            moved(points)
        case .moved: break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        pencilIsHere(touch)
        for each in event.coalescedTouches(for: touch) ?? [touch] {
            read = each
            let point = place()
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) >= 0.8 { points.append(point) }
        }
        read = nil
        if state == .possible {
            guard let first = points.first, points.contains(where: { hypot($0.x - first.x, $0.y - first.y) > 5 }) else { return }
            if touch.timestamp - began > 0.45 { return state = .failed }
            state = .began
        } else {
            state = .changed
        }
        moved(points)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        guard state != .possible else { return state = .failed }
        state = .ended
        ended(points)
    }

    override func touchesCancelled(_: Set<UITouch>, with _: UIEvent) {
        if state != .possible { ended(nil) }
        state = state == .possible ? .failed : .cancelled
    }

    /// A hand that lay down first may be scrolling already: that ends as the Pencil comes.
    private func pencilIsHere(_ touch: UITouch) {
        guard touch.type == .pencil else { return }
        PalmGuard.pencil = touch.timestamp
        guard touch.phase == .began, let pan = view?.closest(UIScrollView.self)?.panGestureRecognizer, pan.state == .began || pan.state == .changed else { return }
        pan.isEnabled = false
        pan.isEnabled = true
    }

    override func reset() {
        super.reset()
        (touch, read, points) = (nil, nil, [])
    }

    /// Scrolling waits for this to say the touch is no line. A finger is never asked about, so
    /// it scrolls as it always did.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    override func canBePrevented(by _: UIGestureRecognizer) -> Bool { false }
}

/// Keeps a hand that rests on the page from doing anything while the Pencil is at work (owner's
/// request, 2026-12-28): what touches the page with the Pencil down, or just after, or is far too
/// wide for a finger, is taken here, and so presses and scrolls nothing.
final class PalmGuard: UIGestureRecognizer {
    /// When the Pencil last touched the page. A hand stays down between two words.
    static var pencil: TimeInterval = 0
    static let rests = 0.9
    /// Points: a fingertip is about 10 to 25 across from its middle, the side of a hand far more.
    static let wide: CGFloat = 50

    static func isPalm(radius: CGFloat, since pencil: TimeInterval) -> Bool { pencil < rests || radius > wide }

    private func look(_ touches: Set<UITouch>) {
        guard state == .possible, touches.contains(where: { Self.isPalm(radius: $0.majorRadius, since: $0.timestamp - Self.pencil) }) else { return }
        state = .began
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) { look(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with _: UIEvent) { look(touches) }
    override func touchesEnded(_: Set<UITouch>, with event: UIEvent) { finish(event) }
    override func touchesCancelled(_: Set<UITouch>, with event: UIEvent) { finish(event) }

    private func finish(_ event: UIEvent) {
        // A hand is several touches: it is over when the last has gone.
        guard (event.touches(for: self) ?? []).allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) else { return }
        state = state == .possible ? .failed : .ended
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { !(other is StrokeRecognizer) }
}

struct PalmsIgnored: UIGestureRecognizerRepresentable {
    /// Off where a finger draws: a hand and a finger cannot be told apart there.
    let on: Bool
    func makeUIGestureRecognizer(context _: Context) -> PalmGuard {
        let guarding = PalmGuard()
        guarding.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        guarding.isEnabled = on
        return guarding
    }
    func updateUIGestureRecognizer(_ guarding: PalmGuard, context _: Context) { guarding.isEnabled = on }
}

struct PencilStroke: UIGestureRecognizerRepresentable {
    let finger: Bool
    var starts: (CGPoint) -> Paper.Start = { _ in .moved }
    let moved: ([CGPoint]) -> Void
    let ended: ([CGPoint]?) -> Void

    func makeUIGestureRecognizer(context: Context) -> StrokeRecognizer {
        let recognizer = StrokeRecognizer()
        let converter = context.converter
        recognizer.place = { converter.localLocation }
        set(recognizer)
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: StrokeRecognizer, context _: Context) { set(recognizer) }

    private func set(_ recognizer: StrokeRecognizer) {
        let kinds: [UITouch.TouchType] = finger ? [.pencil, .direct] : [.pencil]
        recognizer.allowedTouchTypes = kinds.map { NSNumber(value: $0.rawValue) }
        (recognizer.starts, recognizer.moved, recognizer.ended) = (starts, moved, ended)
    }
}

/// The line under the Pencil, until it is lifted.
private struct LiveLine: View {
    @Environment(\.theme) private var theme
    let paper: Paper

    var body: some View {
        if !paper.live.isEmpty {
            let (tone, width): (Color, CGFloat) = switch paper.trace {
            case .pen: (theme.accent, 2.4)
            case .highlighter: (theme.mark, 20)
            case .eraser: (theme.dim.opacity(0.4), 14)
            case .ink: (theme.ink, 2.2)
            }
            Line(path: Path(Shapes.path(paper.live)), tone: tone, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: What was drawn

/// Lines kept as parts of a picture, drawn over it at whatever size it has.
struct Drawing: View {
    @Environment(\.theme) private var theme
    let strokes: [Api.Stroke]

    var body: some View {
        GeometryReader { room in
            let box = CGRect(origin: .zero, size: room.size)
            ForEach(Array(strokes.enumerated()), id: \.offset) { _, stroke in
                Path(Shapes.path(Shapes.points(stroke.points, in: box)))
                    .stroke(stroke.broad == true ? theme.mark : theme.accent, style: StrokeStyle(lineWidth: stroke.broad == true ? 18 : 2.4, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Handwriting, cut to what was written and never larger than it was. It is tidied, as was chosen
/// for this note, on the iPad alone (owner's decision).
struct InkPicture: View {
    @Environment(\.theme) private var theme
    let ink: Api.Ink
    /// The words read from it.
    let words: String
    private var tidying: Tidying { UIDevice.current.userInterfaceIdiom == .pad ? Tidying(ink) : .off }

    var body: some View {
        if tidying == .neat, !words.isEmpty {
            Text(words).font(.custom("BradleyHandITCTT-Bold", size: 18, relativeTo: .body)).foregroundStyle(theme.ink).multilineTextAlignment(.leading)
        } else {
            drawn
        }
    }

    @ViewBuilder private var drawn: some View {
        let lines = Tidy.writing(ink.lines.map { Shapes.points($0) }, amount: tidying.amount)
        let box = Shapes.bounds(lines.flatMap(\.self)).insetBy(dx: -3, dy: -3)
        InkShape(lines: lines, box: box)
            .stroke(theme.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .aspectRatio(max(box.width, 1) / max(box.height, 1), contentMode: .fit)
            .frame(maxWidth: box.width, maxHeight: box.height, alignment: .leading)
            .accessibilityElement()
            .accessibilityLabel(words.isEmpty ? "Handwriting" : words)
    }
}

private struct InkShape: Shape {
    let lines: [[CGPoint]]
    let box: CGRect

    nonisolated func path(in rect: CGRect) -> Path {
        let scale = rect.width / max(box.width, 1)
        return Path { path in
            for line in lines { path.addPath(Path(Shapes.path(line.map { CGPoint(x: ($0.x - box.minX) * scale, y: ($0.y - box.minY) * scale) }))) }
        }
    }
}

/// A note as it is read: its writing or its words, and how it was made.
struct NoteSaid: View {
    @Environment(\.theme) private var theme
    @Environment(Look.self) private var look
    let place: Api.HighlightPlace

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let shown = look.pencil.writing ? place.ink : nil
            if let shown { InkPicture(ink: shown, words: place.made == .written ? place.words : "") }
            // The words read from writing that is shown would only say it twice.
            if !place.words.isEmpty, shown == nil || place.made != .written {
                Text(place.words).font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(theme.ink).multilineTextAlignment(.leading)
            } else if place.words.isEmpty, shown == nil {
                Text("Not read into words yet.").font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(theme.mute)
            }
            HStack(spacing: 5) {
                Image(systemName: place.made.picture).font(.system(size: 11, weight: .semibold))
                Text(place.made.name).font(.meta(12))
            }
            .foregroundStyle(theme.mute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The page

/// A text with a margin beside it for notes, which the Pencil draws on: what scrolls.
struct PencilPage<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(Look.self) private var look
    let paper: Paper
    /// How wide the text may be.
    let column: CGFloat
    @ViewBuilder let content: Content
    @State private var margin = CGRect.zero

    /// The margin takes what the text leaves, within limits that a note can be written in.
    nonisolated static func margin(_ width: CGFloat, column: CGFloat) -> CGFloat { min(330, max(min(216, width * 0.34), width - column - 76)) }

    var body: some View {
        Columns(column: column) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Paper.space)) } action: { paper.column = $0 }
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Paper.space)) } action: { margin = $0; paper.margin = $0 }
        }
        .modifier(Long(paper: paper))
        .contentShape(.rect)
        .overlay(alignment: .topLeading) { Margin(paper: paper, left: margin.minX, width: margin.width) }
        .overlay(alignment: .topLeading) { LiveLine(paper: paper) }
        .coordinateSpace(.named(Paper.space))
        .gesture(PencilStroke(finger: look.pencil.finger, starts: paper.starts, moved: paper.moved, ended: paper.ended))
        .gesture(PalmsIgnored(on: !look.pencil.finger))
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(Paper.space)).onEnded { paper.tapped(at: $0.location) })
        .environment(\.paper, paper)
    }
}

/// The text and the margin beside it, both in the middle of the window. The two widths come from
/// the window's alone and are worked out here in one go: measured and handed back to the page,
/// they would have the text laid out again and again.
struct Columns: Layout {
    let column: CGFloat
    /// The space above and under them.
    var room: CGFloat = 24

    private func widths(_ proposal: ProposedViewSize) -> (all: CGFloat, text: CGFloat, margin: CGFloat) {
        let all = proposal.width.map { $0.isFinite && $0 > 0 ? $0 : 1000 } ?? 1000
        let margin = PencilPage<EmptyView>.margin(all, column: column)
        return (all, max(100, min(column, all - margin - 66)), margin)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let (all, text, _) = widths(proposal)
        return CGSize(width: all, height: subviews[0].sizeThatFits(.init(width: text, height: nil)).height + 2 * room)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let (all, text, margin) = widths(.init(width: bounds.width, height: nil))
        let left = bounds.minX + 30 + (all - text - margin - 66) / 2
        subviews[0].place(at: CGPoint(x: left, y: bounds.minY + room), proposal: .init(width: text, height: nil))
        subviews[1].place(at: CGPoint(x: left + text + 22, y: bounds.minY + room), proposal: .init(width: margin, height: 1))
    }
}

/// A line on the page, in a box no larger than itself: one as large as a long page would be a
/// picture as large, and in an empty one nothing is drawn.
private struct Line: View {
    let path: Path
    let tone: Color
    let style: StrokeStyle

    var body: some View {
        let box = path.boundingRect.insetBy(dx: -12, dy: -12)
        path.offsetBy(dx: -box.minX, dy: -box.minY)
            .stroke(tone, style: style)
            .frame(width: box.width, height: box.height)
            .offset(x: box.minX, y: box.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// As long as the notes beside it, and as the screen, with room at the end for the tools. It is
/// apart from the page so that a note growing draws no text again.
private struct Long: ViewModifier {
    let paper: Paper
    func body(content: Content) -> some View {
        content
            .padding(.bottom, 90)
            .frame(minHeight: max(paper.room, (paper.cards.values.map(\.maxY).max() ?? 0) + 100), alignment: .top)
    }
}

extension View {
    /// For what scrolls a page that can be drawn on: the Pencil's tools over it, and what a
    /// double tap and a squeeze of the Pencil do.
    func pencilTools(_ paper: Paper?, column: CGFloat) -> some View { modifier(PencilTools(paper: paper, column: column)) }
}

private struct PencilTools: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(Look.self) private var look
    @Environment(Reader.self) private var reader
    @Environment(Session.self) private var session
    @Environment(\.preferredPencilDoubleTapAction) private var tap
    @Environment(\.preferredPencilSqueezeAction) private var squeeze
    let paper: Paper?
    let column: CGFloat
    @State private var width: CGFloat = 0
    /// Where the tools were brought to by a squeeze.
    @State private var tip: CGPoint?
    /// The tools are a thin line until the Pencil is near, or the line is pressed.
    @State private var out = false
    @State private var near = false
    @State private var folding: Task<Void, Never>?

    func body(content: Content) -> some View {
        if let paper {
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    width = size.width
                    paper.room = size.height
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 10) {
                        if let hint = paper.hint {
                            Text(hint).modifier(Hint())
                        }
                        // One set of tools: at the tip, or here.
                        if tip == nil {
                            if out { Tools(paper: paper, chosen: fold).transition(.opacity) } else { line }
                        }
                    }
                    // Under the text, not under the margin.
                    .padding(.trailing, PencilPage<EmptyView>.margin(width, column: column) + 22)
                    .padding(.bottom, 12)
                }
                .overlay(alignment: .topLeading) {
                    if let tip {
                        Tools(paper: paper) { withAnimation { self.tip = nil } }
                            .fixedSize()
                            .position(x: min(max(tip.x, 150), max(150, width - 150)), y: max(tip.y - 60, 40))
                            .transition(.opacity)
                    }
                }
                .onContinuousHover { phase in
                    if case .active = phase {
                        guard !near else { return }
                        near = true
                        unfold()
                    } else {
                        near = false
                        fold()
                    }
                }
                .onPencilDoubleTap { _ in act(tap, at: nil) }
                .onPencilSqueeze { phase in
                    if case .ended(let value) = phase { act(squeeze, at: value.hoverPose?.location ?? CGPoint(x: width / 2, y: paper.room / 2)) }
                }
                .onAppear { (paper.look, paper.reader) = (look, reader) }
                .onDisappear {
                    paper.open(nil)
                    paper.sendSoon(after: .zero)
                }
                .onChange(of: session.returns) { paper.sendSoon(after: .zero) }
        } else {
            content
        }
    }

    private var line: some View {
        Button { unfold(); fold() } label: {
            Capsule().fill(theme.accent).frame(width: 64, height: 6).frame(width: 120, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pencil tools")
        .transition(.opacity)
    }

    private func unfold() {
        folding?.cancel()
        withAnimation(.snappy(duration: 0.18)) { out = true }
    }

    /// Puts the tools away once the Pencil has been gone for a while: it leaves for a moment
    /// with every line drawn. With VoiceOver they stay, or they would go while being read out.
    private func fold() {
        folding?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        folding = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, !near else { return }
            withAnimation(.snappy(duration: 0.18)) { (out, tip) = (false, nil) }
        }
    }

    /// What the owner chose for it in the iPad's own settings.
    private func act(_ action: PencilPreferredAction, at place: CGPoint?) {
        switch action {
        case .switchEraser: look.pencil.tool = look.pencil.tool == .eraser ? .pen : .eraser
        case .switchPrevious: look.pencil.tool = look.pencil.before
        case .ignore, .runSystemShortcut: break
        // The palettes: Munim has one, which stands in view unless it is brought to the tip.
        default:
            withAnimation { tip = tip == nil ? place : nil }
            fold()
        }
    }
}

private struct Hint: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content
            .font(.sans(14, relativeTo: .subheadline))
            .foregroundStyle(theme.bg)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(theme.ink, in: .rect(cornerRadius: 8))
    }
}

/// Pen, Highlighter and Eraser, and the way back, in pictures.
private struct Tools: View {
    @Environment(\.theme) private var theme
    @Environment(Look.self) private var look
    let paper: Paper
    /// Called once one was chosen.
    var chosen: () -> Void = {}

    var body: some View {
        HStack(spacing: 4) {
            tool(.pen, "Pen", "pencil.tip")
            tool(.highlighter, "Highlighter", "highlighter")
            tool(.eraser, "Eraser", "eraser")
            Rectangle().fill(theme.line).frame(width: 1, height: 22).padding(.horizontal, 5)
            step("Undo", "arrow.uturn.backward", !paper.past.isEmpty, paper.undo)
            step("Redo", "arrow.uturn.forward", !paper.ahead.isEmpty, paper.redo)
        }
        .buttonStyle(.plain)
        .padding(5)
        .background(theme.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pencil")
    }

    private func tool(_ tool: PencilLook.Tool, _ name: String, _ picture: String) -> some View {
        let on = look.pencil.tool == tool
        return Button {
            look.pencil.tool = tool
            chosen()
        } label: {
            face(picture)
                .foregroundStyle(on ? theme.bg : theme.mute)
                .background(on ? theme.accent : .clear, in: .rect(cornerRadius: 10))
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func step(_ name: String, _ picture: String, _ can: Bool, _ act: @escaping () -> Void) -> some View {
        Button {
            act()
            chosen()
        } label: { face(picture).foregroundStyle(theme.mute) }
            .accessibilityLabel(name)
            .disabled(!can)
            .opacity(can ? 1 : 0.4)
    }

    private func face(_ picture: String) -> some View {
        Image(systemName: picture).font(.system(size: 18)).frame(width: 46, height: 44).contentShape(.rect)
    }
}

// MARK: The margin

/// The notes beside the words they are about, each joined to them by a dotted thread.
private struct Margin: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let paper: Paper
    let left: CGFloat
    let width: CGFloat

    var body: some View {
        let shown = paper.marks.filter { paper.anchors[$0.id] != nil && ($0.place.noted || $0.id == paper.active) }
        ZStack(alignment: .topLeading) {
            threads(shown)
            Beside(left: left, width: width) {
                ForEach(shown) { mark in
                    let open = mark.id == paper.active
                    NoteCard(paper: paper, mark: mark)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Paper.space)) } action: { frame in
                            // To the point: the last trembling of a card's glide lays out no page.
                            let now = CGRect(x: frame.minX.rounded(), y: frame.minY.rounded(), width: frame.width.rounded(), height: frame.height.rounded())
                            if paper.cards[mark.id] != now { paper.cards[mark.id] = now }
                        }
                        .onDisappear { paper.cards[mark.id] = nil }
                        .layoutValue(key: Beside.Top.self, value: paper.anchors[mark.id]?.minY ?? 0)
                        .layoutValue(key: Beside.Loose.self, value: open ? paper.loose : .zero)
                        .layoutValue(key: Beside.Grown.self, value: open ? paper.grown : 0)
                        .zIndex(open ? 1 : 0)
                }
            }
            // The cards alone: the threads follow where the cards are.
            .animation(still || paper.loose != .zero || paper.grown > 0 ? nil : .snappy(duration: 0.26), value: paper.active)
        }
    }

    /// Drawn only between the text and the margin, so that no line crosses the words; to a note
    /// that was dragged over them, straight from what it is about.
    private func threads(_ shown: [Mark]) -> some View {
        ForEach(shown) { mark in
            if mark.place.mark != .note, let words = paper.anchors[mark.id], let card = paper.cards[mark.id], let path = thread(words, card) {
                Line(path: path, tone: theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
            }
        }
    }

    private func thread(_ words: CGRect, _ card: CGRect) -> Path? {
        if card.minX >= paper.column.maxX {
            let (from, to) = (CGPoint(x: paper.column.maxX + 3, y: words.midY), CGPoint(x: card.minX, y: card.minY + 16))
            return Path { path in
                path.move(to: from)
                path.addCurve(to: to, control1: CGPoint(x: from.x + 11, y: from.y), control2: CGPoint(x: from.x + 3, y: to.y))
            }
        }
        guard card.minY > words.maxY || card.maxY < words.minY else { return nil }
        let under = card.minY > words.maxY
        return Path { path in
            path.move(to: CGPoint(x: words.midX, y: under ? words.maxY + 4 : words.minY - 4))
            path.addLine(to: CGPoint(x: min(max(words.midX, card.minX + 14), card.maxX - 14), y: under ? card.minY : card.maxY))
        }
    }
}

/// Puts each note level with its words, or under the one before if that is in the way. One
/// that was dragged is where it was put.
private struct Beside: Layout {
    struct Top: LayoutValueKey { static let defaultValue: CGFloat = 0 }
    struct Loose: LayoutValueKey { static let defaultValue = CGSize.zero }
    struct Grown: LayoutValueKey { static let defaultValue: CGFloat = 0 }
    let left: CGFloat
    let width: CGFloat

    func sizeThatFits(proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize { .zero }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var free: CGFloat = 0
        for view in subviews.sorted(by: { $0[Top.self] < $1[Top.self] }) {
            let top = max(view[Top.self] - 4, free)
            let loose = view[Loose.self]
            let width = width + view[Grown.self]
            let height = view.sizeThatFits(.init(width: width, height: nil)).height
            view.place(at: CGPoint(x: bounds.minX + max(8, left + loose.width - view[Grown.self]), y: bounds.minY + max(8, top + loose.height)), proposal: .init(width: width, height: height))
            if loose == .zero { free = top + height + 10 }
        }
    }
}

/// A note in the margin. Open, it is written on, spoken to or typed in, and can be dragged.
private struct NoteCard: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let paper: Paper
    let mark: Mark
    @State private var typed = ""
    @State private var held: CGSize?
    /// The size it had when an edge was taken hold of.
    @State private var pulled: CGSize?
    @State private var refused: String?
    @State private var asked: Place?
    @FocusState private var typing: Bool

    private var place: Api.HighlightPlace { mark.place }

    var body: some View {
        Group {
            if paper.active == mark.id { open } else { closed }
        }
        .background(theme.panel, in: .rect(cornerRadius: 8))
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(paper.active == mark.id ? theme.accent : theme.line))
        .shadow(color: .black.opacity(paper.active == mark.id ? 0.3 : 0), radius: held == nil ? 14 : 24, y: 8)
        .overlay { if paper.active == mark.id, paper.mode == .write, place.ink != nil || place.words.isEmpty { edges } }
    }

    /// What the open note is pulled larger by: its left edge, its bottom edge and the corner
    /// between them. The right edge stays at the margin's.
    private var edges: some View {
        let thick = Pull.out + Pull.within
        return ZStack(alignment: .bottomLeading) {
            Capsule().frame(width: 5, height: 40)
                .frame(width: thick).frame(maxHeight: .infinity).contentShape(.rect).highPriorityGesture(pull(1, 0))
            Capsule().frame(width: 40, height: 5)
                .frame(height: thick).frame(maxWidth: .infinity).contentShape(.rect).highPriorityGesture(pull(0, 1))
            UnevenRoundedRectangle(bottomLeadingRadius: 12).stroke(lineWidth: 4).frame(width: 36, height: 36).offset(x: 18, y: -18)
                .mask(alignment: .bottomLeading) { Rectangle().frame(width: 20, height: 20).offset(x: 14, y: -14) }
                .frame(width: 44, height: 44, alignment: .bottomLeading).contentShape(.rect).highPriorityGesture(pull(1, 1))
                .accessibilityElement()
                .accessibilityLabel("Size of the note")
                .accessibilityAdjustableAction { way in
                    let step: CGFloat = way == .increment ? 80 : -80
                    paper.grow(to: CGSize(width: paper.margin.width + paper.grown + step, height: (paper.writing?.height ?? 92) + step))
                }
        }
        .foregroundStyle(theme.accent)
        .padding([.leading, .bottom], -Pull.out)
    }

    private func pull(_ across: CGFloat, _ down: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Paper.space))
            .onChanged { drag in
                let from = pulled ?? CGSize(width: paper.margin.width + paper.grown, height: paper.writing?.height ?? 92)
                pulled = from
                paper.grow(to: CGSize(width: from.width - across * drag.translation.width, height: from.height + down * drag.translation.height))
            }
            .onEnded { _ in pulled = nil }
    }

    private var closed: some View {
        Button { paper.open(mark.id) } label: {
            NoteSaid(place: place).padding(.horizontal, 11).padding(.vertical, 9).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the note")
    }

    private var open: some View {
        VStack(alignment: .leading, spacing: 0) {
            grip
            switch paper.mode {
            case .write: written
            case .listen: heard
            case .type, .ask: field
            }
            if let refused { StatusLine(text: refused, bad: true).padding(11) }
            if let asked {
                NavigationLink(value: asked) { Text("Asked. Open the answer").font(.sans(14, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.accent).padding(.horizontal, 11).frame(minHeight: 44) }
            }
            actions
        }
        .contentShape(.rect)
        // A finger never writes, unless the owner chose so, and can take hold anywhere.
        .highPriorityGesture(drag, isEnabled: paper.look?.pencil.finger != true && paper.mode != .type && paper.mode != .ask)
        .onChange(of: paper.mode, initial: true) { _, mode in
            if mode == .type { typed = place.words }
            if mode == .ask { typed = "" }
            typing = mode == .type || mode == .ask
        }
        .onDisappear { if paper.mode == .type { keep() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Paper.space))
            .onChanged { drag in
                // The Pencil is writing: that is no dragging.
                guard paper.live.isEmpty else { return }
                let from = held ?? paper.loose
                held = from
                let across = from.width + drag.translation.width
                // Near its own place it falls into line with the margin.
                paper.loose = CGSize(width: abs(across) < 28 ? 0 : across, height: from.height + drag.translation.height)
            }
            .onEnded { _ in held = nil }
    }

    private var grip: some View {
        HStack {
            Spacer()
            Capsule().fill(held == nil ? theme.dim : theme.accent).frame(width: 44, height: 5)
            Spacer()
        }
        .frame(height: 36)
        .contentShape(.rect)
        .gesture(drag)
        .overlay(alignment: .trailing) {
            Button("Done") { paper.mode == .type ? keep(close: true) : paper.open(nil) }
                .font(.sans(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .contentShape(.rect)
                .buttonStyle(.plain)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    /// Ruled, with what is written there, and under it the words read from it.
    @ViewBuilder private var written: some View {
        if place.ink != nil || place.words.isEmpty {
            GeometryReader { room in
                let scale = place.ink.map { Paper.scale($0, in: room.size.width) } ?? 1
                ZStack(alignment: .topLeading) {
                    Path { path in
                        for y in stride(from: 36, to: room.size.height, by: 36) {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: room.size.width, y: y))
                        }
                    }
                    .stroke(theme.line, lineWidth: 1)
                    if let ink = place.ink {
                        Path { path in
                            for line in ink.lines { path.addPath(Path(Shapes.path(Shapes.points(line)))) }
                        }
                        .applying(CGAffineTransform(scaleX: scale, y: scale))
                        .stroke(theme.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    } else if paper.live.isEmpty {
                        Text("Write here").font(.sans(14, relativeTo: .subheadline)).foregroundStyle(theme.mute).padding(.leading, 11).padding(.top, 9)
                    }
                }
            }
            .frame(height: max(92, paper.tall, place.ink.map { $0.height * Paper.scale($0, in: paper.margin.width + paper.grown) } ?? 0))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Paper.space)) } action: { paper.writing = $0 }
            .onDisappear { paper.writing = nil }
            .accessibilityLabel(place.ink == nil ? "Write here with the Pencil" : "Handwriting")
        }
        if !place.words.isEmpty {
            Text(place.made == .written ? "Read as: \(place.words)" : place.words)
                .font(.sans(14, relativeTo: .subheadline))
                .foregroundStyle(place.made == .written ? theme.mute : theme.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
        }
    }

    private var heard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Listening", systemImage: "waveform")
                .symbolEffect(.variableColor.iterative)
                .font(.sans(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(theme.accent)
            Text([place.words, paper.listener.heard].filter { !$0.isEmpty }.joined(separator: " "))
                .font(.sans(14.5, relativeTo: .subheadline))
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
        }
        .padding(11)
    }

    private var field: some View {
        TextField(
            "", text: $typed,
            prompt: Text(paper.mode == .ask ? "Ask about these words" : "Type a note").foregroundStyle(theme.mute), axis: .vertical
        )
        .accessibilityLabel(paper.mode == .ask ? "Your question about these words" : "Note")
        .lineLimit(3...10)
        .focused($typing)
        .font(.sans(16))
        .padding(11)
        .background(theme.card)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            switch paper.mode {
            case .listen: action("Stop", "stop.fill") { Task { await paper.hush() } }
            case .type: action("Save note", "checkmark") { keep() }
            case .ask:
                action("Ask", "sparkles", tone: theme.ai, send)
                action("Cancel", "xmark") { paper.mode = .write }
            case .write:
                action("Speak", "mic") {
                    refused = nil
                    Task { do { try await paper.listen() } catch { refused = error.localizedDescription } }
                }
                action("Type", "keyboard") { paper.mode = .type }
                if place.mark != .note, place.mark != .picture { action("Ask", "sparkles") { paper.mode = .ask } }
                if let ink = place.ink {
                    Menu {
                        Picker("Tidy this note", selection: Binding(get: { Tidying(ink) }, set: { paper.tidy(mark.id, $0) })) {
                            ForEach(Tidying.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: { face("Tidy", "wand.and.sparkles") }
                }
                action("Remove", "trash", tone: theme.a3) { paper.remove(mark.id) }
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func action(_ name: String, _ picture: String, tone: Color? = nil, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { face(name, picture, tone: tone) }
    }

    private func face(_ name: String, _ picture: String, tone: Color? = nil) -> some View {
        VStack(spacing: 2) {
            Image(systemName: picture).font(.system(size: 16)).frame(height: 20)
            Text(name).font(.meta(11.5))
        }
        .foregroundStyle(tone ?? theme.mute)
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(.rect)
    }

    private func keep(close: Bool = false) {
        if typed.trimmingCharacters(in: .whitespacesAndNewlines) != place.words, paper.active == mark.id { paper.say(typed, how: .typed) }
        paper.mode = .write
        if close { paper.open(nil) }
    }

    /// Asks the model about the marked words: of the item they are in, in the conversation the
    /// answer is part of, or of everything for a digest's.
    private func send() {
        let question = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return refused = "Write a question first." }
        refused = nil
        let whole = "About these words: \u{201C}\(place.quote.prefix(1000))\u{201D}\n\n\(question.prefix(900))"
        Task {
            do {
                switch mark.on {
                case .item(let id):
                    if try await reader.ask(whole, scope: .item, item: id) != nil { asked = .asking(item: id) }
                case .ask(let id):
                    // The answer comes in the same conversation, under this one.
                    _ = try await reader.ask(whole, scope: .everything, follows: reader.asks?.first { $0.id == id })
                case .digest:
                    asked = try await reader.ask(whole, scope: .everything).map { .conversation(first: $0.id) }
                }
                paper.mode = .write
            } catch {
                refused = reason(error)
            }
        }
    }
}
