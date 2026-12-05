import SwiftUI

/// What the owner has kept and what they follow: the second tab.
struct LibraryView: View {
    /// The Library's lists. Each is one touch from the tab, and one from any other (owner's
    /// request, 2026-12-06: as a menu of rows, everything was two or three touches away).
    enum Shelf: String, CaseIterable {
        case later = "Later", saved = "Saved", highlights = "Highlights", watches = "Watches", feeds = "Feeds", digest = "Digest"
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
                case .later: ShelfView(later: true) { open(Opened(id: $0.id)) }
                case .saved: ShelfView(later: false) { open(Opened(id: $0.id)) }
                case .highlights: HighlightsView(open: open) { path.append($0) }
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
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Shelf.allCases, id: \.self) { shelf in
                            Chip(title: [shelf.rawValue, count(shelf).map(String.init)].compactMap { $0 }.joined(separator: " "), on: shown == shelf) { shown = shelf }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            .task {
                async let counts: Void = reader.loadCounts()
                async let feeds: Void = reader.loadFeeds()
                _ = await (counts, feeds)
            }
            .readerPlaces($path)
        }
    }

    /// How many a list holds, said on its chip. The digest is one thing, and has no count.
    private func count(_ shelf: Shelf) -> Int? {
        switch shelf {
        case .later: reader.counts?.later
        case .saved: reader.counts?.saved
        case .highlights: reader.counts?.highlights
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
    let open: (Api.ItemOut) -> Void

    @State private var address = ""
    @State private var busy = false
    @State private var refused: String?
    @FocusState private var typing: Bool

    var body: some View {
        ItemList(
            query: Reader.Query(show: later ? .later : .saved),
            empty: later ? "Nothing to read later." : "Nothing saved yet.",
            open: open
        ) {
            if later {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Page address")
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
                            .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let refused {
                        StatusLine(text: refused, bad: true)
                    } else {
                        Text("Munim fetches that one page and keeps its article. It never follows a link from it or goes round a paywall.")
                            .font(.sans(13.5, relativeTo: .footnote))
                            .foregroundStyle(theme.mute)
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

    private func save() {
        guard !busy, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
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
