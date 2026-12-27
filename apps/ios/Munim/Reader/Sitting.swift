import Foundation

// A sitting: what fits in the time the owner says they have, reckoned from what the app already
// holds, with no model. The web app's rule (`reader/sitting.ts`), with its cases.

/// What the rule looks at in an item.
struct Piece: Equatable {
    var id: Int
    var minutes: Int
    var video = false
    var progress = 0.0
    var sub = ""
    var replies = 0
    var picture = false
    var later = false

    var begun: Bool { started(minutes: minutes, video: video, progress: progress) }

    /// A video that is live or has yet to begin: it has no length, so it cannot be planned for.
    var onAir: Bool { video && (sub == "live now" || sub == "upcoming") }

    /// How long it takes, in words: "12 min", or what a video with no length yet is.
    var time: String { onAir ? (sub == "upcoming" ? "Upcoming" : "Live now") : "\(takes) min" }

    /// How long it takes from here: a video by its own length, what is begun by what is left.
    var takes: Int {
        // "video 18:24" or "video 1:02:33". Its `minutes` are those of its description.
        if video, let clock = sub.split(separator: " ").last, clock.contains(":") {
            let parts = clock.split(separator: ":").map { Int($0) }
            if !parts.contains(nil) {
                let seconds = parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
                return max(1, (seconds + 59) / 60)
            }
        }
        return begun ? minutesLeft(minutes: minutes, progress: progress) : max(1, minutes)
    }
}

extension Piece {
    init(_ item: Api.ItemOut) {
        self.init(
            id: item.id, minutes: item.minutes, video: item.media == .video, progress: item.progress, sub: item.sub,
            replies: item.replies, picture: item.picture != nil, later: item.laterAt != nil
        )
    }
}

/// The part of a book in a sitting: from one place to another, in letters of the book. How far
/// each length of sitting goes is reckoned by the server.
struct BookPiece: Codable, Equatable {
    var id: Int
    var from: Int
    var to: Int
    var minutes: Int
    /// Where it goes to: "To page 12".
    var says: String
    /// Read to its end.
    var done = false

    /// The part a sitting this long holds: none in a short one.
    init?(_ offer: Api.BookSitting?, _ minutes: Int) {
        guard let offer, let stop = offer.stops.first(where: { $0.sitting == minutes }) else { return nil }
        let says = switch stop.ends {
        case .book: "To the end of the book"
        case .chapter: "To the end of \(stop.chapter.isEmpty ? "the chapter" : stop.chapter)"
        case .page: "To page \(BookMeasure.page(at: max(0, stop.to - 1)))"
        }
        (id, from, to, self.minutes, self.says) = (offer.id, offer.at, stop.to, stop.minutes, says)
    }
}

struct Sitting: Codable, Equatable {
    /// The time that can be asked for, and the step it moves in.
    static let least = 5, most = 60, step = 5
    /// More than this and each is too thin to be seen.
    private static let mostItems = 6
    /// So many replies and it is among the day's big discussions.
    private static let busy = 100

    /// The day it is for, as a digest's is written: 2026-11-15.
    var day: String
    var minutes = 40
    /// What is in it, in the order it is read.
    var plan: [Int] = []
    /// What was opened from it: it stays in its place, dimmed.
    var opened: [Int] = []
    /// What was swapped or shuffled away.
    var passed: [Int] = []
    /// The book, which is last in it.
    var book: BookPiece?
    /// Whether the book was swapped away. It stays out until a shuffle starts over.
    var out: Bool?

    /// What a sitting may be filled with, the first choice first: what is begun, the nearest to
    /// its end first; the day's big discussions, the busiest first; what is new and has a
    /// picture; what waits in Read later; the rest. Never a video that is live or yet to begin. Among the last three the longest leads, so
    /// that a few good pieces fill the time and not many scraps.
    static func choices(begun: [Piece], fresh: [Piece], later: [Piece]) -> [Piece] {
        let new = Set(fresh.map(\.id))
        var seen = Set<Int>()
        let each = (begun + fresh + later).filter { !$0.onAir && seen.insert($0.id).inserted }
        func rank(_ one: Piece) -> Int {
            if one.begun { return 0 }
            if new.contains(one.id), one.replies >= busy { return 1 }
            if new.contains(one.id), one.picture { return 2 }
            return one.later ? 3 : 4
        }
        func within(_ one: Piece) -> Int {
            switch rank(one) {
            case 0: one.takes
            case 1: -one.replies
            default: -one.takes
            }
        }
        // The place it came in settles a tie: Swift's own sorting does not promise to keep it.
        return each.enumerated()
            .sorted { (rank($0.element), within($0.element), $0.offset) < (rank($1.element), within($1.element), $1.offset) }
            .map(\.element)
    }

    /// The first choices that fit in the time beside the book, one after another.
    static func fill(_ from: [Piece], _ minutes: Int, without: [Int] = [], book: BookPiece? = nil) -> [Int] {
        var plan: [Int] = [], time = book?.minutes ?? 0
        let most = mostItems - (book == nil ? 0 : 1)
        for one in from where plan.count < most && !without.contains(one.id) && time + one.takes <= minutes {
            plan.append(one.id)
            time += one.takes
        }
        return plan
    }

    private func time(_ from: [Piece], _ plan: [Int]) -> Int {
        from.filter { plan.contains($0.id) }.reduce(0) { $0 + $1.takes }
    }

    /// Filled again for another length of time.
    func lasting(_ minutes: Int, _ from: [Piece], book offer: Api.BookSitting? = nil) -> Sitting {
        var next = self
        next.minutes = minutes
        // What was read of the book is not taken back.
        if book?.done != true, out != true { next.book = BookPiece(offer, minutes) }
        next.plan = Sitting.fill(from.filter { !opened.contains($0.id) }, minutes, without: passed, book: next.book)
        return next
    }

    /// One item for the next choice that fits in its place. Nil if nothing else does.
    func swapping(_ id: Int, _ from: [Piece]) -> Sitting? {
        let room = minutes - time(from, plan.filter { $0 != id }) - (book?.minutes ?? 0)
        let fits = from.filter { !plan.contains($0.id) && !opened.contains($0.id) && $0.takes <= room }
        // What was passed over comes round again once there is nothing new to offer.
        let unseen = fits.first { !passed.contains($0.id) }
        guard let next = unseen ?? fits.first else { return nil }
        var now = self
        now.plan = plan.map { $0 == id ? next.id : $0 }
        now.passed = unseen == nil ? [id] : passed + [id]
        return now
    }

    /// The sitting without the book, with the next choices that fit in its place.
    func withoutBook(_ from: [Piece]) -> Sitting {
        var now = self
        now.plan = Array((plan + Sitting.fill(from.filter { !opened.contains($0.id) }, minutes - time(from, plan), without: plan + passed)).prefix(Sitting.mostItems))
        (now.book, now.out) = (nil, true)
        return now
    }

    /// Another filling altogether, beside the same part of the book. When little is left that was
    /// not seen, it starts over, and the book comes back if it was swapped away.
    func shuffled(_ all: [Piece], book offer: Api.BookSitting? = nil) -> Sitting {
        let from = all.filter { !opened.contains($0.id) }
        var next = self
        next.passed = passed + plan.filter { !passed.contains($0) }
        next.plan = Sitting.fill(from, minutes, without: next.passed, book: book)
        if !next.plan.isEmpty, Double(time(from, next.plan) + (book?.minutes ?? 0)) >= Double(minutes) * 0.6 { return next }
        // The first of what is there now is left out, so that it is not the same again.
        next.passed = Array(plan.prefix(1))
        next.book = book ?? BookPiece(offer, minutes)
        next.plan = Sitting.fill(from, minutes, without: next.passed, book: next.book)
        if next.plan.isEmpty, next.book == book { return self }
        next.out = nil
        return next
    }

    // MARK: Keeping it

    private static let key = "munim.sitting"

    func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Sitting.key) }

    /// Notes, from the open book, that the part of it in today's sitting was read to its end.
    static func bookDone(_ id: Int) {
        guard let data = UserDefaults.standard.data(forKey: key), var was = try? JSONDecoder().decode(Sitting.self, from: data), was.book?.id == id else { return }
        was.book?.done = true
        was.keep()
    }

    /// What this device kept of the day's sitting. Of another day's only the time is used again.
    static func kept(for today: String) -> Sitting {
        guard let data = UserDefaults.standard.data(forKey: key), let was = try? JSONDecoder().decode(Sitting.self, from: data),
              (least...most).contains(was.minutes), was.minutes % step == 0 else { return Sitting(day: today) }
        return was.day == today ? was : Sitting(day: today, minutes: was.minutes)
    }
}

/// How long each part of the strip is drawn: by its minutes, none shorter than `least`, and one
/// that is opened up at `wide`. What that takes comes off the longer ones.
func lengths(_ minutes: [Int], in room: Double, least: Double, open: Int? = nil, wide: Double = 0) -> [Double] {
    var fixed: [Int: Double] = [:]
    if let open { fixed[open] = wide }
    while true {
        let left = room - fixed.values.reduce(0, +)
        let shares = minutes.indices.filter { fixed[$0] == nil }
        let sum = Double(shares.reduce(0) { $0 + minutes[$1] })
        let short = shares.filter { left * Double(minutes[$0]) / max(sum, 1) < least }
        if short.isEmpty {
            return minutes.indices.map { fixed[$0] ?? left * Double(minutes[$0]) / max(sum, 1) }
        }
        for one in short { fixed[one] = least }
    }
}
