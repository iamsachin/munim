import SwiftUI
import UniformTypeIdentifiers

/// The owner's books by their covers, the one being read on top, as on the web.
struct BooksView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    @Environment(Session.self) private var session
    @State private var shelf: Api.BookOut.Shelf?
    @State private var choosing = false
    @State private var adding: String?
    @State private var refused: String?
    /// The book whose details are shown, and the one that is open.
    @State private var shown: Api.BookOut?
    @State private var open: Api.BookOut?

    static let shelves: [(Api.BookOut.Shelf, String)] = [(.reading, "Reading"), (.want, "Want to read"), (.done, "Finished")]
    static let files = ["epub", "mobi", "azw3", "azw", "prc"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        NavigationStack {
            Group {
                if let books = reader.books {
                    if books.isEmpty { empty } else { filled(books) }
                } else if let problem = reader.booksProblem {
                    Problem(reason: problem) { await reader.loadBooks() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .screenHeader("Books") {
                Button("Add a book", systemImage: "plus") { choosing = true }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .disabled(adding != nil)
            }
            .task(id: session.returns) { await refresh() }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: Self.files) { result in
            if case .success(let file) = result { add(file) }
        }
        .sheet(item: $shown) { BookDetails(id: $0.id, title: $0.title) { open = $0 }.modifier(Everywhere()) }
        .fullScreenCover(item: $open) { book in
            BookScreen(id: book.id, title: book.title)
        }
        .onChange(of: open == nil) { if open == nil { Task { await refresh() } } }
    }

    private func add(_ file: URL) {
        adding = file.lastPathComponent
        refused = nil
        Task {
            defer { adding = nil }
            do {
                guard let book = try await reader.addBook(file) else { return }
                await reader.loadBooks()
                shown = reader.books?.first { $0.id == book.id }
            } catch {
                refused = "\(file.lastPathComponent): \(reason(error))"
            }
        }
    }

    /// What is being done with a file, and why one was not taken.
    @ViewBuilder private var news: some View {
        if let adding {
            HStack(spacing: 10) {
                ProgressView()
                Text("Adding \(adding)").font(.sans(15)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let refused { StatusLine(text: refused, bad: true) }
    }

    /// Books can come by mail as well; where to is set there.
    private var byMail: some View {
        NavigationLink { BookMailView() } label: {
            HStack(spacing: 8) {
                Image(systemName: "envelope")
                Text("Add books by mail")
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.mute)
            }
            .font(.sans(15, .semibold)).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                news
                Text("No books yet").font(.sans(22, .semibold, relativeTo: .title2))
                Text("Add an EPUB, MOBI or AZW3 file and read it here. Your place and bookmarks are kept on your server.")
                    .foregroundStyle(theme.mute)
                Button("Add a book") { choosing = true }.buttonStyle(MunimButton()).disabled(adding != nil)
                byMail
            }
            .padding(16)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func filled(_ books: [Api.BookOut]) -> some View {
        // The list has what was read last first.
        let now = shelf == nil ? books.first { $0.shelf == .reading } : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        Chip(title: "All \(books.count)", on: shelf == nil) { shelf = nil }
                        ForEach(Self.shelves, id: \.0) { each, name in
                            Chip(title: "\(name) \(books.count { $0.shelf == each })", on: shelf == each) { shelf = each }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -16)
                news
                if let now { reading(now) }
                if shelf == nil { YourReading { at in open = books.first { $0.id == at.id } } }
                if let shelf {
                    let some = books.filter { $0.shelf == shelf }
                    if some.isEmpty { Quiet("No book is on this shelf.") } else { grid(some) }
                } else {
                    ForEach(Self.shelves, id: \.0) { each, name in
                        let some = books.filter { $0.shelf == each && $0.id != now?.id }
                        if !some.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(each == .reading ? "Also reading" : name).font(.sans(17, .semibold)).accessibilityAddTraits(.isHeader)
                                grid(some)
                            }
                        }
                    }
                    byMail
                }
            }
            .padding(16)
        }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        async let books: Void = reader.loadBooks()
        async let read: Void = reader.loadReading()
        _ = await (books, read)
    }

    private func reading(_ book: Api.BookOut) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Button { open = book } label: { BookCover(title: book.title, author: book.author, src: book.cover, width: pad == nil ? 112 : 168) }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title).font(.sans(20, .semibold, relativeTo: .title3)).lineLimit(3)
                Text(book.author).foregroundStyle(theme.mute).lineLimit(1)
                if !book.chapter.isEmpty { Text(book.chapter).font(.sans(15)).lineLimit(2) }
                BookProgress(at: book.at, letters: book.letters)
                HStack(spacing: 8) {
                    Button("Continue") { open = book }.buttonStyle(MunimButton()).accessibilityLabel("Continue reading \(book.title)")
                    Button("Details") { shown = book }.buttonStyle(MunimButton(quiet: true))
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 380)
        }
    }

    private func grid(_ books: [Api.BookOut]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: pad == nil ? 98 : 140), spacing: 16, alignment: .top)], alignment: .leading, spacing: 22) {
            ForEach(books) { book in
                Button { open = book } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BookCover(title: book.title, author: book.author, src: book.cover, width: pad == nil ? 104 : 140)
                        if book.shelf == .reading { BookProgress(at: book.at, letters: book.letters, bare: true) }
                        Text(book.title).font(.sans(14, .semibold, relativeTo: .subheadline)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(book.author).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
                        Text(stands(book)).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Details", systemImage: "info.circle") { shown = book }
                    Button("Remove book", systemImage: "trash", role: .destructive) { reader.removeBook(book) }
                }
                .accessibilityAction(named: "Details") { shown = book }
            }
        }
    }

    /// What stands under a book's title, as on the web.
    private func stands(_ book: Api.BookOut) -> String {
        switch book.shelf {
        case .reading: "\(BookMeasure.percent(book.at, of: book.letters)) · \(BookMeasure.time(book.letters - book.at)) left"
        case .done: book.rating > 0 ? String(repeating: "★", count: book.rating) : "Finished"
        case .want: (book.mailed ? "By mail · " : "") + BookMeasure.time(book.letters)
        }
    }
}

/// What is known of a book, its shelf and the owner's stars, and the way to put its title right.
struct BookDetails: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let id: Int
    let title: String
    let read: (Api.BookOut) -> Void
    @State private var book: Api.BookDetail?
    @State private var wrong: String?
    @State private var busy = false
    @State private var editing = false
    @State private var name = ""
    @State private var author = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                if let book { about(book) } else if let wrong { Problem(reason: wrong, retry: load).padding(.top, 80) } else { ProgressView().padding(.top, 80) }
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .navigationTitle(book?.title ?? title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await load() }
    }

    private func load() async {
        wrong = nil
        await reader.call(or: { wrong = $0 }) { book = try await $0.readerBookApiGetBook(path: .init(bookId: id)).ok.body.json }
    }

    private func change(_ patch: Api.BookPatch) {
        Task {
            wrong = nil
            do { if let now = try await reader.changeBook(id, patch) { book = now } } catch { wrong = reason(error) }
        }
    }

    private func about(_ book: Api.BookDetail) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                BookCover(title: book.title, author: book.author, src: book.cover, width: 112)
                VStack(alignment: .leading, spacing: 8) {
                    Text(book.title).font(.sans(20, .semibold, relativeTo: .title3))
                    Text([book.author, book.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(theme.mute)
                    BookProgress(at: book.at, letters: book.letters)
                }
            }
            if let wrong { StatusLine(text: wrong, bad: true) }
            Button(book.at > 0 ? "Continue reading" : "Start reading") {
                guard let opened = reader.books?.first(where: { $0.id == id }) else { return }
                dismiss()
                read(opened)
            }
            .buttonStyle(MunimButton())
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Shelf")
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(BooksView.shelves, id: \.0) { each, name in
                            Chip(title: name, on: book.shelf.rawValue == each.rawValue) { change(.init(shelf: .init(rawValue: each.rawValue))) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Your rating")
                HStack(spacing: 0) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            // The star it has, pressed again, takes the rating off.
                            change(.init(rating: star == book.rating ? 0 : star))
                        } label: {
                            Image(systemName: star <= book.rating ? "star.fill" : "star")
                                .font(.system(size: 20))
                                .foregroundStyle(star <= book.rating ? theme.accent : theme.dim)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(star) of 5")
                        .accessibilityAddTraits(star == book.rating ? .isSelected : [])
                    }
                }
                .padding(.leading, -10)
            }
            if !book.about.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.about).font(.sans(16)).lineSpacing(4).textSelection(.enabled)
                    Text("Description from \(book.aboutInFile ? "the file" : "Open Library")").font(.meta(12.5)).foregroundStyle(theme.mute)
                }
            }
            facts(book)
            editor(book)
            Button("Remove book", role: .destructive) {
                guard let gone = reader.books?.first(where: { $0.id == id }) else { return }
                dismiss()
                reader.removeBook(gone)
            }
            .foregroundStyle(theme.a3)
            .frame(minHeight: 44)
        }
        .padding(16)
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func facts(_ book: Api.BookDetail) -> some View {
        let all: [(String, String)] = [
            ("Series", [book.series, book.seriesNumber].filter { !$0.isEmpty }.joined(separator: ", ")),
            ("Genres", book.genres.joined(separator: ", ")), ("Translator", book.translator), ("Publisher", book.publisher),
            ("Language", Locale(identifier: "en").localizedString(forLanguageCode: book.language) ?? book.language), ("ISBN", book.isbn),
            ("Length", "\(BookMeasure.pages(in: book.letters)) pages, about \(BookMeasure.time(book.letters))"),
            ("File", "\(book.format), \(Int64(book.size).formatted(.byteCount(style: .file)))"),
        ].filter { !$0.1.isEmpty }
        return Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(all, id: \.0) { name, value in
                GridRow {
                    Text(name).foregroundStyle(theme.mute)
                    Text(value)
                }
            }
        }
        .font(.sans(15, relativeTo: .subheadline))
    }

    @ViewBuilder private func editor(_ book: Api.BookDetail) -> some View {
        if editing {
            VStack(alignment: .leading, spacing: 14) {
                Field(label: "Title") { TextField("Title", text: $name).modifier(MunimField()) }
                Field(label: "Author") { TextField("Author", text: $author).modifier(MunimField()) }
                if book.covers.count > 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Cover").font(.sans(14.5, .semibold, relativeTo: .subheadline))
                        HStack(spacing: 12) {
                            ForEach(book.covers, id: \.cover) { each in
                                Button { change(.init(cover: .init(rawValue: each.cover.rawValue))) } label: {
                                    BookCover(title: book.title, author: book.author, src: each.src, width: 72)
                                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(each.src == book.cover ? theme.accent : .clear, lineWidth: 3))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(["file": "From the file", "found": "From Open Library"][each.cover.rawValue] ?? "Drawn by Munim")
                                .accessibilityAddTraits(each.src == book.cover ? .isSelected : [])
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button("Save details") {
                        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return wrong = "Type a title." }
                        editing = false
                        change(.init(title: name, author: author))
                    }
                    .buttonStyle(MunimButton())
                    Button("Cancel") { editing = false }.buttonStyle(MunimButton(quiet: true))
                }
            }
        } else {
            HStack(spacing: 8) {
                Button("Edit details") {
                    (name, author) = (book.title, book.author)
                    editing = true
                }
                .buttonStyle(MunimButton(quiet: true))
                Button(busy ? "Refreshing" : "Refresh details") { refresh() }.buttonStyle(MunimButton(quiet: true)).disabled(busy)
            }
        }
    }

    private func refresh() {
        busy = true
        wrong = nil
        Task {
            defer { busy = false }
            do {
                if let now = try await reader.bookDetails(id, again: true) { book = now }
                await reader.loadBooks()
            } catch {
                wrong = "Open Library could not be asked: \(reason(error)) What the file says was read again."
                let said = wrong
                await load()
                wrong = said
            }
        }
    }
}
