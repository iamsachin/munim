import SwiftUI

/// Something begun and not finished: an item, or a book from the Reading shelf.
struct Begun: Identifiable {
    enum What { case item(Api.ItemOut), book(Api.BookOut) }
    let id: String
    let what: What
    let title: String
    let from: String
    /// When it was last read.
    let at: Date
    let progress: Double
    let left: String

    /// What is begun, the last read first (owner's request, mocked and approved 2026-12-28; the
    /// web's `useBegun`).
    static func all(_ items: [Api.ItemOut], _ books: [Api.BookOut]) -> [Begun] {
        let read = items.filter { started(minutes: $0.minutes, video: $0.media == .video, progress: $0.progress) }.map {
            Begun(id: "item:\($0.id)", what: .item($0), title: $0.title, from: $0.origin, at: $0.reachedAt ?? $0.publishedAt, progress: $0.progress, left: "\(minutesLeft(minutes: $0.minutes, progress: $0.progress)) min left")
        }
        let shelf = books.filter { $0.shelf == .reading }.map {
            Begun(id: "book:\($0.id)", what: .book($0), title: $0.title, from: $0.author, at: $0.readAt ?? $0.addedAt, progress: BookMeasure.share($0.at, of: $0.letters), left: "\(BookMeasure.time($0.letters - $0.at)) left")
        }
        return (read + shelf).sorted { $0.at > $1.at }
    }
}

extension Reader {
    static let begun = Query(show: .begun)

    /// Nil until the list is here.
    var begun: [Begun]? {
        lists[Reader.begun].map { Begun.all($0, books ?? []).filter { !finishing.contains($0.id) } }
    }

    func loadBegun() async {
        async let items: Void = load(Reader.begun)
        async let books: Void = loadBooks()
        _ = await (items, books)
    }

    /// Takes one off the list now, and marks it finished for real unless undone.
    func finish(_ one: Begun) {
        finishing.insert(one.id)
        later("\(one.title) finished") { [weak self] in
            _ = try await self?.attempt { api in
                switch one.what {
                case .item(let item): _ = try await api.readerApiChangeItem(path: .init(itemId: item.id), body: .json(.init(read: true, progress: 1))).ok
                case .book(let book): _ = try await api.readerBookApiChangeBook(path: .init(bookId: book.id), body: .json(.init(shelf: .done))).ok
                }
            }
            await self?.loadBegun()
            await self?.loadCounts()
            self?.finishing.remove(one.id)
        } back: { [weak self] in
            self?.finishing.remove(one.id)
        }
    }
}

/// How far it is read, as a short bar, and what is left.
struct BegunLeft: View {
    @Environment(\.theme) private var theme
    let one: Begun
    var from = false

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(theme.line).frame(width: 48, height: 3)
                .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: 48 * one.progress, height: 3) }
                .accessibilityHidden(true)
            Text([one.left, from ? one.from : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
        }
    }
}

/// Everything begun and not finished, to go on with or to be done with.
struct GoingView: View {
    @Environment(Reader.self) private var reader
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    let open: (Opened) -> Void
    @State private var book: BookAt?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let begun = reader.begun {
                    if begun.isEmpty { Quiet(Empty.begun).padding(.vertical, 10) }
                    ForEach(begun) { row($0) }
                } else if let problem = reader.problems[Reader.begun] {
                    Problem(reason: problem) { await reader.loadBegun() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(.horizontal, 16)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .refreshable { await reader.loadBegun() }
        .task(id: session.returns) { await reader.loadBegun() }
        .fullScreenCover(item: $book, onDismiss: { Task { await reader.loadBegun() } }) { BookScreen(id: $0.id, title: $0.title) }
    }

    private func row(_ one: Begun) -> some View {
        HStack(spacing: 12) {
            Button {
                switch one.what {
                case .item(let item): open(Opened(id: item.id))
                case .book(let shown): book = BookAt(id: shown.id, title: shown.title)
                }
            } label: {
                HStack(spacing: 12) {
                    Group {
                        switch one.what {
                        case .item(let item): SourceTag(source: item.source.rawValue, icon: item.icon, size: 24)
                        case .book(let book): BookCover(title: "", author: "", src: book.cover, width: 28)
                        }
                    }
                    .frame(width: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(one.title).font(.sans(16.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        BegunLeft(one: one, from: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 64)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            Button("Finished") { reader.finish(one) }
                .font(.sans(14, .semibold))
                .foregroundStyle(theme.mute)
                .frame(minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityLabel("Finished: \(one.title)")
        }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}
