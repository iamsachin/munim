import SwiftUI

/// What the owner has kept and what they follow: the second tab.
struct LibraryView: View {
    /// The Library's lists. Each is one touch from the tab, and one from any other (owner's
    /// request, 2026-12-06: as a menu of rows, everything was two or three touches away).
    enum Shelf: String, CaseIterable {
        case begun = "Continue", later = "Read later", feeds = "Feeds", saved = "Saved", newsletters = "Newsletters", highlights = "Highlights", tags = "Tags", watches = "Watches", digest = "Digest"
    }

    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var path = NavigationPath()
    /// The list last looked at, on this iPhone: the Library opens on it again.
    @AppStorage("munim.library") private var shown = Shelf.later

    var body: some View {
        let open: (Opened) -> Void = { path.append($0) }
        NavigationStack(path: $path) {
            Group {
                switch shown {
                case .begun: GoingView(open: open)
                case .later: ShelfView(later: true, open: open)
                case .saved: ShelfView(later: false, open: open)
                case .newsletters: ItemList(query: Reader.Query(source: "NL"), empty: Empty.newsletters, open: open, marking: true, unreadChip: true) { EmptyView() }
                case .highlights: HighlightsView(open: open) { path.append($0) }
                case .tags: TagsView { path.append($0) }
                case .watches: WatchesView(open: open)
                case .feeds: FeedsView()
                case .digest: DigestView(open: open)
                }
            }
            // Each list begins afresh: Read later and Saved are the same screen otherwise.
            .id(shown)
            .screenHeader("Library") {
                EmptyView()
            } below: {
                ScrollViewReader { row in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Shelf.allCases.filter(offered), id: \.self) { shelf in
                                Chip(title: [shelf.rawValue, count(shelf).map(String.init)].compactMap { $0 }.joined(separator: " "), on: shown == shelf) { shown = shelf }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .scrollIndicators(.hidden)
                    // The one it opens on may be past the edge.
                    .task { row.scrollTo(shown, anchor: .center) }
                }
            }
            .task {
                async let counts: Void = reader.loadCounts()
                async let feeds: Void = reader.loadFeeds()
                async let tags: Void = reader.loadTags()
                _ = await (counts, feeds, tags)
            }
            .readerPlaces($path)
        }
    }

    /// Newsletters have a chip once an email has arrived: an install that collects none has
    /// nothing to list (owner's request, 2026-12-09, when they could be found only in the
    /// Stream's menu of sources).
    private func offered(_ shelf: Shelf) -> Bool {
        shelf != .newsletters || shown == .newsletters || (count(.newsletters) ?? 0) > 0
    }

    /// How many a list holds, said on its chip. The digest is one thing, and has no count.
    private func count(_ shelf: Shelf) -> Int? {
        switch shelf {
        case .begun: reader.counts?.begun
        case .later: reader.counts?.later
        case .saved: reader.counts?.saved
        case .newsletters: reader.counts?.sources.additionalProperties["NL"]
        case .highlights: reader.counts.map { $0.highlights + ($0.bookHighlights ?? 0) }
        case .tags: reader.tags?.count
        case .watches: reader.counts?.watches
        case .feeds: reader.feeds?.count
        case .digest: nil
        }
    }
}

/// Read later, with the field that saves a page by its address, or Saved.
struct ShelfView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let later: Bool
    let open: (Opened) -> Void

    @State private var address = ""
    @State private var busy = false
    @State private var refused: String?
    @FocusState private var typing: Bool

    var body: some View {
        ItemList(
            query: Reader.Query(show: later ? .later : .saved),
            empty: later ? "Nothing to read later." : "Nothing saved yet.",
            open: open,
            // Several can be marked read here too; "all" is what the list holds.
            marking: true,
            unreadChip: later
        ) {
            if later, let length {
                Text(length).font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            if later {
                Field(label: "Page address", hint: "Munim fetches that one page and keeps its article. It never follows a link from it or goes round a paywall.", wrong: refused) {
                    HStack(spacing: 8) {
                        TextField("example.com/an-article", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing)
                            .onSubmit(save)
                            .modifier(MunimField(focused: typing))
                            .accessibilityLabel("Page address")
                        Button(busy ? "Saving…" : "Save page", action: save)
                            .buttonStyle(MunimButton())
                            .frame(width: 118)
                            .disabled(busy)
                    }
                }
            } else {
                Text("A saved item is kept whole on your server: its text, every reply and its pictures, as the source gave them.")
                    .font(.sans(13.5, relativeTo: .footnote))
                    .foregroundStyle(theme.mute)
            }
        }
        .navigationTitle(later ? "Read later" : "Saved")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// How much there is to read in all.
    private var length: String? {
        reader.lists[Reader.Query(show: .later)].flatMap { $0.isEmpty ? nil : readingTotal($0.map { Piece($0).onAir ? 0 : Piece($0).takes }) }
    }

    private func save() {
        guard !busy else { return }
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else {
            refused = "Type the address of the page to save"
            return
        }
        busy = true
        refused = nil
        Task {
            do {
                try await reader.savePage(address)
                address = ""
                typing = false
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}
