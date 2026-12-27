import CoreGraphics
import Foundation

/// The kinds of mark, and how a note was made, whichever of the server's types they came in.
enum MarkKind: String { case highlight, underline, circle, bar, picture, note }
enum NoteHow: String {
    case typed, written, spoken

    var name: String {
        switch self {
        case .typed: "Typed"
        case .written: "Handwritten"
        case .spoken: "Spoken"
        }
    }

    var picture: String {
        switch self {
        case .typed: "keyboard"
        case .written: "pencil.line"
        case .spoken: "mic"
        }
    }
}

extension Api.HighlightPlace: Identifiable {
    var mark: MarkKind { kind.flatMap { MarkKind(rawValue: $0.rawValue) } ?? .highlight }
    var words: String { note ?? "" }
    var made: NoteHow { how.flatMap { NoteHow(rawValue: $0.rawValue) } ?? .typed }
    /// Whether the owner wrote, typed or said something to it.
    var noted: Bool { !words.isEmpty || ink != nil }
}

extension Api.HighlightPlace {
    init(id: Int, _ passage: Passage, kind: MarkKind = .highlight, strokes: [Api.Stroke] = []) {
        self.init(
            id: id, reply: passage.reply, unit: passage.unit, start: passage.start, end: passage.end, endUnit: passage.endUnit, quote: passage.quote,
            kind: .init(rawValue: kind.rawValue), strokes: strokes
        )
    }
}

extension Api.HighlightIn {
    init(_ passage: Passage) {
        self.init(reply: passage.reply, unit: passage.unit, start: passage.start, end: passage.end, endUnit: passage.endUnit, quote: passage.quote, colour: .init(rawValue: Tint.now.rawValue))
    }
}

extension Api.HighlightOut {
    /// The highlight as the text it is in has it.
    var place: Api.HighlightPlace {
        .init(
            id: id, reply: reply, unit: unit, start: start, end: end, endUnit: endUnit, quote: quote,
            kind: kind.flatMap { .init(rawValue: $0.rawValue) }, strokes: strokes, note: note,
            how: how.flatMap { .init(rawValue: $0.rawValue) }, ink: ink, colour: colour.flatMap { .init(rawValue: $0.rawValue) }
        )
    }
}

/// The shapes of marks. They are the web app's (`reader/shapes.ts`), with its test cases.
enum Shapes {
    /// A line through some points, rounded between them.
    static func path(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        if points.count > 2 {
            for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
                path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
            }
        }
        path.addLine(to: last)
        return path
    }

    /// Points as the server keeps them, x and y in turn, placed within a box.
    static func points(_ flat: [Double], in box: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> [CGPoint] {
        stride(from: 0, to: flat.count - 1, by: 2).map { CGPoint(x: box.minX + flat[$0] * box.width, y: box.minY + flat[$0 + 1] * box.height) }
    }

    /// The other way: as parts of the box they were drawn in, to four places.
    static func flat(_ points: [CGPoint], in box: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), places: Double = 10_000) -> [Double] {
        points.flatMap { [($0.x - box.minX) / max(box.width, 1), ($0.y - box.minY) / max(box.height, 1)] }.map { ($0 * places).rounded() / places }
    }

    /// The boxes of words, joined into one for each line of text they are on.
    static func lines(_ boxes: [CGRect]) -> [CGRect] {
        boxes.reduce(into: [CGRect]()) { lines, box in
            if let at = lines.firstIndex(where: { abs($0.midY - box.midY) < min($0.height, box.height) / 2 }) {
                lines[at] = lines[at].union(box)
            } else {
                lines.append(box)
            }
        }
    }

    /// Which lane each stretch of the text has its line in: beside another's only where the two
    /// share a line of text. The web's rule too (`lanesOf` in `reader/shapes.ts`).
    static func lanes(_ spans: [CGRect?]) -> [Int] {
        var ends: [CGFloat] = []
        return spans.map { span in
            guard let span else { return 0 }
            let lane = ends.firstIndex { $0 <= span.minY + 4 } ?? ends.count
            if lane == ends.count { ends.append(span.maxY) } else { ends[lane] = span.maxY }
            return lane
        }
    }

    static func union(_ boxes: [CGRect]) -> CGRect { boxes.dropFirst().reduce(boxes.first ?? .zero) { $0.union($1) } }

    static func bounds(_ points: [CGPoint]) -> CGRect {
        let (xs, ys) = (points.map(\.x), points.map(\.y))
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .zero }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// A little unevenness, the same each time the same mark is drawn.
    private static func wobble(_ n: Int, _ seed: Int) -> Double { sin(Double(n) * 12.9898 + Double(seed % 1000) * 4.1) * 1.3 }

    /// A ring round a box, as a hand draws it: not quite even, and its ends cross.
    static func ring(_ box: CGRect, seed: Int) -> [CGPoint] {
        (0...26).map { n in
            let at = ringed(box, turn: -2.3 + Double(n) / 24 * .pi * 2)
            return CGPoint(x: at.x + wobble(n, seed), y: at.y + wobble(n + 9, seed) - (n > 23 ? 3 : 0))
        }
    }

    /// Where an even ring round a box is, in one direction from its middle.
    static func ringed(_ box: CGRect, turn: Double) -> CGPoint {
        let (c, s) = (cos(turn), sin(turn))
        return CGPoint(
            x: box.midX + (c < 0 ? -1 : 1) * pow(abs(c), 0.62) * (box.width / 2 + 7),
            y: box.midY + (s < 0 ? -1 : 1) * pow(abs(s), 0.62) * (box.height / 2 + 4)
        )
    }

    /// A mark drawn neatly round its words, given the box of each line of them. One ring goes
    /// round lines that stand under each other; words cut by a line's end have one each.
    static func neat(_ kind: MarkKind, _ lines: [CGRect], seed: Int) -> [[CGPoint]] {
        guard !lines.isEmpty else { return [] }
        let all = union(lines)
        switch kind {
        case .circle:
            let shared = (lines.map(\.maxX).min() ?? 0) - (lines.map(\.minX).max() ?? 0)
            return (shared > all.width / 2 ? [all] : lines).enumerated().map { ring($1, seed: seed + $0) }
        case .bar:
            return [[CGPoint(x: all.minX - 12, y: all.minY), CGPoint(x: all.minX - 14, y: all.midY), CGPoint(x: all.minX - 12, y: all.maxY)]]
        case .underline:
            return lines.enumerated().map { n, line in
                [
                    CGPoint(x: line.minX - 1, y: line.maxY + wobble(n, seed)),
                    CGPoint(x: line.midX, y: line.maxY + 2.5),
                    CGPoint(x: line.maxX + 1, y: line.maxY + wobble(n + 3, seed)),
                ]
            }
        case .highlight, .picture, .note: return []
        }
    }

    /// Whether a line comes round to where it began: a circle, however rough.
    static func closed(_ points: [CGPoint]) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        let box = bounds(points)
        return hypot(first.x - last.x, first.y - last.y) < length * 0.3 && box.width > 12 && box.height > 12
    }

    /// Whether a line runs down rather than along: a bar at the side of a paragraph.
    static func upright(_ points: [CGPoint]) -> Bool {
        let box = bounds(points)
        return box.height > 24 && box.height > 3 * box.width
    }

    /// The same line with a point at least every 5, so that a quick one misses nothing it crossed.
    static func dense(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 1 else { return points }
        return zip(points, points.dropFirst()).flatMap { from, to in
            let steps = max(1, Int((hypot(to.x - from.x, to.y - from.y) / 5).rounded(.up)))
            return (0..<steps).map { CGPoint(x: from.x + (to.x - from.x) * Double($0) / Double(steps), y: from.y + (to.y - from.y) * Double($0) / Double(steps)) }
        } + [points[points.count - 1]]
    }

    /// The same line with only the points its shape needs, to within `far` (Douglas and
    /// Peucker's way): a Pencil gives 240 a second, and all of them are kept and sent.
    static func thinned(_ points: [CGPoint], far: Double = 0.4) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var keep = Set([0, points.count - 1])
        var parts = [(0, points.count - 1)]
        while let (from, to) = parts.popLast() {
            guard to - from > 1 else { continue }
            let (a, b) = (points[from], points[to])
            let long = hypot(b.x - a.x, b.y - a.y)
            var (worst, at) = (far, from)
            for n in from + 1..<to {
                let p = points[n]
                let off = long == 0 ? hypot(p.x - a.x, p.y - a.y) : abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / long
                if off > worst { (worst, at) = (off, n) }
            }
            if at != from {
                keep.insert(at)
                parts += [(from, at), (at, to)]
            }
        }
        return keep.sorted().map { points[$0] }
    }
}

/// A line of text, as the Pencil's page sees it: the unit's own characters of one word, and its boxes.
struct WordBox {
    var range: Range<Int>
    var boxes: [CGRect]
}

/// What a line drawn over a unit's words marks: which way, and which of its characters.
struct Struck: Equatable {
    var kind: MarkKind
    var range: Range<Int>
}

/// Reads a line drawn over the words of a text: a highlighter covers them, a line that closes
/// circles them, one that runs down marks the paragraph, and any other underlines them. The
/// words are one unit's; `nil` if none was meant, `hits` how many were.
func struck(_ points: [CGPoint], over words: [WordBox], highlighter: Bool) -> (struck: Struck, hits: Int)? {
    let all = Shapes.dense(points)
    var kind = MarkKind.underline
    var hit: [WordBox] = []
    if highlighter {
        kind = .highlight
        hit = words.filter { word in word.boxes.contains { box in all.contains { box.insetBy(dx: -3, dy: -1).contains($0) } } }
    } else if Shapes.closed(points) {
        kind = .circle
        let ring = Shapes.path(points)
        // A word is in it by its middle.
        hit = words.filter { word in word.boxes.contains { ring.contains(CGPoint(x: $0.midX, y: $0.midY), using: .evenOdd) } }
    } else if Shapes.upright(points) {
        kind = .bar
        let (here, box) = (Shapes.bounds(points), Shapes.union(words.flatMap(\.boxes)))
        if min(box.maxY, here.maxY) - max(box.minY, here.minY) > box.height * 0.4 { hit = words }
    } else {
        // Under the words of one line: the line of text most of it is under. A box's foot is
        // under the letters that hang down, so the line may be a little above it.
        var under: [Int: Set<Int>] = [:]
        for point in all {
            var (near, best) = (15.0, (line: 0, word: -1))
            for (n, word) in words.enumerated() {
                for box in word.boxes where point.x >= box.minX - 1 && point.x <= box.maxX + 3 && abs(point.y - box.maxY + 1) < near {
                    near = abs(point.y - box.maxY + 1)
                    best = (Int(box.midY / 4), n)
                }
            }
            if best.word >= 0 { under[best.line, default: []].insert(best.word) }
        }
        let most = under.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value ?? []
        hit = most.sorted().map { words[$0] }
    }
    guard let start = hit.map(\.range.lowerBound).min(), let end = hit.map(\.range.upperBound).max() else { return nil }
    return (Struck(kind: kind, range: start..<end), hit.count)
}
