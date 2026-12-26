import CoreGraphics
import Foundation

/// Puts what a hand drew in order, as much as `Tidying` says.
enum Tidy {
    /// A mark's line, part of the way from as it was drawn to the neat one round the same words.
    static func mark(_ line: [CGPoint], _ kind: MarkKind, over words: [CGRect], amount: Double) -> [CGPoint] {
        let neat = Shapes.neat(kind, words, seed: 0)
        guard amount > 0, line.count > 1, neat.count == 1 else { return line }
        let drawn = even(line, count: 48)
        let goal: [CGPoint]
        if kind == .circle {
            // Each point goes to the ring in its own direction, wherever the circle was begun and
            // whichever way it was drawn.
            let box = Shapes.union(words)
            goal = drawn.map { Shapes.ringed(box, turn: atan2(($0.y - box.midY) / (box.height / 2 + 4), ($0.x - box.midX) / (box.width / 2 + 7))) }
        } else {
            let (first, last) = (drawn[0], drawn[47])
            let backwards = kind == .bar ? first.y > last.y : first.x > last.x
            goal = even(backwards ? neat[0].reversed() : neat[0], count: 48)
        }
        return zip(drawn, goal).map { CGPoint(x: $0.x + ($1.x - $0.x) * amount, y: $0.y + ($1.y - $0.y) * amount) }
    }

    /// Handwriting put in order, all the way or part of it: words stand level on straight lines
    /// an equal way apart, in one size, with one slant and an even space between them, and the
    /// shake is taken out of the strokes. The letters stay the writer's own.
    ///
    /// It goes by words and not by strokes: whoever joins their letters writes a word in one.
    static func writing(_ lines: [[CGPoint]], amount: Double) -> [[CGPoint]] {
        guard amount > 0 else { return lines }
        let words = rows(lines).map { row in
            let slope = climb(row, lines)
            return split(row, lines).map { Word($0, lines, slope: slope) }
        }
        let sure = words.joined().filter(\.sure)
        let size = middle((sure.isEmpty ? Array(words.joined()) : sure).map(\.size))
        guard size > 2 else { return lines }
        let left = words.compactMap { $0.first?.box.minX }.min() ?? 0
        let feet = words.map { row in middle((row.contains(where: \.sure) ? row.filter(\.sure) : row).map(\.foot)) }
        let apart = max(middle(zip(feet, feet.dropFirst()).map { $1 - $0 }), size * 2.4)
        let gaps = words.flatMap { row in zip(row, row.dropFirst()).map { Double($1.box.minX - $0.box.maxX) } }
        let gap = min(max(middle(gaps), size * 1.2), size * 1.8)

        let wide = (words.joined().map(\.box.maxX).max() ?? 0) - left
        // One hand leans one way: a word alone is too short to tell.
        let leaning = middle(sure.map(\.lean))

        var tidy = lines
        for (n, row) in words.enumerated() {
            let foot = (feet.first ?? 0) + Double(n) * apart
            // A line set far in was meant to be.
            let start = row.first?.box.minX ?? left
            var x = start - left < wide * 0.4 ? left : start
            let usual = middle(row.filter(\.sure).map(\.size))
            for (at, word) in row.enumerated() {
                // An "I" or a "?" says nothing of its own size: it goes by the words beside it.
                let scale = min(max((size / (word.sure ? word.size : usual > 0 ? usual : size)).squareRoot(), 0.8), 1.25)
                let slope = word.slope
                let lean = word.sure ? min(max(word.lean, leaning - 0.15), leaning + 0.15) - 0.1 : 0
                func place(_ p: CGPoint) -> CGPoint {
                    let up = p.y - word.foot - slope * (p.x - word.box.midX)
                    return CGPoint(x: (p.x - word.box.minX + up * lean) * scale, y: foot + up * scale)
                }
                let smoothed = word.strokes.map { smooth(lines[$0], by: size * 0.16) }
                let placed = smoothed.map { $0.map(place) }
                let box = Shapes.bounds(placed.flatMap(\.self))
                for (stroke, (from, to)) in zip(word.strokes, zip(smoothed, placed)) {
                    let calm = smooth(lines[stroke], by: size * 0.16 * amount)
                    let base = calm.count == from.count ? calm : from
                    tidy[stroke] = zip(base, to).map { CGPoint(x: $0.x + (x + $1.x - box.minX - $0.x) * amount, y: $0.y + ($1.y - $0.y) * amount) }
                }
                let next = at + 1 < row.count ? row[at + 1].box.minX - word.box.maxX : gap
                // A question mark stays with its word.
                x += box.width + min(next, gap)
            }
        }
        return tidy
    }

    /// A word as it was written: the line its letters stand on, how tall the small ones are, how
    /// it climbs and how it leans.
    private struct Word {
        let strokes: [Int]
        let box: CGRect
        var foot = 0.0
        var size = 0.0
        var slope = 0.0
        var lean = 0.0
        /// Whether there is enough of it to tell.
        var sure = false

        init(_ strokes: [Int], _ lines: [[CGPoint]], slope: Double) {
            self.strokes = strokes
            self.slope = slope
            box = Shapes.bounds(strokes.flatMap { lines[$0] })
            (foot, size) = (box.maxY, box.height / 2)
            let middle = box.midX
            // Dots and other small things say nothing of where the letters stand.
            let inks = strokes.map { Shapes.dense(lines[$0]) }.filter { Shapes.bounds($0).height > box.height * 0.2 }
            let points = inks.flatMap(\.self)
            guard points.count > 8, box.height > 4 else { return }
            sure = box.width > box.height * 0.9
            let level = points.map { CGPoint(x: $0.x, y: $0.y - slope * ($0.x - middle)) }
            // It leans the way that gathers its ink into the fewest upright lines.
            lean = Tidy.sharpest(-0.3...0.7, bin: box.height / 12) { lean in level.map { $0.x + $0.y * lean } }
            // The small letters are the band that most strokes cross.
            let bins = 32
            let (top, bottom) = (level.map(\.y).min() ?? 0, level.map(\.y).max() ?? 0)
            let step = max((bottom - top) / Double(bins), 0.1)
            var crossed = [Double](repeating: 0, count: bins)
            for ink in inks {
                for (a, b) in zip(ink, ink.dropFirst()) {
                    let (from, to) = (a.y - slope * (a.x - middle) - top, b.y - slope * (b.x - middle) - top)
                    // Spread over all the heights it goes through.
                    let parts = max(1, Int((abs(to - from) / step).rounded(.up)))
                    for part in 0..<parts {
                        let y = from + (to - from) * (Double(part) + 0.5) / Double(parts)
                        crossed[min(max(Int(y / step), 0), bins - 1)] += abs(to - from) / Double(parts) / step
                    }
                }
            }
            let even = crossed.indices.map { n in
                let near = crossed[max(0, n - 1)...min(bins - 1, n + 1)]
                return near.reduce(0, +) / Double(near.count)
            }
            guard let most = even.max(), let peak = even.firstIndex(of: most) else { return }
            var (from, to) = (peak, peak)
            while from > 0, even[from - 1] > most * 0.5 { from -= 1 }
            while to < bins - 1, even[to + 1] > most * 0.5 { to += 1 }
            // A letter alone, with nothing beside it, does not tell a tall one from a small.
            if sure { size = Double(to + 1 - from) * step }
            // Letters stand where most strokes turn up again; tails go lower, and count for less.
            let feet = strokes.flatMap { Tidy.feet(lines[$0], least: box.height * 0.12) }.map { Double($0.y - slope * ($0.x - middle)) }
            let edge = top + Double(to + 1) * step
            func close(_ y: Double) -> [Double] { feet.filter { abs($0 - y) < box.height * 0.13 } }
            func worth(_ y: Double) -> Double { Double(close(y).count) - abs(y - edge) / box.height * 2 }
            foot = feet.max { worth($0) < worth($1) }.map { Tidy.middle(close($0)) } ?? edge
        }
    }

    /// Of the values tried, the one by which the places fall into the fewest heaps. One near
    /// nothing is preferred, for what is too short to tell.
    private static func sharpest(_ values: ClosedRange<Double>, bin: Double, _ places: (Double) -> [CGFloat]) -> Double {
        var best = (value: 0.0, score: 0.0)
        for value in stride(from: values.lowerBound, through: values.upperBound, by: 0.05) {
            var heaps: [Int: Double] = [:]
            for place in places(value) { heaps[Int((place / bin).rounded(.down)), default: 0] += 1 }
            let score = heaps.values.reduce(0) { $0 + $1 * $1 } * (1 - abs(value) * 0.3)
            if score > best.score { best = (value, score) }
        }
        return best.value
    }

    /// The lowest points of a stroke, where it turns up again or ends.
    private static func feet(_ line: [CGPoint], least: Double) -> [CGPoint] {
        guard var far = line.first else { return [] }
        var (feet, down): ([CGPoint], Bool?) = ([], nil)
        for point in smooth(line, by: 1.5) {
            guard let way = down else {
                if abs(point.y - far.y) > least { (down, far) = (point.y > far.y, point) }
                continue
            }
            if way ? point.y >= far.y : point.y <= far.y { far = point } else if abs(point.y - far.y) > least {
                if way { feet.append(far) }
                (far, down) = (point, !way)
            }
        }
        return down == true ? feet + [far] : feet
    }

    /// How a row climbs or falls: the middle of the ways between the feet of its letters.
    private static func climb(_ row: [Int], _ lines: [[CGPoint]]) -> Double {
        let tall = middle(row.map { Double(Shapes.bounds(lines[$0]).height) }.filter { $0 > 4 })
        let feet = row.flatMap { feet(lines[$0], least: tall * 0.12) }
        var ways: [Double] = []
        for (n, a) in feet.enumerated() {
            for b in feet.dropFirst(n + 1) where abs(b.x - a.x) > tall * 1.5 { ways.append((b.y - a.y) / (b.x - a.x)) }
        }
        return min(max(middle(ways), -0.3), 0.3)
    }

    /// A row's strokes in words, by the space between them.
    private static func split(_ row: [Int], _ lines: [[CGPoint]]) -> [[Int]] {
        let boxes = Dictionary(uniqueKeysWithValues: row.map { ($0, Shapes.bounds(lines[$0])) })
        func box(_ n: Int) -> CGRect { boxes[n] ?? .zero }
        let tall = middle(row.map { Double(box($0).height) }.filter { $0 > 4 })
        var words: [[Int]] = []
        var end = -Double.infinity
        for n in row.sorted(by: { box($0).minX < box($1).minX }) {
            if box(n).minX - end > max(tall * 0.38, 5) { words.append([n]) } else { words[words.count - 1].append(n) }
            end = max(end, box(n).maxX)
        }
        return words
    }

    /// Which strokes stand in one line of writing. A stroke belongs with the one nearest to it
    /// along the line, so that a line that climbs or falls is still one.
    static func rows(_ lines: [[CGPoint]]) -> [[Int]] {
        let boxes = lines.map(Shapes.bounds)
        var rows: [[Int]] = []
        for (n, box) in boxes.enumerated() where !lines[n].isEmpty {
            let near = rows.enumerated().map { at, row in
                let beside = row.min { abs(boxes[$0].midX - box.midX) < abs(boxes[$1].midX - box.midX) }.map { boxes[$0] } ?? box
                return (at: at, off: abs(beside.midY - box.midY))
            }.min { $0.off < $1.off }
            // The note's rules are 36 apart.
            if let near, near.off < 24 { rows[near.at].append(n) } else { rows.append([n]) }
        }
        return rows
    }

    private static func middle(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

    private static func length(_ line: [CGPoint]) -> Double { zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

    /// The same line in points an equal way apart.
    static func even(_ line: [CGPoint], count: Int) -> [CGPoint] {
        let long = length(line)
        guard let first = line.first, let last = line.last, count > 1, long > 0 else { return Array(repeating: line.first ?? .zero, count: count) }
        var (even, gone, n) = ([first], 0.0, 1)
        for step in 1..<count - 1 {
            let want = long * Double(step) / Double(count - 1)
            while n < line.count - 1, gone + hypot(line[n].x - line[n - 1].x, line[n].y - line[n - 1].y) < want {
                gone += hypot(line[n].x - line[n - 1].x, line[n].y - line[n - 1].y)
                n += 1
            }
            let (a, b) = (line[n - 1], line[n])
            let part = (want - gone) / max(hypot(b.x - a.x, b.y - a.y), 0.0001)
            even.append(CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
        }
        return even + [last]
    }

    /// Takes the shake out of a stroke: each point is the middle of those around it, near its
    /// ends of fewer, so that the stroke keeps its length.
    private static func smooth(_ line: [CGPoint], by far: Double) -> [CGPoint] {
        let long = length(line)
        guard long > far * 4, far > 0 else { return line }
        let points = even(line, count: min(max(Int(long / 1.5), 3), 600))
        let apart = long / Double(points.count - 1)
        return points.indices.map { n in
            let reach = min(Int((far * 2 / apart).rounded(.up)), n, points.count - 1 - n)
            var (x, y, all) = (0.0, 0.0, 0.0)
            for step in -reach...reach {
                let weight = exp(-pow(Double(step) * apart / far, 2) / 2)
                x += points[n + step].x * weight
                y += points[n + step].y * weight
                all += weight
            }
            return CGPoint(x: x / all, y: y / all)
        }
    }
}
