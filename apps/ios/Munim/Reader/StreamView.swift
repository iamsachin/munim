import SwiftUI

/// Everything followed, newest first: the first tab.
struct StreamView: View {
    enum Filter: String, CaseIterable {
        case all = "All", unread = "Unread", saved = "Saved", video = "Video"
    }

    @Environment(\.theme) private var theme
    @State private var filter = Filter.all
    @State private var source: String?
    /// Items opened while Unread is on. They stay listed until the filter changes, or opening
    /// one would take it from under the owner's eyes.
    @State private var keptOpen: Set<Int> = []
    @State private var path: [Int] = []

    var body: some View {
        NavigationStack(path: $path) {
            ItemList(
                query: Reader.Query(show: filter == .saved ? .saved : .all, source: source),
                keep: { item in
                    (filter != .video || item.media == .video) && (filter != .unread || item.unread || keptOpen.contains(item.id))
                },
                empty: "Nothing here yet.",
                open: { item in
                    if filter == .unread { keptOpen.insert(item.id) }
                    path.append(item.id)
                }
            ) {
                EmptyView()
            }
            // The filters stay put under the title while the list moves beneath them (owner's
            // request, 2026-12-04): what is being looked at should not scroll out of sight.
            .safeAreaInset(edge: .top, spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Filter.allCases, id: \.self) { each in
                            Chip(title: each.rawValue, on: filter == each) { filter = each }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
                .background(theme.bg)
            }
            .navigationTitle(source.flatMap { SourceCode.names[$0] } ?? "Stream")
            // At one size, in the bar: a large title would scroll away with the list.
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: filter) { keptOpen = [] }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Source", selection: $source) {
                            Text("Every source").tag(String?.none)
                            ForEach(["X", "HN", "YT", "RSS", "WEB", "NL"], id: \.self) { code in
                                Text(SourceCode.names[code] ?? code).tag(String?.some(code))
                            }
                        }
                    } label: {
                        Label("Source", systemImage: source == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            }
            .navigationDestination(for: Int.self) { ItemView(id: $0) }
        }
    }
}

/// Search across everything in the Stream: titles, text and replies.
struct SearchView: View {
    @Environment(\.theme) private var theme
    @State private var search = ""
    /// What was typed, once the typing has paused: that is what the server is asked.
    @State private var settled = ""
    @State private var path: [Int] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if settled.isEmpty {
                    ContentUnavailableView("Search your reading", systemImage: "magnifyingglass", description: Text("Titles, text and replies of everything in the Stream."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bg)
                } else {
                    ItemList(query: Reader.Query(search: settled), empty: "Nothing matches \u{201C}\(settled)\u{201D}.", open: { path.append($0.id) }) {
                        EmptyView()
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $search, prompt: "Titles, text and replies")
            .task(id: search) {
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { settled = search.trimmingCharacters(in: .whitespaces) }
            }
            .navigationDestination(for: Int.self) { ItemView(id: $0) }
        }
    }
}
