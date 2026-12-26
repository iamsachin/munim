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

    /// Handwriting made calmer: its lines level, its letters on them, its words of a size, its
    /// slant less and its strokes smooth. The letters stay the writer's own.
    static func writing(_ lines: [[CGPoint]], amount: Double) -> [[CGPoint]] {
        guard amount > 0 else { return lines }
        var tidy = lines
        for row in rows(lines) { order(row, in: &tidy, amount: amount) }
        return tidy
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

    private static func order(_ row: [Int], in lines: inout [[CGPoint]], amount: Double) {
        let boxes = Dictionary(uniqueKeysWithValues: row.map { ($0, Shapes.bounds(lines[$0])) })
        func box(_ n: Int) -> CGRect { boxes[n] ?? .zero }
        let tall = middle(row.map { Double(box($0).height) }.filter { $0 > 4 })
        guard tall > 0 else { return }
        // Letters stand on the line; dots and cross strokes go with the letter beside them.
        let letters = row.filter { box($0).height > tall * 0.5 }
        guard !letters.isEmpty else { return }

        // The line they stand on: the middle one of the slopes between them, which a letter that
        // hangs below it (g, y) does not pull down.
        var slopes: [Double] = []
        for (n, a) in letters.enumerated() {
            for b in letters.dropFirst(n + 1) where abs(box(b).midX - box(a).midX) > tall { slopes.append((box(b).maxY - box(a).maxY) / (box(b).midX - box(a).midX)) }
        }
        let slope = min(max(middle(slopes), -0.5), 0.5)
        let left = row.map { box($0).minX }.min() ?? 0
        let foot = middle(letters.map { box($0).maxY - slope * (box($0).midX - left) })
        let level = foot + slope * ((row.map { box($0).maxX }.max() ?? left) - left) / 2
        func off(_ n: Int) -> Double {
            let off = box(n).maxY - foot - slope * (box(n).midX - left)
            return abs(off) < tall * 0.35 ? off : 0
        }

        // How far upright strokes lean.
        var lean = (across: 0.0, down: 0.0)
        for n in letters {
            for (a, b) in zip(lines[n], lines[n].dropFirst()) where abs(b.y - a.y) > abs(b.x - a.x) {
                let way: Double = b.y > a.y ? 1 : -1
                lean.across += (b.x - a.x) * way
                lean.down += (b.y - a.y) * way
            }
        }
        let slant = lean.down > 0 ? min(max(lean.across / lean.down, -0.6), 0.6) : 0

        // Words, by the space between them, each brought towards the size of the others.
        var words: [[Int]] = []
        var end = -Double.infinity
        for n in row.sorted(by: { box($0).minX < box($1).minX }) {
            if box(n).minX - end > tall * 0.6 { words.append([n]) } else { words[words.count - 1].append(n) }
            end = max(end, box(n).maxX)
        }
        var moved = 0.0
        for word in words {
            let own = letters.filter(word.contains).map { Double(box($0).height) }
            // A few letters say nothing of a word's size: "at" is taller than "on".
            let size = own.count < 3 ? 1 : pow(min(max(tall / middle(own), 0.75), 1.33), amount * 0.7)
            let start = word.map { box($0).minX }.min() ?? 0
            for n in word {
                let beside = letters.min { abs(box($0).midX - box(n).midX) < abs(box($1).midX - box(n).midX) } ?? n
                let lift = off(letters.contains(n) ? n : beside)
                lines[n] = smooth(lines[n], by: amount * tall * 0.07).map { point in
                    let line = foot + slope * (point.x - left)
                    let up = (point.y - line - lift * amount) * size
                    return CGPoint(
                        x: start + moved + (point.x - start) * size - up * slant * 0.6 * amount,
                        y: line + (level - line) * amount + up
                    )
                }
            }
            moved += ((word.map { box($0).maxX }.max() ?? start) - start) * (size - 1)
        }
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
