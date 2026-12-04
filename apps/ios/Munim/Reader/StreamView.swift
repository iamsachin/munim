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
            // The header is the app's own and stays put: the large title at the top left, the
            // source button and the filters, with the list moving beneath them (owner's requests,
            // 2026-12-04: nothing being looked at should scroll out of sight, and the title stays large).
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    // Laid out as the system lays out a large title, so the title sits where it
                    // does on the other tabs: a bar's height for the button, then the title.
                    HStack {
                        Spacer()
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
                    }
                    .frame(height: 44)
                    .padding(.horizontal, 16)
                    Text(source.flatMap { SourceTag.names[$0] } ?? "Stream")
                        .font(.sans(30, .semibold, relativeTo: .largeTitle))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                        .frame(height: 52)
                        .padding(.horizontal, 16)
                        .padding(.top, 9)
                        .padding(.bottom, 6)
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
                .padding(.bottom, 10)
                .background(theme.bg)
            }
            // The system's bar would put a second, small title over the app's own.
            .toolbarVisibility(.hidden, for: .navigationBar)
            .onChange(of: filter) { keptOpen = [] }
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
