import Foundation

/// What the owner follows and what is made of it: feeds, watches and the digest.
extension Reader {
    func loadFeeds() async {
        await call { self.feeds = try await $0.readerApiListFeeds().ok.body.json }
    }

    /// Follows the feed at an address, or the feed a site's own address names. Throws the reason if not.
    func addFeed(_ address: String) async throws {
        _ = try await attempt { try await $0.readerApiAddFeed(body: .json(.init(url: address))).created }
        await loadFeeds()
        forgetLists()
        await loadCounts()
    }

    /// Stops following a feed. Its articles go, except those the owner saved, queued or highlighted.
    func removeFeed(_ id: Int) async {
        await call { _ = try await $0.readerApiRemoveFeed(path: .init(feedId: id)).noContent }
        await loadFeeds()
        forgetLists()
        await loadCounts()
    }

    func loadChecked() async {
        await call {
            let lines = try await $0.readerApiListActivity(query: .init(show: .all)).ok.body.json
            self.checked = lastChecked(lines.map { ($0.at, $0.source.rawValue, $0.problem) })
        }
    }

    func loadWatches() async {
        await call { self.watches = try await $0.readerApiListWatches().ok.body.json }
    }

    func addWatch(_ name: String, kind: Api.WatchIn.KindPayload) async throws {
        _ = try await attempt { try await $0.readerApiAddWatch(body: .json(.init(name: name, kind: kind))).created }
        await loadWatches()
    }

    /// Switches a watch on or off, or whether it is also looked for on X.
    func switchWatch(_ id: Int, on: Bool? = nil, onX: Bool? = nil) async throws {
        _ = try await attempt { try await $0.readerApiSwitchWatch(path: .init(watchId: id), body: .json(.init(on: on, onX: onX))).ok }
        await loadWatches()
    }

    func removeWatch(_ id: Int) async {
        await call { _ = try await $0.readerApiRemoveWatch(path: .init(watchId: id)).ok }
        await loadWatches()
        await loadCounts()
    }

    func loadDigests() async {
        await call { self.digests = try await $0.readerApiListDigests().ok.body.json }
    }

    /// Switches the writing of digests on or off. The server is told the owner's clock, since a
    /// digest is written at seven in the morning there.
    func switchDigests(_ on: Bool) async throws {
        let now = try await attempt {
            try await $0.readerApiSwitchDigests(body: .json(.init(on: on, timeZone: TimeZone.current.identifier))).ok.body.json
        }
        if let now { digests = now }
    }

    func loadX() async {
        await call { self.x = try await $0.readerApiXState().ok.body.json }
    }
}

extension Api.FeedOut: Identifiable {}
extension Api.WatchOut: Identifiable {}

/// What removing a feed does to its articles, said before it is done. `kept` of them are ones the
/// owner saved, queued or highlighted: those stay. (The web app's `removalOf`, word for word.)
func removalOf(articles: Int, kept: Int) -> String {
    func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
    let gone = articles - kept
    if articles == 0 { return "It has no articles." }
    if kept == 0 { return "Its \(count(gone, "article")) \(gone == 1 ? "is" : "are") deleted." }
    let yours = "you saved, queued or highlighted \(kept == 1 ? "is" : "are") kept"
    if gone == 0 { return "Its \(count(kept, "article")) \(yours). Nothing is deleted." }
    return "\(count(gone, "article")) \(gone == 1 ? "is" : "are") deleted. The \(kept) \(yours)."
}

/// The owner's own date as a digest's day is written: 2026-12-04.
func dayWritten(_ date: Date = .now, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

/// What a digest is headed: its day, or for a weekly one the Monday its week began. The day is
/// the owner's own date, so it is read at noon: no time zone can move it to another day.
func digestTitle(kind: Api.DigestOut.KindPayload, day: String, calendar: Calendar = .current) -> String {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, var date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return day }
    var style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
    if kind == .daily { return date.formatted(style.weekday(.wide).day().month(.wide)) }
    date = calendar.date(byAdding: .day, value: -6, to: date) ?? date
    style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
    return "Week of \(date.formatted(style.day().month(.wide)))"
}

/// What each list says when it is empty: the web app's own words (reader/copy.ts).
/// What a video says of a transcript it does not have, and what its button is called: the web
/// app's words (`TRANSCRIPT` in reader/copy.ts). One that is on its way has no button.
enum TranscriptWords {
    static func says(_ stands: Api.ItemDetail.TranscriptPayload) -> String {
        switch stands {
        case .asked: "Getting the transcript\u{2026}"
        case .empty: "This video has no English or Hindi captions."
        case .failed: "The transcript could not be fetched. Activity says why."
        case .missing, .kept: ""
        }
    }

    static func button(_ stands: Api.ItemDetail.TranscriptPayload) -> String? {
        switch stands {
        case .missing: "Get transcript"
        case .empty, .failed: "Try again"
        case .asked, .kept: nil
        }
    }
}

enum Empty {
    static let newItems = "Nothing new since yesterday."
    static let later = "The queue is empty."
    static let newsletters = "No newsletters yet. Connections says how they arrive."
    static let highlights = "No highlights yet."
    static let feeds = "No feeds yet. Add one above."
    static let articles = "No articles fetched yet."
    static let digest = "No digest yet. The first one is written at 7:00."
    static let watches = "No watches yet. Add a keyword, person or topic."
    static let matches = "No matches yet."
    static let activity = "Nothing fetched yet. A line appears each time a source is checked."
    static let filter = "Nothing matches this filter."
    /// Digest calls a model without being asked each time, so it says what switching it on does.
    static let digestOff = "Digest is off. Switched on, one is written each day at 7:00 and each Sunday, by the model chosen for Digest under AI."
}

/// What came of one line of the activity log, in a few words: the web app's `outcomeOf`, with its
/// cases. A search of X says how many posts X returned, since each is charged for; a call to a
/// model says its tokens and what it cost, or that its cost is not known.
func outcomeOf(source: String, found: Int, tokensIn: Int? = nil, tokensOut: Int? = nil, cost: Double? = nil) -> String {
    func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n.formatted(.number.locale(Locale(identifier: "en_US")))) \(n == 1 ? one : many)"
    }
    switch source {
    case "AI":
        // A call can cost a fraction of a cent, which two decimals would show as nothing.
        let said = cost.map { "$" + String(format: "%.4f", $0) } ?? "cost unknown"
        return "\(count((tokensIn ?? 0) + (tokensOut ?? 0), "token", "tokens")) · \(said)"
    case "X": return found > 0 ? "\(count(found, "post", "posts")) returned" : "No posts returned"
    case "WEB": return found > 0 ? "Saved" : "Not saved"
    default: return found > 0 ? "\(found.formatted(.number.locale(Locale(identifier: "en_US")))) new" : "Nothing new"
    }
}

/// When a source was last checked, and how many sources' latest look went wrong, from the
/// activity log (newest first): the web app's `lastChecked`, with its cases. A call to a model
/// is not a look at a source, nor is a page the owner saved. Nothing if nothing was checked yet.
func lastChecked(_ lines: [(at: Date, source: String, problem: String)]) -> (at: Date, problems: Int)? {
    var latest: [String: String] = [:]
    let looks = lines.filter { $0.source != "AI" && $0.source != "WEB" }
    for line in looks where latest[line.source] == nil { latest[line.source] = line.problem }
    guard let at = looks.first?.at else { return nil }
    return (at, latest.values.filter { !$0.isEmpty }.count)
}

/// "5 items · 1 h 22 min": how long a list takes to read. (The web app's rule and cases.)
func readingTotal(_ minutes: [Int]) -> String {
    let all = minutes.reduce(0, +)
    return "\(minutes.count) \(minutes.count == 1 ? "item" : "items") · " + (all < 60 ? "\(all) min" : "\(all / 60) h \(all % 60) min")
}

/// What Today shows first of what is new: the most discussed, and where nobody replied, the
/// newest. Videos are left out: they are shown by their stills. (The web app's rule.)
func topOf(_ fresh: [Api.ItemOut], _ count: Int = 8) -> [Api.ItemOut] {
    Array(fresh.filter { $0.media != .video }.sorted { ($0.replies, $0.publishedAt) > ($1.replies, $1.publishedAt) }.prefix(count))
}

// How far a long item has been read (owner's request, 2026-12-04): the web app's rules
// (`reader/progress.tsx`), with their cases.

/// Whether the owner's place in an item is kept: five minutes or more of reading, and read, not watched.
func tracked(minutes: Int, video: Bool) -> Bool { minutes >= 5 && !video }

/// Begun and not finished: it has a place to go on from.
func started(minutes: Int, video: Bool, progress: Double) -> Bool {
    tracked(minutes: minutes, video: video) && progress > 0.02 && progress < 0.98
}

/// The minutes still to read, at the pace the whole was reckoned at. Never less than one.
func minutesLeft(minutes: Int, progress: Double) -> Int {
    max(1, Int((Double(minutes) * (1 - progress)).rounded(.up)))
}

/// "1,670 words · 7 min": how long a thing is.
func lengthOf(words: Int, minutes: Int) -> String {
    "\(words.formatted(.number.locale(Locale(identifier: "en_US")))) \(words == 1 ? "word" : "words") · \(minutes) min"
}

