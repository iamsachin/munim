import SwiftUI

/// Everything followed, newest first: the first tab.
struct StreamView: View {
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            StreamList { path.append($0) }.readerPlaces($path)
        }
    }
}

/// The Stream's list, under its header and filters.
struct StreamList: View {
    enum Filter: String, CaseIterable {
        case all = "All", unread = "Unread", saved = "Saved", video = "Video"
    }

    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    let open: (Opened) -> Void
    /// What is unread, until another is chosen (owner's request, 2026-12-26).
    @State private var filter = Filter.unread
    @State private var source: String?
    /// Items opened while Unread is on. They stay listed until the filter changes, or opening
    /// one would take it from under the owner's eyes.
    @State private var keptOpen: Set<Int> = []

    var body: some View {
        ItemList(
            query: Reader.Query(show: filter == .saved ? .saved : .all, source: source),
            keep: { item in
                (filter != .video || item.media == .video) && (filter != .unread || item.unread || keptOpen.contains(item.id))
            },
            empty: "Nothing here yet.",
            open: { opened in
                // Any of them may be opened from here, by going on from one to the next.
                if filter == .unread { keptOpen.formUnion(opened.among) }
                open(opened)
            },
            marking: true,
            narrowed: filter == .video
        ) {
            EmptyView()
        }
        .screenHeader(source.flatMap { SourceTag.names[$0] } ?? "Stream") {
            // An iPad has the field for it in the sidebar.
            if pad == nil {
                NavigationLink(value: Place.search) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder(theme.line))
                }
                .accessibilityLabel("Search")
            }
            Menu {
                Picker("Source", selection: $source) {
                    Text("Every source").tag(String?.none)
                    ForEach(["X", "HN", "YT", "RSS", "WEB", "NL"], id: \.self) { code in
                        Text(SourceTag.names[code] ?? code).tag(String?.some(code))
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(source == nil ? theme.ink : theme.onAccent)
                    .frame(width: 44, height: 44)
                    .background(source == nil ? .clear : theme.accent, in: .circle)
                    .overlay(Circle().strokeBorder(source == nil ? theme.line : theme.accent))
            }
            .accessibilityLabel("Source")
        } below: {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases, id: \.self) { each in
                        Chip(title: each.rawValue, on: filter == each) { filter = each }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: filter) { keptOpen = [] }
    }
}

/// Search across everything in the Stream: titles, text and replies. Reached from the Stream's
/// header: an iPhone has room for five tabs, and they are Today, Stream, Library, Ask and Settings.
struct SearchView: View {
    let open: (Opened) -> Void
    @State private var search = ""
    @FocusState private var typing: Bool

    var body: some View {
        Found(typed: search, open: open)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Titles, text and replies")
            .searchFocused($typing)
            // Not on the way back from what was found, or it would cover the rest.
            .onAppear { if search.isEmpty { typing = true } }
    }
}

/// What has the words typed.
struct Found: View {
    @Environment(\.theme) private var theme
    let typed: String
    let open: (Opened) -> Void
    /// What was typed, once the typing has paused: that is what the server is asked.
    @State private var settled = ""

    var body: some View {
        Group {
            if settled.isEmpty {
                ContentUnavailableView("Search your reading", systemImage: "magnifyingglass", description: Text("Titles, text and replies of everything in the Stream."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.bg)
            } else {
                ItemList(query: Reader.Query(search: settled), empty: "Nothing matches \u{201C}\(settled)\u{201D}.", open: open) {
                    EmptyView()
                }
            }
        }
        .task(id: typed) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { settled = typed.trimmingCharacters(in: .whitespaces) }
        }
    }
}
