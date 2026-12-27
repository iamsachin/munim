import SwiftUI
import OpenAPIRuntime
import UniformTypeIdentifiers

/// Letters to a page, and to a minute at 230 words: a book's length and the time left in it are
/// told from its text and not from the screen, so they are the same on every device (the web's
/// `reader/book.ts`).
enum BookMeasure {
    static let page = 1500
    static let minute = 1311

    static func page(at letters: Int) -> Int { letters / page + 1 }
    static func pages(in letters: Int) -> Int { max(1, (letters + page - 1) / page) }

    /// "8 min", "1 h 51 min".
    static func time(_ letters: Int) -> String { time(minutes: Double(letters) / Double(minute)) }

    static func time(minutes exact: Double) -> String {
        let minutes = max(1, Int(exact.rounded()))
        guard minutes >= 60 else { return "\(minutes) min" }
        return "\(minutes / 60) h" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
    }

    static func share(_ at: Int, of letters: Int) -> Double { Double(at) / Double(max(1, letters)) }
    static func percent(_ at: Int, of letters: Int) -> String { "\(Int((share(at, of: letters) * 100).rounded()))%" }

    /// The letters read on a page, now that another is on screen: up to where that one begins if
    /// it goes on from there, and none if the owner went elsewhere (the web's `readOn`).
    static func read(on was: Range<Int>, now: Range<Int>, pages: Bool) -> Range<Int> {
        let reach = pages ? was.upperBound : was.lowerBound + 4 * page
        let on = now.lowerBound > was.lowerBound && now.lowerBound <= reach
        return was.lowerBound..<(on ? now.lowerBound : was.lowerBound)
    }
}

extension Api.BookOut: Identifiable {
    typealias Shelf = ShelfPayload
    var inSeries: String { [series, seriesNumber].filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension Reader {
    func loadBooks() async {
        booksProblem = nil
        await call(or: { booksProblem = $0 }) { api in
            books = try await api.readerBookApiListBooks().ok.body.json.filter { !hiddenBooks.contains($0.id) }
        }
    }

    /// What Today says of books beside the shelf.
    func loadReading() async {
        await call { api in
            async let sitting = api.readerBookApiSitting().ok.body.json
            async let reading = api.readerBookApiReading().ok.body.json
            (self.bookSitting, self.reading) = try await (sitting, reading)
        }
    }

    /// Puts a file on the shelf and looks it up at Open Library. Nil if the session is over.
    func addBook(_ file: URL) async throws -> Api.BookDetail? {
        let reached = file.startAccessingSecurityScopedResource()
        defer { if reached { file.stopAccessingSecurityScopedResource() } }
        // Read from the disk as it is sent, so that a large one never fills the memory.
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let there = Set((books ?? []).map(\.id))
        let added = try await attempt { api in
            try await api.readerBookApiAddBook(body: .multipartForm([.file(.init(payload: .init(body: HTTPBody(data)), filename: file.lastPathComponent))]))
        }
        guard let added else { return nil }
        let book = switch added {
        case .ok(let it): try it.body.json
        case .created(let it): try it.body.json
        default: throw Refused(status: 500, detail: "The server did not take the file.")
        }
        defer { Task { await loadBooks(); await loadCounts() } }
        if there.contains(book.id) { return book }
        // What it cannot be asked for now, Refresh details asks for later.
        return (try? await bookDetails(book.id)) ?? book
    }

    /// Asks Open Library about a book. `again` reads the file's own words first.
    func bookDetails(_ id: Int, again: Bool = false) async throws -> Api.BookDetail? {
        try await attempt { try await $0.readerBookApiFindDetails(path: .init(bookId: id), body: .json(.init(again: again))).ok.body.json }
    }

    func changeBook(_ id: Int, _ patch: Api.BookPatch) async throws -> Api.BookDetail? {
        let book = try await attempt { try await $0.readerBookApiChangeBook(path: .init(bookId: id), body: .json(patch)).ok.body.json }
        await loadBooks()
        return book
    }

    func removeBook(_ book: Api.BookOut) {
        hiddenBooks.insert(book.id)
        books?.removeAll { $0.id == book.id }
        later("\(book.title) removed") { [weak self] in
            _ = try await self?.attempt { try await $0.readerBookApiRemoveBook(path: .init(bookId: book.id)).noContent }
            await self?.loadCounts()
        } back: { [weak self] in
            self?.hiddenBooks.remove(book.id)
            await self?.loadBooks()
        }
    }
}

/// A book's cover: its picture, or one drawn from its title and author. It is beside those words
/// wherever it is shown, so it says nothing itself.
struct BookCover: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    let title: String
    let author: String
    let src: String?
    let width: CGFloat

    var body: some View {
        Group {
            if let src, let url = URL(string: src, relativeTo: session.server) {
                AsyncImage(url: url.absoluteURL) { shown in
                    if let image = shown.image { image.resizable().scaledToFill() } else { drawn }
                }
            } else {
                drawn
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(.rect(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.line))
        .accessibilityHidden(true)
    }

    private var drawn: some View {
        VStack(alignment: .leading) {
            Text(title).font(.sans(width > 120 ? 17 : 13, .semibold)).lineLimit(5)
            Spacer(minLength: 0)
            Text(author).font(.meta(11)).foregroundStyle(theme.mute).lineLimit(2)
        }
        .foregroundStyle(theme.ink)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(theme.card)
        .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 5) }
    }
}

/// How far a book is read: a line, and in words unless `bare`.
struct BookProgress: View {
    @Environment(\.theme) private var theme
    let at: Int
    let letters: Int
    var bare = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(theme.line).frame(height: 4).overlay(alignment: .leading) {
                GeometryReader { room in
                    Capsule().fill(theme.accent).frame(width: room.size.width * BookMeasure.share(at, of: letters))
                }
            }
            .accessibilityHidden(true)
            if !bare {
                Text("\(BookMeasure.percent(at, of: letters)) · \(BookMeasure.time(letters - at)) left").font(.meta(13)).foregroundStyle(theme.mute)
            }
        }
    }
}
