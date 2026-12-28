import SwiftUI

/// The feeds the owner follows: adding one, reading one, and removing one.
struct FeedsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var address = ""
    @State private var busy = false
    @State private var refused: String?
    @State private var removing: Api.FeedOut?
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Field(label: "Feed or site address", hint: "A site's own address works too: Munim adds the feed the site names.", wrong: refused) {
                HStack(spacing: 8) {
                    TextField("example.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($typing)
                        .onSubmit(add)
                        .modifier(MunimField(focused: typing))
                        .accessibilityLabel("Feed or site address")
                    Button(busy ? "Adding…" : "Add feed", action: add)
                        .buttonStyle(MunimButton())
                        .frame(width: 112)
                        .disabled(busy)
                }
            }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .listRowBackground(theme.bg)

            if let feeds = reader.feeds {
                if feeds.isEmpty {
                    Quiet(Empty.feeds).listRowSeparator(.hidden).listRowBackground(theme.bg)
                }
                ForEach(feeds) { feed in
                    row(feed)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowSeparator(.hidden).listRowBackground(theme.bg)
            }

            PlaceLink(place: .sites) {
                HStack(spacing: 8) {
                    Text("Find feeds in Discover").font(.sans(15, .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(theme.accent)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .listRowSeparator(.hidden)
            .listRowBackground(theme.bg)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("RSS feeds")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reader.loadFeeds()
        }
        .task {
            await reader.loadFeeds()
        }
        // Removing a feed deletes articles, so it says which before it is done.
        .confirmationDialog("Remove \(removing?.title ?? "this feed")?", isPresented: asking, titleVisibility: .visible, presenting: removing) { feed in
            Button("Remove feed", role: .destructive) { Task { await reader.removeFeed(feed.id) } }
        } message: { feed in
            Text(removalOf(articles: feed.articles, kept: feed.kept))
        }
    }

    private var asking: Binding<Bool> {
        Binding { removing != nil } set: { if !$0 { removing = nil } }
    }

    private func row(_ feed: Api.FeedOut) -> some View {
        NavigationLink(value: Place.feed(id: feed.id, title: feed.title)) {
            HStack(spacing: 12) {
                SourceTag(source: "RSS", icon: "/api/feeds/\(feed.id)/icon", size: 20).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(feed.title).font(.sans(16, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                    if feed.problem.isEmpty {
                        Text([URL(string: feed.url)?.host() ?? feed.url, "\(feed.articles) \(feed.articles == 1 ? "article" : "articles")", feed.fetchedAt.map { "checked \(age(of: $0)) ago" } ?? "not fetched yet"].joined(separator: " · "))
                            .font(.meta(12))
                            .foregroundStyle(theme.mute)
                            .lineLimit(1)
                    } else {
                        Text("Could not refresh this feed. \(feed.problem)").font(.sans(13, relativeTo: .footnote)).foregroundStyle(theme.a3).lineLimit(2)
                    }
                }
            }
            .frame(minHeight: 44)
        }
        .listRowBackground(theme.bg)
        .listRowSeparatorTint(Theme.rule)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "trash") { removing = feed }.tint(theme.a3)
        }
        .contextMenu {
            Button("Remove feed", systemImage: "trash", role: .destructive) { removing = feed }
        }
    }

    private func add() {
        guard !busy else { return }
        // The button is always live: pressed with nothing typed, it says what is missing.
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else {
            refused = "Type a feed's or a site's address"
            return
        }
        busy = true
        refused = nil
        Task {
            do {
                try await reader.addFeed(address)
                address = ""
                typing = false
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}
