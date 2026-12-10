import Foundation

/// What is kept on this iPhone to be read with no connection (owner's request, mocked and
/// approved 2026-12-10): the Read later and Saved lists, each of their items whole, and what the
/// owner did while there was no connection, to be sent once there is one. Files in the app's own
/// space, which iOS keeps from other apps; everything goes when the owner signs out.
///
/// Pictures are not kept yet (the owner's choice: text first), so one says it needs a connection.
struct Kept {
    /// Something done with no connection: an item marked read, or how far it was read.
    struct Change: Codable, Equatable {
        var id: Int
        var read: Bool?
        var progress: Double?
    }

    /// What is known of the whole: whether the session was open when last heard of, which is
    /// what lets the kept items be read with no server to ask, and when they were last brought
    /// up to date.
    struct About: Codable, Equatable {
        var open = false
        var synced: Date?
    }

    let folder: URL

    static let standard = Kept(folder: URL.applicationSupportDirectory.appending(path: "Kept"))
    private static let key = "munim.offline"

    /// Whether items are kept at all. On unless the owner switched it off.
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    // MARK: The two lists

    func list(later: Bool) -> [Api.ItemOut]? {
        read([Api.ItemOut].self, from: later ? "later.json" : "saved.json")
    }

    func keep(_ rows: [Api.ItemOut], later: Bool) {
        write(rows, to: later ? "later.json" : "saved.json")
    }

    /// The items the two lists hold, which are the ones worth keeping whole.
    var wanted: Set<Int> {
        Set(((list(later: true) ?? []) + (list(later: false) ?? [])).map(\.id))
    }

    // MARK: Their items

    func item(_ id: Int) -> Api.ItemDetail? {
        read(Api.ItemDetail.self, from: "items/\(id).json")
    }

    func keep(_ item: Api.ItemDetail) {
        write(item, to: "items/\(item.id).json")
    }

    /// The items kept whole.
    var items: Set<Int> {
        // By address, not by path: the folder is under "Application Support", and a path with
        // its space written as %20 names nothing (the list came back empty, so no row said its
        // item was kept and every item was fetched again each time).
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: "items"), includingPropertiesForKeys: nil)) ?? []
        return Set(files.compactMap { Int($0.deletingPathExtension().lastPathComponent) })
    }

    /// Removes the items that are in neither list any more.
    func drop(except wanted: Set<Int>) {
        for id in items.subtracting(wanted) {
            try? FileManager.default.removeItem(at: folder.appending(path: "items/\(id).json"))
        }
    }

    /// Writes a change the owner made into the copy kept, so that it is as they left it.
    func took(_ row: Api.ItemOut) {
        for later in [true, false] {
            guard var rows = list(later: later), let at = rows.firstIndex(where: { $0.id == row.id }) else { continue }
            rows[at] = row
            keep(rows, later: later)
        }
        guard var whole = item(row.id) else { return }
        whole.unread = row.unread
        whole.progress = row.progress
        whole.savedAt = row.savedAt
        whole.laterAt = row.laterAt
        whole.tags = row.tags
        keep(whole)
    }

    // MARK: What waits to be sent

    var waiting: [Change] {
        read([Change].self, from: "waiting.json") ?? []
    }

    /// Adds a change to what waits. One item has one line: its latest mark and its latest place.
    func wait(_ change: Change) {
        var all = waiting
        if let at = all.firstIndex(where: { $0.id == change.id }) {
            all[at].read = change.read ?? all[at].read
            all[at].progress = change.progress ?? all[at].progress
        } else {
            all.append(change)
        }
        write(all, to: "waiting.json")
    }

    /// A change was sent, or cannot be: it waits no more.
    func sent(_ id: Int) {
        write(waiting.filter { $0.id != id }, to: "waiting.json")
    }

    // MARK: The whole

    var about: About {
        get { read(About.self, from: "about.json") ?? About() }
        nonmutating set { write(newValue, to: "about.json") }
    }

    /// How much room it all takes, in bytes.
    var size: Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Removes everything kept: the owner signed out, named another server, or switched it off.
    func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func write(_ value: some Encodable, to name: String) {
        let file = folder.appending(path: name)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Readable once the iPhone has been unlocked after it was started, so that the lists can
        // be brought up to date while it is in a pocket; never by another app.
        try? JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
