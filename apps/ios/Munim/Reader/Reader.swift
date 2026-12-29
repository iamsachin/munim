import Foundation
import Observation
import UIKit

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
        /// Only what has this tag.
        var tag: String?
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
    /// Whether each thing opened is worth reading, as the server last said.
    private(set) var worths: [WorthOf: Api.WorthOut] = [:]
    /// What was checked against the web in each opened item.
    private(set) var facts: [Int: [Api.FactOut]] = [:]
    private(set) var counts: Api.Counts?
    /// Every highlight, newest first. Nil until asked for, or after something made the list stale.
    private(set) var highlights: [Api.HighlightOut]?
    /// The three Today shows, the same all day.
    private(set) var todaysHighlights: [Api.HighlightOut]?
    /// Every tag in use, by name, with how much is under each. Nil until asked for.
    private(set) var tags: [Api.TagOut]?
    /// What is followed, and what is made of it (Reader/Following.swift reads and changes these).
    var feeds: [Api.FeedOut]?
    var watches: Api.WatchesOut?
    /// What is muted, and what that hid of the past week (Reader/Muting.swift).
    var mutes: Api.MutesOut?
    var notifications: Api.NotificationsOut?
    var digests: Api.DigestsOut?
    /// When a source was last checked, and how many sources' latest look went wrong.
    var checked: (at: Date, problems: Int)?
    /// Every question asked, oldest first, with its answer as far as it is written.
    var asks: [Api.AskOut]?
    /// The shelf, what was read last first (`Books.swift`).
    var books: [Api.BookOut]?
    var booksProblem: String?
    /// What a sitting may hold of the book being read, and how long and how much was read.
    var bookSitting: Api.BookSitting?
    var reading: Api.ReadingOut?
    /// The book whose part of today's sitting was read to its end since the app was opened.
    @ObservationIgnored var bookEnded: Int?
    /// Those taken off it and not yet off the server.
    @ObservationIgnored var hiddenBooks: Set<Int> = []
    /// Those marked finished under Continue reading, while that can be undone (`Going.swift`).
    var finishing: Set<String> = []
    /// A question to begin a conversation about an item with, written and not sent.
    @ObservationIgnored var question: (item: Int, words: String)?
    /// Whether X is set up, which a watch needs before it can be looked for there.
    var x: Api.XOut?

    /// The items this iPhone keeps whole, to be read with no connection: a row says so.
    private(set) var onPhone: Set<Int> = []

    let session: Session
    /// What this iPhone keeps (see `Kept`). A test gives it a folder of its own.
    let store: Kept

    init(session: Session, store: Kept = .standard) {
        self.session = session
        self.store = store
        onPhone = Kept.on ? store.items : []
    }

    /// Whether a list is one of the two this iPhone keeps: Read later or Saved, whole.
    private func keptList(_ query: Query) -> Bool? {
        guard query.source == nil, query.feed == nil, query.tag == nil, query.search.isEmpty else { return nil }
        return query.show == .later ? true : query.show == .saved ? false : nil
    }

    func load(_ query: Query) async {
        guard let api = session.api else { return }
        do {
            let source = query.source.flatMap(Operations.ReaderApiListItems.Input.Query.SourcePayload.init(rawValue:))
            let asked = Operations.ReaderApiListItems.Input.Query(show: query.show, source: source, feed: query.feed, tag: query.tag, q: query.search, limit: query.limit)
            // What was just removed and can still be brought back stays out, whatever the server says.
            let rows = try await api.readerApiListItems(query: asked).ok.body.json.filter { !self.hiddenItems.contains($0.id) }
            lists[query] = rows
            problems[query] = nil
            session.reached(true)
            if Kept.on, let later = keptList(query) { store.keep(rows, later: later) }
        } catch {
            if session.refused(error) || cancelled(error) { return }
            // With no connection, Read later and Saved are what this iPhone keeps of them.
            if unreached(error), Kept.on, let later = keptList(query), let rows = store.list(later: later) {
                session.reached(false)
                lists[query] = rows
                problems[query] = nil
            } else {
                problems[query] = unreached(error) && session.offline ? Reader.needsConnection : reason(error)
            }
        }
    }

    nonisolated static let needsConnection = "This needs a connection."

    /// Brings what this iPhone keeps up to date: sends what was done with no connection, reads
    /// the two lists, and fetches whole each item it does not yet hold. Each is fetched as
    /// something to keep, not as opened by the owner, so the server looks nothing up for it.
    func keepUp() async {
        guard Kept.on, !keepingUp, let api = session.api else { return }
        keepingUp = true
        defer { keepingUp = false }
        await sendWhatWaited()
        await load(Query(show: .later))
        await load(Query(show: .saved))
        guard !session.offline else { return }
        let wanted = store.wanted
        for id in wanted.subtracting(store.items) {
            guard let whole = try? await api.readerApiGetItem(path: .init(itemId: id), query: .init(keeping: true)).ok.body.json else { return }
            store.keep(whole)
            onPhone.insert(id)
        }
        store.drop(except: wanted)
        onPhone = store.items
        store.about.synced = .now
    }

    @ObservationIgnored private var keepingUp = false

    /// Sends what the owner did with no connection: what was read, and how far.
    private func sendWhatWaited() async {
        guard let api = session.api else { return }
        for change in store.waiting {
            do {
                let patch = Api.ItemPatch(read: change.read, progress: change.progress)
                took(try await api.readerApiChangeItem(path: .init(itemId: change.id), body: .json(patch)).ok.body.json)
                store.sent(change.id)
            } catch {
                // Still no connection: it goes on waiting. Refused (the item is gone): it never can be sent.
                if unreached(error) || cancelled(error) { return }
                store.sent(change.id)
            }
        }
    }

    /// Does with no connection what can wait to be sent: an item is marked read or its place is
    /// noted on this iPhone, and the server is told once it can be reached.
    private func whenOnline(_ change: Kept.Change) {
        store.wait(change)
        for (query, rows) in lists {
            guard let at = rows.firstIndex(where: { $0.id == change.id }) else { continue }
            if let read = change.read { lists[query]?[at].unread = !read }
            if let progress = change.progress { lists[query]?[at].progress = progress }
            store.took(lists[query]![at])
        }
        if let read = change.read { items[change.id]?.unread = !read }
        if let progress = change.progress { items[change.id]?.progress = progress }
        changes += 1
    }

    /// Stops keeping items on this iPhone and removes what is kept, or starts again.
    func keep(_ on: Bool) async {
        Kept.on = on
        if on {
            await keepUp()
        } else {
            store.clear()
            onPhone = []
        }
    }

    /// Reads an item whole: its text and every reply. Throws so the screen can say why not.
    /// `search` is what the owner searched for, if that is how they came to it: the server then
    /// says which of the item's words matched.
    func open(_ id: Int, search: String = "") async throws {
        guard let api = session.api else { return }
        do {
            let before = changes
            let fresh = try await api.readerApiGetItem(path: .init(itemId: id), query: .init(q: search)).ok.body.json
            // An open item is asked for again while it waits for something. An answer that was on
            // its way when the owner changed the item is older than the change (found 2026-12-06:
            // an item just saved was drawn unsaved again): what they changed is kept as it is held.
            if changes != before, let held = items[id] {
                items[id] = Reader.kept(fresh, from: held)
            } else {
                items[id] = fresh
            }
            session.reached(true)
            // The copy this iPhone keeps is the item as it was last seen.
            if onPhone.contains(id), let now = items[id] { store.keep(now) }
        } catch {
            if session.refused(error) { return }
            // With no connection an item this iPhone keeps is read from here.
            if unreached(error), Kept.on, let kept = items[id] ?? store.item(id) {
                session.reached(false)
                items[id] = kept
            } else {
                throw error
            }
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

    /// Where it stands, whether it is worth reading. Nothing is sent to a model by this. While a
    /// model is reading it, it is asked for again until there is an answer.
    func loadWorth(_ of: WorthOf) async {
        var (item, url): (Int?, String?) = (nil, nil)
        switch of {
        case .item(let id): item = id
        case .page(let address): url = address
        }
        repeat {
            await call { self.worths[of] = try await $0.readerApiGetWorth(query: .init(itemId: item, url: url)).ok.body.json }
            if worths[of]?.status == .asked { try? await Task.sleep(for: .seconds(1)) }
        } while worths[of]?.status == .asked && !Task.isCancelled
    }

    /// Asks a model whether it is worth reading, because the owner tapped the button.
    func askWorth(_ of: WorthOf) async throws {
        var body = Api.WorthOf()
        switch of {
        case .item(let id): body.itemId = id
        case .page(let address): body.url = address
        }
        guard let now = try await attempt({ try await $0.readerApiAskWorth(body: .json(body)).ok.body.json }) else { return }
        worths[of] = now
        if now.status == .asked { await loadWorth(of) }
    }

    func stopWorth(_ of: WorthOf) async {
        var (item, url): (Int?, String?) = (nil, nil)
        switch of {
        case .item(let id): item = id
        case .page(let address): url = address
        }
        await call { self.worths[of] = try await $0.readerApiStopWorth(query: .init(itemId: item, url: url)).ok.body.json }
    }

    /// What was checked in an item, which sends nothing to a model. While one is being searched
    /// for it is asked again, for the pages found so far and then the answer.
    func loadFacts(_ item: Int, whileAsked: Bool = false) async {
        if !whileAsked { await readFacts(item) }
        while facts[item]?.contains(where: { $0.status == .asked }) == true, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            await readFacts(item)
        }
    }

    private func readFacts(_ item: Int) async {
        await call { self.facts[item] = try await $0.readerApiListFacts(path: .init(itemId: item)).ok.body.json }
    }

    /// Has a model check or explain some words, because the owner asked. Says which check
    /// it is; one that could not be asked is shown with its reason, and not kept.
    func checkFact(in item: Int, _ place: Api.FactIn) async throws -> Int? {
        guard let now = try await attempt({ try await $0.readerApiCheckFact(path: .init(itemId: item), body: .json(place)).ok.body.json }) else { return nil }
        facts[item] = (facts[item] ?? []).filter { $0.id != now.id && $0.status != .failed } + [now]
        return now.id
    }

    func stopFact(_ id: Int, in item: Int) async {
        await call { _ = try await $0.readerApiStopFact(path: .init(checkId: id)).noContent }
        await readFacts(item)
    }

    func loadCounts() async {
        await call { self.counts = try await $0.readerApiCounts().ok.body.json }
    }

    /// Marks an item read or unread, saved or not, to read later or not, and says whether it was
    /// done. `quietly` is for what the owner did not ask for by itself.
    @discardableResult func change(_ id: Int, read: Bool? = nil, saved: Bool? = nil, later: Bool? = nil, quietly: Bool = false) async -> Bool {
        guard let api = session.api else { return false }
        do {
            let patch = Api.ItemPatch(read: read, saved: saved, later: later)
            took(try await api.readerApiChangeItem(path: .init(itemId: id), body: .json(patch)).ok.body.json)
            if read == true { readStory(of: id) }
        } catch {
            if session.refused(error) || cancelled(error) { return false }
            guard unreached(error), session.offline else {
                if !quietly { say("\(saved == true ? "Not saved" : "Not changed"). \(reason(error))") }
                return false
            }
            // With no connection, reading can wait to be told; keeping and queueing cannot.
            if saved == nil, later == nil, let read {
                whenOnline(.init(id: id, read: read))
            } else {
                say(Reader.needsConnection)
            }
            return false
        }
        await loadCounts()
        return true
    }

    /// The title of an item that is in a list, for the way on to it.
    func title(of id: Int) -> String? {
        for rows in lists.values { if let row = rows.first(where: { $0.id == id }) { return row.title } }
        return items[id]?.title
    }

    /// Read once: a copy of a story that was opened reads the row that stands for it.
    private func readStory(of id: Int) {
        for (query, rows) in lists {
            for (at, row) in rows.enumerated() where row.also?.contains(where: { $0.id == id && !$0.mentions }) == true {
                lists[query]?[at].unread = false
            }
        }
    }

    /// Notes how far down an item the owner has read. Nothing else can have changed, so nothing
    /// is asked for again.
    func note(_ id: Int, progress: Double) async {
        guard let api = session.api else { return }
        do {
            took(try await api.readerApiChangeItem(path: .init(itemId: id), body: .json(.init(progress: progress))).ok.body.json)
        } catch {
            if !session.refused(error), unreached(error), session.offline { whenOnline(.init(id: id, progress: progress)) }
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

    /// A link's page as it would be kept, to read before deciding (owner's request, 2026-12-07).
    /// Nothing is kept by looking; keeping it afterwards does not fetch it again.
    func preview(_ address: String) async throws -> Api.PreviewOut? {
        guard let api = session.api else { return nil }
        do {
            return try await api.readerApiPreviewPage(body: .json(.init(url: address))).ok.body.json
        } catch {
            if !session.refused(error) { throw error }
            return nil
        }
    }

    /// Folds a reply, with those under it, or opens it again. Shown at once; the server remembers it.
    func fold(item id: Int, reply index: Int, _ folded: Bool) async {
        changes += 1
        items[id]?.comments[index].folded = folded
        await call { _ = try await $0.readerApiFoldReply(path: .init(itemId: id, index: index), body: .json(.init(folded: folded))) }
    }

    func loadHighlights() async {
        await call { self.highlights = try await $0.readerApiListHighlights(query: .init(books: true)).ok.body.json }
    }

    func loadTodaysHighlights() async {
        await call { self.todaysHighlights = try await $0.readerApiTodaysHighlights(query: .init(books: true)).ok.body.json }
    }

    /// Highlights as one Markdown file, written by the server, ready to be shared. Nil if it
    /// could not be had, which `call` has then said.
    func markdown(_ ids: [Int]) async -> URL? {
        var file: URL?
        await call { api in
            let said = try await api.readerApiHighlightsAsMarkdown(body: .json(.init(ids: ids))).ok.body.json
            let place = FileManager.default.temporaryDirectory.appending(path: "munim-highlights.md")
            try Data(said.markdown.utf8).write(to: place)
            file = place
        }
        return file
    }

    func loadTags() async {
        await call { self.tags = try await $0.readerApiListTags().ok.body.json }
    }

    /// Sets an item's tags to exactly these. The server keeps each in lower case, so what it
    /// answers is what is shown. A tag's own list is asked for again when it is next looked at.
    func tag(item id: Int, _ names: [String]) async {
        // Shown at once, so that a second tag added before the answer comes is added to the first.
        changes += 1
        items[id]?.tags = names
        await call { api in
            self.took(try await api.readerApiTagItem(path: .init(itemId: id), body: .json(.init(tags: names))).ok.body.json)
            self.lists = self.lists.filter { $0.key.tag == nil }
        }
        await loadTags()
    }

    /// Sets a highlight's own tags, which are apart from its item's.
    func tag(highlight id: Int, _ names: [String]) async {
        await call { api in
            let now = try await api.readerApiTagHighlight(path: .init(highlightId: id), body: .json(.init(tags: names))).ok.body.json
            if let at = self.highlights?.firstIndex(where: { $0.id == id }) { self.highlights?[at] = now }
        }
        await loadTags()
    }

    /// Keeps some words of an item as a highlight: where they are, and the words themselves.
    @discardableResult func highlight(item id: Int, _ passage: Passage) async -> Int? {
        var made: Api.HighlightOut?
        await call { api in
            let now = try await api.readerApiAddHighlight(path: .init(itemId: id), body: .json(.init(passage))).created.body.json
            self.took(now)
            made = now
        }
        await loadCounts()
        return made?.id
    }

    /// A highlight as the server now has it, put wherever it is held.
    func took(_ now: Api.HighlightOut) {
        changes += 1
        if let at = highlights?.firstIndex(where: { $0.id == now.id }) { highlights?[at] = now } else { highlights?.insert(now, at: 0) }
        guard let item = now.itemId else { return }
        if let at = items[item]?.highlights.firstIndex(where: { $0.id == now.id }) { items[item]?.highlights[at] = now.place } else { items[item]?.highlights.append(now.place) }
        if let whole = items[item], store.items.contains(item) { store.keep(whole) }
    }

    func dropped(highlight id: Int) {
        changes += 1
        highlights?.removeAll { $0.id == id }
        todaysHighlights?.removeAll { $0.id == id }
        for item in items.keys { items[item]?.highlights.removeAll { $0.id == id } }
    }

    /// Writes, changes or (with nothing) clears a highlight's note.
    func note(_ id: Int, _ note: String) async {
        await call { api in
            self.took(try await api.readerApiChangeHighlight(path: .init(highlightId: id), body: .json(.init(note: note))).ok.body.json)
        }
    }

    /// Gives a highlight another colour, which the next is made in too.
    func tint(_ id: Int, _ tint: Tint) async {
        Tint.now = tint
        await call { api in
            self.took(try await api.readerApiChangeHighlight(path: .init(highlightId: id), body: .json(.init(colour: .init(rawValue: tint.rawValue)))).ok.body.json)
        }
    }

    func removeHighlight(_ id: Int) async {
        await call { api in
            _ = try await api.readerApiRemoveHighlight(path: .init(highlightId: id)).noContent
            self.dropped(highlight: id)
        }
        await loadCounts()
    }

    /// What was just removed and can still be brought back, or what came of a removal that failed.
    struct Removed {
        let says: String
        var undo: (() -> Void)?
    }

    private(set) var removed: Removed?
    @ObservationIgnored private var waiting: (() async -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// The items and questions taken off the screen and not yet off the server.
    @ObservationIgnored private var hiddenItems: Set<Int> = []
    @ObservationIgnored var hiddenAsks: Set<Int> = []

    /// Removes something on screen at once and on the server ten seconds on (owner's request,
    /// 2026-12-06, in place of a question before every removal): until then Undo brings it
    /// back, and the server was never asked. A second removal sends the first on its way.
    /// `run` asks the server; `back` reads again what was taken off the screen.
    func later(_ says: String, run: @escaping () async throws -> Void, back: @escaping () async -> Void) {
        sendWaiting()
        waiting = { [weak self] in
            do {
                try await run()
            } catch {
                await back()
                let sorry = "Not removed. \(reason(error))"
                self?.removed = Removed(says: sorry)
                try? await Task.sleep(for: .seconds(8))
                if self?.removed?.says == sorry { self?.removed = nil }
            }
        }
        removed = Removed(says: says) { [weak self] in
            self?.timer?.cancel()
            self?.waiting = nil
            self?.removed = nil
            Task { await back() }
        }
        UIAccessibility.post(notification: .announcement, argument: says)
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.sendWaiting() }
        }
    }

    /// Says what was just done, for ten seconds, with a way to take it back if there is one.
    /// Unlike a removal, what it speaks of is done already: Undo asks for the opposite.
    func say(_ says: String, undo: (() -> Void)? = nil) {
        sendWaiting()
        removed = Removed(says: says, undo: undo.map { undo in { [weak self] in
            self?.removed = nil
            undo()
        } })
        UIAccessibility.post(notification: .announcement, argument: says)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if self?.removed?.says == says { self?.removed = nil }
        }
    }

    /// Marks many items read at once (owner's request, 2026-12-09): the ones named, or with
    /// none named the whole of a list on the server, the items it has not shown included. It is
    /// done at once and can be taken back for ten seconds; taking it back names what it
    /// changed, so what was read before stays read.
    func markRead(ids: [Int]? = nil, of list: Query = Query()) async {
        await call(or: { self.say("Not marked. \($0)") }) { api in
            let changed = try await self.mark(api, Api.ReadIn(ids: ids, source: list.source.flatMap(Api.ReadIn.SourcePayload.init(rawValue:)), feed: list.feed, tag: list.tag, read: true))
            guard !changed.isEmpty else { return self.say("Nothing here was unread.") }
            self.say("Marked \(changed.count) \(changed.count == 1 ? "item" : "items") as read.") { [weak self] in
                Task {
                    await self?.call { _ = try await self?.mark($0, Api.ReadIn(ids: changed, read: false)) }
                    await self?.loadCounts()
                }
            }
        }
        await loadCounts()
    }

    /// Asks the server, and writes what it changed into the lists and the items held.
    private func mark(_ api: Client, _ body: Api.ReadIn) async throws -> [Int] {
        let changed = try await api.readerApiMarkRead(body: .json(body)).ok.body.json.ids
        let ids = Set(changed), unread = body.read == false
        for query in lists.keys {
            lists[query] = lists[query]?.map { row in
                var row = row
                if ids.contains(row.id) { row.unread = unread }
                return row
            }
        }
        for id in changed { items[id]?.unread = unread }
        changes += 1
        return changed
    }

    private func sendWaiting() {
        guard let send = waiting else { return }
        waiting = nil
        removed = nil
        timer?.cancel()
        Task { await send() }
    }

    /// Takes a saved page or an email off every list now, and removes it for real unless undone.
    func removeLater(_ id: Int, email: Bool) {
        hiddenItems.insert(id)
        for query in lists.keys { lists[query]?.removeAll { $0.id == id } }
        later(email ? "Email removed" : "Page removed") { [weak self] in
            try await self?.remove(id)
            self?.hiddenItems.remove(id)
        } back: { [weak self] in
            self?.hiddenItems.remove(id)
            for query in (self?.lists.keys).map(Array.init) ?? [] { await self?.load(query) }
        }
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
        worths = [:]
        facts = [:]
        counts = nil
        highlights = nil
        todaysHighlights = nil
        tags = nil
        feeds = nil
        watches = nil
        digests = nil
        notifications = nil
        checked = nil
        asks = nil
        books = nil
        bookSitting = nil
        reading = nil
        bookEnded = nil
        hiddenBooks = []
        // A removal still waiting belongs to the session that is over: it is not sent.
        timer?.cancel()
        waiting = nil
        removed = nil
        hiddenItems = []
        hiddenAsks = []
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
                if belongs {
                    // A change's answer does not say where else the item's story is.
                    var item = item
                    item.also = rows[at].also
                    lists[query]?[at] = item
                } else {
                    lists[query]?.remove(at: at)
                }
            }
        }
        changes += 1
        if Kept.on { store.took(item) }
        items[item.id]?.unread = item.unread
        items[item.id]?.savedAt = item.savedAt
        items[item.id]?.laterAt = item.laterAt
        items[item.id]?.tags = item.tags
        items[item.id]?.progress = item.progress
    }

    /// How many times the owner has changed an open item, so that an answer asked for before a
    /// change is told from one asked for after it.
    @ObservationIgnored private var changes = 0

    /// An item as the server just gave it, with what the owner can change taken from the one
    /// held: its marks, its tags, how far it was read, which replies are folded and its highlights.
    nonisolated static func kept(_ fresh: Api.ItemDetail, from held: Api.ItemDetail) -> Api.ItemDetail {
        var now = fresh
        now.unread = held.unread
        now.savedAt = held.savedAt
        now.laterAt = held.laterAt
        now.progress = held.progress
        now.tags = held.tags
        now.highlights = held.highlights
        for (index, reply) in held.comments.enumerated() where index < now.comments.count {
            now.comments[index].folded = reply.folded
        }
        return now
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
            session.reached(true)
        } catch {
            if session.refused(error) { return }
            // With no connection, what was asked for is said to need one, not to have failed.
            failed(unreached(error) && session.offline ? Reader.needsConnection : reason(error))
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
    /// The list it was opened from, by its items' numbers, to go on to the one before or after.
    var among: [Int] = []

    /// The item a step along that list: none past either end, or for one opened by itself.
    func step(_ by: Int) -> Opened? {
        guard let at = among.firstIndex(of: id), among.indices.contains(at + by) else { return nil }
        return Opened(id: among[at + by], search: search, among: among)
    }
}

/// How long ago, in the largest whole unit and the short form, as the web app says it (`age`).
func age(of date: Date, now: Date = .now) -> String {
    // A source whose clock is ahead must not show a negative age.
    let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 60 * 24 { return "\(minutes / 60)h" }
    return "\(minutes / (60 * 24))d"
}
