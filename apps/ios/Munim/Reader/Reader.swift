import Foundation
import Observation

/// What has been read from the server, kept while the app is open so that going back to a list
/// or an item shows it at once. A change to one item is written into every list that holds it.
@MainActor @Observable final class Reader {
    typealias Show = Operations.ReaderApiListItems.Input.Query.ShowPayload

    /// Which items a list is of.
    struct Query: Hashable {
        var show = Show.all
        /// A source's code, or nil for every source.
        var source: String?
        /// One feed's articles, by the feed's number.
        var feed: Int?
        var search = ""
        /// How many at most. A list exactly this long may have more.
        var limit = Reader.page
    }

    /// How many items a list asks for at a time, as the server gives them.
    nonisolated static let page = 200

    private(set) var lists: [Query: [Api.ItemOut]] = [:]
    /// Why a list could not be read, if the last try failed.
    private(set) var problems: [Query: String] = [:]
    private(set) var items: [Int: Api.ItemDetail] = [:]
    private(set) var counts: Api.Counts?
    /// Every highlight, newest first. Nil until asked for, or after something made the list stale.
    private(set) var highlights: [Api.HighlightOut]?
    /// What is followed, and what is made of it (Reader/Following.swift reads and changes these).
    var feeds: [Api.FeedOut]?
    var watches: Api.WatchesOut?
    var digests: Api.DigestsOut?
    /// When a source was last checked, and how many sources' latest look went wrong.
    var checked: (at: Date, problems: Int)?
    /// Every question asked, oldest first, with its answer as far as it is written.
    var asks: [Api.AskOut]?
    /// Whether X is set up, which a watch needs before it can be looked for there.
    var x: Api.XOut?

    private let session: Session

    init(session: Session) {
        self.session = session
    }

    func load(_ query: Query) async {
        await call(or: { self.problems[query] = $0 }) { api in
            let source = query.source.flatMap(Operations.ReaderApiListItems.Input.Query.SourcePayload.init(rawValue:))
            let asked = Operations.ReaderApiListItems.Input.Query(show: query.show, source: source, feed: query.feed, q: query.search, limit: query.limit)
            self.lists[query] = try await api.readerApiListItems(query: asked).ok.body.json
            self.problems[query] = nil
        }
    }

    /// Reads an item whole: its text and every reply. Throws so the screen can say why not.
    /// `search` is what the owner searched for, if that is how they came to it: the server then
    /// says which of the item's words matched.
    func open(_ id: Int, search: String = "") async throws {
        guard let api = session.api else { return }
        do {
            items[id] = try await api.readerApiGetItem(path: .init(itemId: id), query: .init(q: search)).ok.body.json
        } catch {
            if !session.refused(error) { throw error }
        }
    }

    /// Asks for a video's transcript. The server's worker fetches it, so the item is asked for
    /// again every few seconds until it has come or cannot.
    func askForTranscript(_ id: Int) async throws {
        if let asked = try await attempt({ try await $0.readerApiAskForTranscript(path: .init(itemId: id)).ok.body.json }) {
            items[id] = asked
        }
        while items[id]?.transcript == .asked, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            try await open(id)
        }
    }

    func loadCounts() async {
        await call { self.counts = try await $0.readerApiCounts().ok.body.json }
    }

    /// Marks an item read or unread, saved or not, to read later or not.
    func change(_ id: Int, read: Bool? = nil, saved: Bool? = nil, later: Bool? = nil) async {
        await call { api in
            let patch = Api.ItemPatch(read: read, saved: saved, later: later)
            let now = try await api.readerApiChangeItem(path: .init(itemId: id), body: .json(patch)).ok.body.json
            self.took(now)
        }
        await loadCounts()
    }

    /// Notes how far down an item the owner has read. Nothing else can have changed, so nothing
    /// is asked for again.
    func note(_ id: Int, progress: Double) async {
        await call { api in
            let now = try await api.readerApiChangeItem(path: .init(itemId: id), body: .json(.init(progress: progress))).ok.body.json
            self.took(now)
        }
    }

    /// Saves the page at an address to Read later. Throws the server's reason if it would not.
    func savePage(_ address: String, saved: Bool = false) async throws {
        guard let api = session.api else { return }
        do {
            took(try await api.readerApiSavePage(body: .json(.init(url: address, to: saved ? .saved : .later))).created.body.json)
            await load(Query(show: saved ? .saved : .later))
            await loadCounts()
        } catch {
            if !session.refused(error) { throw error }
        }
    }

    /// Folds a reply, with those under it, or opens it again. Shown at once; the server remembers it.
    func fold(item id: Int, reply index: Int, _ folded: Bool) async {
        items[id]?.comments[index].folded = folded
        await call { _ = try await $0.readerApiFoldReply(path: .init(itemId: id, index: index), body: .json(.init(folded: folded))) }
    }

    func loadHighlights() async {
        await call { self.highlights = try await $0.readerApiListHighlights().ok.body.json }
    }

    /// Keeps some words of an item as a highlight: where they are, and the words themselves.
    func highlight(item id: Int, reply: Int?, unit: Int, start: Int, end: Int, quote: String) async {
        await call { api in
            let place = Api.HighlightIn(reply: reply, unit: unit, start: start, end: end, quote: quote)
            let made = try await api.readerApiAddHighlight(path: .init(itemId: id), body: .json(place)).created.body.json
            self.items[id]?.highlights.append(.init(id: made.id, reply: made.reply, unit: made.unit, start: made.start, end: made.end, quote: made.quote))
            self.highlights?.insert(made, at: 0)
        }
        await loadCounts()
    }

    /// Writes, changes or (with nothing) clears a highlight's note.
    func note(_ id: Int, _ note: String) async {
        await call { api in
            let now = try await api.readerApiChangeHighlight(path: .init(highlightId: id), body: .json(.init(note: note))).ok.body.json
            if let at = self.highlights?.firstIndex(where: { $0.id == id }) { self.highlights?[at] = now }
        }
    }

    func removeHighlight(_ id: Int) async {
        await call { api in
            _ = try await api.readerApiRemoveHighlight(path: .init(highlightId: id)).noContent
            self.highlights?.removeAll { $0.id == id }
            for item in self.items.keys { self.items[item]?.highlights.removeAll { $0.id == id } }
        }
        await loadCounts()
    }

    /// Removes a saved page or an email from Munim, with its highlights. Only those two kinds
    /// can be removed. Throws the server's reason if it would not.
    func remove(_ id: Int) async throws {
        guard let api = session.api else { return }
        do {
            _ = try await api.readerApiRemovePage(path: .init(itemId: id)).noContent
            for query in lists.keys { lists[query]?.removeAll { $0.id == id } }
            items[id] = nil
            highlights = nil
            await loadCounts()
        } catch {
            if !session.refused(error) { throw error }
        }
    }

    /// Drops everything read. Called when the session is locked, over, or moved to another server.
    func forget() {
        lists = [:]
        problems = [:]
        items = [:]
        counts = nil
        highlights = nil
        feeds = nil
        watches = nil
        digests = nil
        checked = nil
        asks = nil
        x = nil
    }

    /// Writes an item as the server now has it into the lists and the open item that hold it.
    private func took(_ item: Api.ItemOut) {
        for (query, rows) in lists {
            let belongs = switch query.show {
            case .saved: item.savedAt != nil
            case .later: item.laterAt != nil
            default: true
            }
            if let at = rows.firstIndex(where: { $0.id == item.id }) {
                if belongs { lists[query]?[at] = item } else { lists[query]?.remove(at: at) }
            }
        }
        items[item.id]?.unread = item.unread
        items[item.id]?.savedAt = item.savedAt
        items[item.id]?.laterAt = item.laterAt
        items[item.id]?.progress = item.progress
    }

    /// Drops the lists of items, which something else has changed (a feed removed, a page saved).
    func forgetLists() {
        lists = [:]
    }

    /// Runs a call whose refusal the screen wants to show (see `Session.attempt`).
    func attempt<T>(_ work: (Client) async throws -> T) async throws -> T? {
        try await session.attempt(work)
    }

    /// Runs a call that needs an open session. A locked or ended session is the app's to show.
    func call(or failed: (String) -> Void = { _ in }, _ work: (Client) async throws -> Void) async {
        guard let api = session.api else { return }
        do {
            try await work(api)
        } catch {
            if !session.refused(error) { failed(reason(error)) }
        }
    }
}

extension Api.ItemOut: Identifiable {}
extension Api.HighlightOut: Identifiable {}

/// An item to open, and where in it: at what a search found, or at one of its highlights.
struct Opened: Hashable {
    var id: Int
    var search = ""
    var highlight: Int?
    /// Words a citation rests on, and which reply they are in (nil for the item's own text).
    var quote = ""
    var reply: Int?
}

/// How long ago, in the largest whole unit and the short form, as the web app says it (`age`).
func age(of date: Date, now: Date = .now) -> String {
    // A source whose clock is ahead must not show a negative age.
    let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 60 * 24 { return "\(minutes / 60)h" }
    return "\(minutes / (60 * 24))d"
}
