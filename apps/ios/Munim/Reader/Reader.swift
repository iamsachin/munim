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
        var search = ""
    }

    private(set) var lists: [Query: [Api.ItemOut]] = [:]
    /// Why a list could not be read, if the last try failed.
    private(set) var problems: [Query: String] = [:]
    private(set) var items: [Int: Api.ItemDetail] = [:]
    private(set) var counts: Api.Counts?

    private let session: Session

    init(session: Session) {
        self.session = session
    }

    func load(_ query: Query) async {
        await call(or: { self.problems[query] = $0 }) { api in
            let source = query.source.flatMap(Operations.ReaderApiListItems.Input.Query.SourcePayload.init(rawValue:))
            let asked = Operations.ReaderApiListItems.Input.Query(show: query.show, source: source, q: query.search)
            self.lists[query] = try await api.readerApiListItems(query: asked).ok.body.json
            self.problems[query] = nil
        }
    }

    /// Reads an item whole: its text and every reply. Throws so the screen can say why not.
    func open(_ id: Int) async throws {
        guard let api = session.api else { return }
        do {
            items[id] = try await api.readerApiGetItem(path: .init(itemId: id)).ok.body.json
        } catch {
            if !session.refused(error) { throw error }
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

    /// Saves the page at an address to Read later. Throws the server's reason if it would not.
    func savePage(_ address: String) async throws {
        guard let api = session.api else { return }
        do {
            took(try await api.readerApiSavePage(body: .json(.init(url: address))).created.body.json)
            await load(Query(show: .later))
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

    /// Drops everything read. Called when the session is locked, over, or moved to another server.
    func forget() {
        lists = [:]
        problems = [:]
        items = [:]
        counts = nil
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
    }

    /// Runs a call that needs an open session. A locked or ended session is the app's to show.
    private func call(or failed: (String) -> Void = { _ in }, _ work: (Client) async throws -> Void) async {
        guard let api = session.api else { return }
        do {
            try await work(api)
        } catch {
            if !session.refused(error) { failed(reason(error)) }
        }
    }
}

extension Api.ItemOut: Identifiable {}

/// How long ago, in the few characters a row has room for.
func age(of date: Date, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<3600: return "\(max(1, Int(seconds / 60)))m"
    case ..<86400: return "\(Int(seconds / 3600))h"
    case ..<(86400 * 7): return "\(Int(seconds / 86400))d"
    case ..<(86400 * 365): return "\(Int(seconds / (86400 * 7)))w"
    default: return "\(Int(seconds / (86400 * 365)))y"
    }
}
