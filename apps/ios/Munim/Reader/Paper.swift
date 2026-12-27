import Observation
import SwiftUI
import UIKit

/// What a mark is made in: an item, the answer to a question, or a digest.
enum MarkedOn: Hashable, Codable {
    case item(Int)
    case ask(Int)
    case digest(kind: String, day: String)

    var file: String {
        switch self {
        case .item(let id): "item-\(id)"
        case .ask(let id): "ask-\(id)"
        case .digest(let kind, let day): "digest-\(kind)-\(day)"
        }
    }
}

/// A mark and its note, as they are on this iPad. Its number is its own here: one just made has
/// none from the server yet, and one brought back by Undo gets another.
struct Mark: Identifiable, Equatable, Codable {
    var on: MarkedOn
    var place: Api.HighlightPlace
    var id: Int { place.id }
}

/// Where a run of words, or a picture, is among those on a page.
struct Spot: Hashable {
    var on: MarkedOn
    var reply: Int?
    var unit: Int
}

extension Tidying {
    /// As it is kept with a note.
    var kept: Api.Ink.TidyPayload { .init(rawValue: "\(self)") ?? .off }

    init(_ ink: Api.Ink) { self = Tidying.allCases.first { $0.kept == ink.tidy } ?? .off }
}

/// How far out of the open note, and into it, its edges can be taken hold of.
enum Pull { static let out: CGFloat = 16, within: CGFloat = 6 }

extension EnvironmentValues {
    /// The page this text is on, where a Pencil can draw on it: only an iPad's.
    @Entry var paper: Paper?
    /// What the text is of, which marks made in it are kept with.
    @Entry var markedOn: MarkedOn?
    /// The drawings on this text's pictures.
    @Entry var drawings: [Api.HighlightPlace] = []
}

/// A page that can be drawn on: its marks, the note that is open, and what the Pencil is doing.
///
/// The text itself reads only `drawn`, which is the marks without their notes: a word written
/// in the margin must not have the whole item drawn again.
@MainActor @Observable final class Paper {
    nonisolated static let space = "munim.paper"
    enum Mode { case write, type, ask, listen }
    /// What the line being drawn now looks like.
    enum Trace { case pen, highlighter, eraser, ink }

    private(set) var marks: [Mark] = [] {
        didSet {
            let now = marks.map { mark in
                var mark = mark
                mark.place.note = nil
                mark.place.how = nil
                mark.place.ink = nil
                return mark
            }
            if now != drawn { drawn = now }
            settleSoon()
        }
    }
    private(set) var drawn: [Mark] = []
    /// The mark whose note is open.
    private(set) var active: Int? { didSet { chosen = active } }
    /// The same, for the text, which must not be drawn again when a note is opened.
    @ObservationIgnored private(set) var chosen: Int?
    var mode = Mode.write
    /// How far the open note was dragged from its place in the margin.
    var loose = CGSize.zero
    /// How much wider than the margin the open note was pulled, and how tall what is written on.
    var grown: CGFloat = 0
    var tall: CGFloat = 0
    private(set) var live: [CGPoint] = []
    private(set) var trace = Trace.pen
    /// Where the words of each mark that shows a note are, and where its card is.
    private(set) var anchors: [Int: CGRect] = [:]
    var cards: [Int: CGRect] = [:]
    /// Said for a moment above the tools: why a line was not kept.
    private(set) var hint: String?
    private(set) var past: [[Mark]] = []
    private(set) var ahead: [[Mark]] = []
    var room: CGFloat = 0

    @ObservationIgnored weak var look: Look?
    private var tool: PencilLook.Tool { look?.pencil.tool ?? .pen }
    @ObservationIgnored var column = CGRect.zero
    @ObservationIgnored var margin = CGRect.zero
    /// The part of the open card that is written on.
    @ObservationIgnored var writing: CGRect?
    @ObservationIgnored let listener = Listener()

    fileprivate struct Unit {
        weak var view: MarkedText?
        var frame = CGRect.zero
    }
    @ObservationIgnored private var units: [Spot: Unit] = [:]
    @ObservationIgnored private var pictures: [Spot: CGRect] = [:]
    @ObservationIgnored private var settling = false
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The words of the open note, and how many of its handwritten lines they already hold.
    @ObservationIgnored private var known = (text: "", lines: 0)
    @ObservationIgnored private var next = -1

    // MARK: The text on the page

    func placed(_ spot: Spot, _ view: MarkedText) { units[spot, default: Unit()].view = view }

    func placed(_ spot: Spot, at frame: CGRect) {
        units[spot, default: Unit()].frame = frame
        settleSoon()
    }

    func placed(picture: Spot, at frame: CGRect) {
        pictures[picture] = frame
        settleSoon()
    }

    func gone(_ spot: Spot, _ view: MarkedText) {
        // Another view may already stand there: a list draws the new one before the old goes.
        guard units[spot]?.view === view || units[spot]?.view == nil else { return }
        units[spot] = nil
        settleSoon()
    }

    /// Finds again where the marks with notes are, once whatever is moving has been laid out.
    func settleSoon() {
        guard !settling else { return }
        settling = true
        Task {
            settling = false
            let shown = Set(marks.filter { $0.place.noted || $0.id == active }.map(\.id))
            var now: [Int: CGRect] = [:]
            for unit in units.values {
                guard let view = unit.view else { continue }
                for mark in view.marked where shown.contains(mark.id) {
                    if let line = Shapes.lines(view.boxes(of: mark.range)).first {
                        // Of one over several paragraphs, where it begins.
                        let line = line.offsetBy(dx: unit.frame.minX, dy: unit.frame.minY)
                        if now[mark.id].map({ line.minY < $0.minY }) ?? true { now[mark.id] = line }
                    }
                }
            }
            for mark in marks where mark.place.mark == .picture && shown.contains(mark.id) {
                if let frame = pictures[spot(of: mark)] { now[mark.id] = Shapes.bounds((mark.place.strokes ?? []).flatMap { Shapes.points($0.points, in: frame) }) }
            }
            if now != anchors { anchors = now }
        }
    }

    private func spot(of mark: Mark) -> Spot { Spot(on: mark.on, reply: mark.place.reply, unit: mark.place.unit) }

    // MARK: Changing the marks

    subscript(id: Int) -> Mark? { marks.first { $0.id == id } }

    /// Changes the marks as one step, which Undo takes back.
    private func change(_ work: (inout [Mark]) -> Void) {
        var now = marks
        work(&now)
        guard now != marks else { return }
        past = past.suffix(60) + [marks]
        ahead = []
        marks = now
        sendSoon()
    }

    private func change(_ id: Int, _ work: (inout Api.HighlightPlace) -> Void) {
        change { if let at = $0.firstIndex(where: { $0.id == id }) { work(&$0[at].place) } }
    }

    func undo() { step(from: \.past, to: \.ahead) }
    func redo() { step(from: \.ahead, to: \.past) }

    private func step(from: ReferenceWritableKeyPath<Paper, [[Mark]]>, to: ReferenceWritableKeyPath<Paper, [[Mark]]>) {
        guard let back = self[keyPath: from].popLast() else { return }
        open(nil)
        self[keyPath: to].append(marks)
        marks = back
        sendSoon()
    }

    /// Opens a mark's note, or with nothing puts the open one away: it goes back to the margin.
    func open(_ id: Int?) {
        if mode == .listen { Task { await hush() } }
        if id != active {
            for unit in units.values { unit.view?.chosen = id }
            read(now: true)
            // A note by itself with nothing left in it is no note.
            if let old = active.flatMap({ self[$0] }), old.place.mark == .note, !old.place.noted {
                marks.removeAll { $0.id == old.id }
                sendSoon()
            }
            loose = .zero
            mode = .write
            active = id
            let place = id.flatMap { self[$0]?.place }
            // Written in a wide box, it opens as wide again.
            (grown, tall) = (0, 0)
            if let ink = place?.ink { grow(to: CGSize(width: ink.width, height: 0)) }
            known = (place?.words ?? "", place?.ink?.lines.count ?? 0)
            writing = nil
        }
        settleSoon()
    }

    /// Marks words, as the text's own menu does. The same words marked the same way are one mark.
    @discardableResult
    func add(_ kind: MarkKind, on: MarkedOn, _ passage: Passage, strokes: [Api.Stroke] = [], opens: Bool = true) -> Int {
        if kind != .note, kind != .picture, let same = marks.first(where: {
            let place = $0.place
            return $0.on == on && place.mark == kind && (place.reply, place.unit, place.start) == (passage.reply, passage.unit, passage.start)
                && (place.end, place.endUnit) == (passage.end, passage.endUnit)
        }) {
            if opens { open(same.id) }
            return same.id
        }
        next -= 1
        let id = next
        change { $0.append(Mark(on: on, place: .init(id: id, passage, kind: kind, strokes: strokes))) }
        if opens { open(id) }
        return id
    }

    func remove(_ id: Int) {
        if mode == .listen { listener.drop() }
        change { $0.removeAll { $0.id == id } }
        active = nil
        mode = .write
        loose = .zero
        (grown, tall) = (0, 0)
    }

    /// Sets the open note's words, as typed or as heard.
    func say(_ text: String, how: NoteHow) {
        guard let id = active else { return }
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        change(id) { place in
            place.note = text
            place.how = .init(rawValue: (how == .typed && place.ink != nil ? .written : text.isEmpty ? (place.ink == nil ? .typed : .written) : how).rawValue)
        }
        known = (text, self[id]?.place.ink?.lines.count ?? 0)
    }

    func listen() async throws {
        mode = .listen
        do { try await listener.start() } catch {
            mode = .write
            throw error
        }
    }

    /// Stops listening, and keeps what was heard after what the note already said.
    func hush() async {
        guard mode == .listen, let id = active else { return }
        mode = .write
        let before = self[id]?.place.words ?? ""
        let heard = await listener.stop()
        guard !heard.isEmpty, self[id] != nil else { return }
        let was = active
        active = id
        say([before, heard].filter { !$0.isEmpty }.joined(separator: " "), how: .spoken)
        active = was
    }

    // MARK: The Pencil

    enum Start { case ignore, now, moved }

    /// Pulls the open note to a size: to the left as far as the page goes, its right edge stays.
    func grow(to size: CGSize) {
        guard margin.width > 0 else { return }
        grown = min(max(size.width - margin.width, 0), max(margin.minX + loose.width - 8, 0))
        tall = max(size.height, 0)
    }

    /// Whether a point is on the edges the open note is pulled by.
    private func pulls(_ point: CGPoint) -> Bool {
        guard writing != nil, let card = active.flatMap({ cards[$0] }), card.insetBy(dx: -Pull.out, dy: -Pull.out).contains(point) else { return false }
        return point.x < card.minX + Pull.within || point.y > card.maxY - Pull.within
    }


    /// Whether a touch may draw: at once where a note is written, so that a dot is a dot; not on
    /// a card's buttons; on the text once it moves, so that a touch is still a touch. Anywhere
    /// else the Pencil scrolls and presses as a finger does.
    func starts(at point: CGPoint) -> Start {
        if pulls(point) { return .ignore }
        if writes(point) { return .now }
        if cards.values.contains(where: { $0.contains(point) }) { return .ignore }
        // A circle round the first word of a line begins a little outside the text.
        return column.insetBy(dx: -24, dy: -24).contains(point) ? .moved : .ignore
    }

    func moved(_ points: [CGPoint]) {
        guard let first = points.first else { return }
        if live.isEmpty {
            trace = tool == .eraser ? .eraser : writes(first) ? .ink : tool == .highlighter ? .highlighter : .pen
        }
        live = points
    }

    private func writes(_ point: CGPoint) -> Bool { mode == .write && active != nil && writing?.contains(point) == true }

    func ended(_ points: [CGPoint]?) {
        live = []
        guard let points, let first = points.first else { return }
        if writes(first) { return ink(points) }
        if tool == .eraser { return erase(points) }
        if let (spot, frame) = picture(under: points) { return draw(points, on: spot, frame) }
        strike(points)
    }

    /// A line over words: the unit most of it is about has the mark. One down the side marks
    /// each paragraph it runs along.
    private func strike(_ points: [CGPoint]) {
        let near = Shapes.bounds(points).insetBy(dx: -40, dy: -16)
        let highlighter = tool == .highlighter
        var found: [(spot: Spot, view: MarkedText, frame: CGRect, struck: Struck, hits: Int)] = []
        for (spot, unit) in units where unit.frame.intersects(near) {
            guard let view = unit.view else { continue }
            let here = points.map { CGPoint(x: $0.x - unit.frame.minX, y: $0.y - unit.frame.minY) }
            if let hit = struck(here, over: view.words(), highlighter: highlighter) { found.append((spot, view, unit.frame, hit.struck, hit.hits)) }
        }
        guard let most = found.max(by: { $0.hits < $1.hits }) else { return tell("No words were under that, so it was not kept.") }
        let kept = most.struck.kind == .bar ? found.sorted { $0.frame.minY < $1.frame.minY } : [most]
        var made: Int?
        let (before, steps) = (marks, past)
        for (spot, view, frame, struck, _) in kept {
            let own = view.own.substring(with: NSRange(location: struck.range.lowerBound, length: struck.range.count))
            let boxes = Shapes.lines(view.boxes(of: struck.range))
            let box = Shapes.union(boxes).offsetBy(dx: frame.minX, dy: frame.minY)
            // Its own part of a line that runs along several paragraphs.
            let part = kept.count == 1 ? points : points.filter { $0.y >= frame.minY - 8 && $0.y <= frame.maxY + 8 }
            guard part.count > 1 else { continue }
            let stroke = Api.Stroke(points: Shapes.flat(Shapes.thinned(part), in: box), start: struck.range.lowerBound, end: struck.range.upperBound, lines: boxes.count)
            if goesOn(spot, struck, view.own) {
                guard let id = active else { continue }
                change(id) { place in
                    place.end = max(place.end, struck.range.upperBound)
                    place.quote = view.own.substring(with: NSRange(location: place.start, length: place.end - place.start))
                    if struck.kind != .highlight { place.strokes = (place.strokes ?? []) + [stroke] }
                }
                made = id
            } else {
                let id = add(struck.kind, on: spot.on, Passage(reply: spot.reply, unit: spot.unit, start: struck.range.lowerBound, end: struck.range.upperBound, quote: String(own.prefix(5000))), strokes: struck.kind == .highlight ? [] : [stroke], opens: false)
                made = made ?? id
            }
        }
        // Several paragraphs marked with one line are one step to take back.
        if kept.count > 1, marks != before { past = steps + [before] }
        open(made)
    }

    /// Whether a line under the next words, drawn soon after, carries the open mark on: a
    /// sentence takes more than one line.
    private func goesOn(_ spot: Spot, _ struck: Struck, _ text: NSString) -> Bool {
        guard struck.kind == .underline || struck.kind == .highlight, let last = active.flatMap({ self[$0] }), !last.place.noted, last.place.endUnit == nil,
              last.place.mark == struck.kind, self.spot(of: last) == spot, struck.range.lowerBound >= last.place.start else { return false }
        let gap = struck.range.lowerBound - last.place.end
        guard gap > 0 else { return true }
        return text.substring(with: NSRange(location: last.place.end, length: gap)).split(whereSeparator: \.isWhitespace).count <= 1
    }

    /// The picture a line is on: it begins there, or most of it is there.
    private func picture(under points: [CGPoint]) -> (Spot, CGRect)? {
        let all = Shapes.dense(points)
        return pictures.first { _, frame in frame.contains(points[0]) || all.filter(frame.contains).count > all.count / 2 }.map { ($0.key, $0.value) }
    }

    /// Everything drawn on a picture while its note is open is one drawing, with one note.
    private func draw(_ points: [CGPoint], on spot: Spot, _ frame: CGRect) {
        let stroke = Api.Stroke(points: Shapes.flat(Shapes.thinned(points), in: frame), broad: tool == .highlighter)
        if let last = active.flatMap({ self[$0] }), last.place.mark == .picture, self.spot(of: last) == spot {
            change(last.id) { $0.strokes = ($0.strokes ?? []) + [stroke] }
        } else {
            add(.picture, on: spot.on, Passage(reply: spot.reply, unit: spot.unit, start: 0, end: 1, quote: ""), strokes: [stroke])
        }
    }

    private func strokes(of place: Api.HighlightPlace, in frame: CGRect, near points: [CGPoint], far: Double) -> Set<Int> {
        Set((place.strokes ?? []).indices.filter { n in close(Shapes.points(place.strokes?[n].points ?? [], in: frame), points, far) })
    }

    private func close(_ line: [CGPoint], _ points: [CGPoint], _ far: Double) -> Bool {
        guard Shapes.bounds(line).insetBy(dx: -far, dy: -far).intersects(Shapes.bounds(points).insetBy(dx: -1, dy: -1)) else { return false }
        return Shapes.dense(line).contains { a in points.contains { hypot(a.x - $0.x, a.y - $0.y) < far } }
    }

    /// Rubs out whole marks, by their words or their line; on a picture, the lines it touches.
    private func erase(_ points: [CGPoint]) {
        let all = Shapes.dense(points)
        let near = Shapes.bounds(points).insetBy(dx: -20, dy: -20)
        var gone = Set<Int>()
        for unit in units.values where unit.frame.insetBy(dx: -20, dy: -8).intersects(near) {
            guard let view = unit.view else { continue }
            let here = all.map { CGPoint(x: $0.x - unit.frame.minX, y: $0.y - unit.frame.minY) }
            for mark in view.marked where mark.kind != .note {
                let onWords = view.boxes(of: mark.range).contains { box in here.contains(where: box.contains) }
                if onWords || view.outlines[mark.id]?.contains(where: { close($0, here, 10) }) == true { gone.insert(mark.id) }
            }
        }
        var rubbed: [Int: Set<Int>] = [:]
        for mark in marks where mark.place.mark == .picture {
            guard let frame = pictures[spot(of: mark)] else { continue }
            let hit = strokes(of: mark.place, in: frame, near: all, far: 10)
            if !hit.isEmpty { rubbed[mark.id] = hit }
        }
        if gone.isEmpty, rubbed.isEmpty { return tell("No mark was under the eraser.") }
        change { marks in
            marks = marks.compactMap { mark in
                if gone.contains(mark.id) { return nil }
                guard let hit = rubbed[mark.id] else { return mark }
                var mark = mark
                mark.place.strokes = (mark.place.strokes ?? []).enumerated().filter { !hit.contains($0.offset) }.map(\.element)
                return mark.place.strokes?.isEmpty == true ? nil : mark
            }
        }
        if active.map({ self[$0] == nil }) == true { open(nil) }
    }

    /// Writing keeps its size in a box as wide as it was written in or wider, and shrinks to fit
    /// a narrower one.
    static func scale(_ ink: Api.Ink, in width: CGFloat) -> CGFloat { min(1, width / ink.width) }

    /// Sets how much the open note's writing is tidied, and puts the note away to show it.
    func tidy(_ id: Int, _ how: Tidying) {
        change(id) { $0.ink?.tidy = how.kept }
        open(nil)
    }

    /// Writes in the open note, or rubs out there.
    private func ink(_ points: [CGPoint]) {
        guard let id = active, let place = self[id]?.place, let writing else { return }
        let scale = place.ink.map { Paper.scale($0, in: writing.width) } ?? 1
        let here = points.map { CGPoint(x: ($0.x - writing.minX) / scale, y: ($0.y - writing.minY) / scale) }
        if tool == .eraser {
            let all = Shapes.dense(here)
            let left = (place.ink?.lines ?? []).enumerated().filter { !close(Shapes.points($0.element), all, 9) }
            guard left.count != place.ink?.lines.count else { return }
            // Part of what was already read is gone: all of it is read again.
            if left.filter({ $0.offset < known.lines }).count < known.lines { known = ("", 0) }
            change(id) { place in
                if left.isEmpty { place.ink = nil } else { place.ink?.lines = left.map(\.element) }
                if left.isEmpty, place.made == .written { (place.note, place.how) = ("", .typed) }
            }
        } else {
            // A dot is a line of no length.
            let line = here.count == 1 ? here + [CGPoint(x: here[0].x + 0.5, y: here[0].y)] : Shapes.thinned(here, far: 0.25)
            change(id) { place in
                var ink = place.ink ?? Api.Ink(width: writing.width, height: writing.height, lines: [], tidy: look?.pencil.hand.kept)
                (ink.width, ink.height) = (max(ink.width, writing.width / scale), max(ink.height, writing.height / scale))
                ink.lines.append(Shapes.flat(line, places: 10))
                if Shapes.bounds(line).maxY > ink.height - 26 { ink.height = Shapes.bounds(line).maxY + 60 }
                place.ink = ink
                if place.words.isEmpty { place.how = .written }
            }
        }
        readSoon()
    }

    /// Reads the handwriting into words once the Pencil rests.
    private func readSoon() {
        reading?.cancel()
        reading = Task {
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { read(now: false) }
        }
    }

    private func read(now: Bool) {
        if now {
            guard reading != nil else { return }
            reading?.cancel()
        }
        reading = nil
        guard let id = active, let lines = self[id]?.place.ink?.lines, lines.count > known.lines else { return }
        let (before, fresh) = (known.text, Array(lines.dropFirst(known.lines)))
        Task {
            guard let words = await Handwriting.words(fresh), !words.isEmpty else { return }
            // Not if the note changed meanwhile: that is read in its turn.
            guard let at = marks.firstIndex(where: { $0.id == id }), marks[at].place.ink?.lines == lines else { return }
            marks[at].place.note = String([before, words].filter { !$0.isEmpty }.joined(separator: " ").prefix(2000))
            sendSoon()
        }
    }

    /// A touch on the page: opens the note of the mark that is there, or puts the open one away.
    func tapped(at point: CGPoint) {
        if cards.values.contains(where: { $0.contains(point) }) || pictures.values.contains(where: { $0.contains(point) }) { return }
        var hit: (id: Int, long: Int)?
        for unit in units.values where unit.frame.insetBy(dx: -4, dy: -4).contains(point) {
            guard let view = unit.view else { continue }
            let here = CGPoint(x: point.x - unit.frame.minX, y: point.y - unit.frame.minY)
            // Of marks one within another, the one that says most exactly what was touched.
            for mark in view.marked where mark.kind != .note && mark.range.count < hit?.long ?? .max {
                if view.boxes(of: mark.range).contains(where: { $0.insetBy(dx: -4, dy: -4).contains(here) }) { hit = (mark.id, mark.range.count) }
            }
        }
        open(hit?.id)
    }

    /// The drawing whose line is at a place on a picture.
    func drawing(at point: CGPoint) -> Int? {
        marks.last { mark in mark.place.mark == .picture && pictures[spot(of: mark)].map { !strokes(of: mark.place, in: $0, near: [point], far: 16).isEmpty } == true }?.id
    }

    func tell(_ text: String) {
        hint = text
        UIAccessibility.post(notification: .announcement, argument: text)
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { hint = nil }
        }
    }

    // MARK: Keeping them on the server

    @ObservationIgnored weak var reader: Reader?
    /// What the server has, by the numbers used here, and what it calls each.
    @ObservationIgnored private var kept: [Int: Mark] = [:]
    @ObservationIgnored private var names: [Int: Int] = [:]
    /// The tags of what was rubbed out, for if it is brought back.
    @ObservationIgnored private var tags: [Int: [String]] = [:]
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var said = false
    @ObservationIgnored private var restored: Set<MarkedOn> = []

    /// What could not be sent, kept on this iPad until it can be.
    fileprivate struct Unsent: Codable {
        var marks: [Mark]
        var kept: [Mark]
        var names: [Int: Int]
    }

    private var differs: Bool { marks.count != kept.count || marks.contains { kept[$0.id] != $0 } }

    /// The marks the server has in one text, taken when it is opened and when something else
    /// changed them. What is still to be sent is not undone by them.
    func take(_ places: [Api.HighlightPlace], on: MarkedOn) {
        if restored.insert(on).inserted, let left = Kept.standard.unsent(on) {
            for mark in left.marks where self[mark.id] == nil { marks.append(mark) }
            for mark in left.kept { kept[mark.id] = mark }
            names.merge(left.names) { now, _ in now }
            next = min(next, left.marks.map(\.id).min() ?? 0)
            sendSoon()
        }
        guard !differs, !busy else { return }
        let mine = Dictionary(names.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        let now = places.map { place in
            var place = place
            let name = place.id
            place.id = mine[name] ?? name
            names[place.id] = name
            return Mark(on: on, place: place)
        }
        guard now != marks.filter({ $0.on == on }) else { return }
        marks = marks.filter { $0.on != on } + now
        kept = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if active.map({ self[$0] == nil }) == true { active = nil }
    }

    /// The number used here for one of the server's.
    func number(of name: Int) -> Int { names.first { $0.value == name }?.key ?? name }

    func sendSoon(after wait: Duration = .milliseconds(700)) {
        sending?.cancel()
        sending = Task {
            try? await Task.sleep(for: wait)
            if !Task.isCancelled { await send() }
        }
    }

    /// Sends whatever differs from what the server has. With no connection it is kept on the
    /// iPad and tried again, now and whenever the page is next opened.
    /// shortcut: it is sent only while its page is open, a queue for the whole app if marks
    /// left waiting on closed pages turn out to matter.
    func send() async {
        guard !busy, let reader else { return }
        busy = true
        defer { busy = false }
        while differs {
            do {
                if let gone = kept.values.first(where: { self[$0.id] == nil }) {
                    if let name = names[gone.id] {
                        tags[gone.id] = reader.highlights?.first { $0.id == name }?.tags
                        try await reader.unmark(name)
                    }
                    kept[gone.id] = nil
                    names[gone.id] = nil
                } else if let mark = marks.first(where: { kept[$0.id] != $0 }) {
                    if let name = names[mark.id] {
                        try await reader.remark(name, mark, was: kept[mark.id])
                    } else {
                        let name = try await reader.mark(mark)
                        names[mark.id] = name
                        if let own = tags.removeValue(forKey: mark.id), !own.isEmpty { await reader.tag(highlight: name, own) }
                    }
                    kept[mark.id] = mark
                }
            } catch {
                guard unreached(error) || cancelled(error) || error is Reader.Closed else {
                    // Refused, and would be again: said, and left as it is.
                    reader.say(reason(error))
                    kept = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    break
                }
                for on in Set(marks.map(\.on)).union(kept.values.map(\.on)) {
                    Kept.standard.keep(Unsent(marks: marks.filter { $0.on == on }, kept: kept.values.filter { $0.on == on }, names: names), on)
                }
                if !said { tell("Your marks are kept on this \(thisDevice) until Munim can be reached.") }
                said = true
                sendSoon(after: .seconds(20))
                return
            }
        }
        for on in restored { Kept.standard.sent(on) }
        said = false
        await reader.loadCounts()
    }
}

private extension Kept {
    private func file(_ on: MarkedOn) -> URL { folder.appending(path: "marks/\(on.file).json") }

    func unsent(_ on: MarkedOn) -> Paper.Unsent? {
        (try? Data(contentsOf: file(on))).flatMap { try? JSONDecoder().decode(Paper.Unsent.self, from: $0) }
    }

    func keep(_ unsent: Paper.Unsent, _ on: MarkedOn) {
        try? FileManager.default.createDirectory(at: file(on).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(unsent).write(to: file(on), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func sent(_ on: MarkedOn) { try? FileManager.default.removeItem(at: file(on)) }
}

extension Reader {
    /// There is no open session to send with.
    struct Closed: Error {}

    /// Keeps a new mark, and says what the server calls it.
    func mark(_ mark: Mark) async throws -> Int {
        let place = mark.place
        let new = Api.HighlightIn(
            reply: place.reply, unit: place.unit, start: place.start, end: place.end, endUnit: place.endUnit, quote: place.quote,
            kind: place.kind.flatMap { .init(rawValue: $0.rawValue) }, strokes: place.strokes,
            note: place.words, how: place.how.flatMap { .init(rawValue: $0.rawValue) }, ink: place.ink
        )
        let made = try await attempt { api in
            switch mark.on {
            case .item(let id): try await api.readerApiAddHighlight(path: .init(itemId: id), body: .json(new)).created.body.json
            case .ask(let id): try await api.readerApiAddAnswerHighlight(path: .init(askId: id), body: .json(new)).created.body.json
            case .digest(let kind, let day):
                try await api.readerApiAddDigestHighlight(path: .init(kind: .init(rawValue: kind) ?? .daily, day: day), body: .json(new)).created.body.json
            }
        }
        guard let made else { throw Closed() }
        took(made)
        return made.id
    }

    /// Sends what is new of a mark: its note, or its lines and the words they are on.
    func remark(_ id: Int, _ mark: Mark, was: Mark?) async throws {
        let (place, old) = (mark.place, was?.place)
        var change = Api.HighlightChange()
        if place.words != old?.words { change.note = place.words }
        if place.made != old?.made { change.how = .init(rawValue: place.made.rawValue) }
        // One with no lines takes the handwriting away.
        if place.ink != old?.ink { change.ink = place.ink ?? Api.Ink(width: 1, height: 1, lines: []) }
        if place.strokes != old?.strokes || place.end != old?.end || place.start != old?.start {
            (change.strokes, change.start, change.end, change.quote) = (place.strokes ?? [], place.start, place.end, place.quote)
        }
        guard let now = try await attempt({ try await $0.readerApiChangeHighlight(path: .init(highlightId: id), body: .json(change)).ok.body.json }) else { throw Closed() }
        took(now)
    }

    func unmark(_ id: Int) async throws {
        guard try await attempt({ try await $0.readerApiRemoveHighlight(path: .init(highlightId: id)).noContent }) != nil else { throw Closed() }
        dropped(highlight: id)
    }
}
