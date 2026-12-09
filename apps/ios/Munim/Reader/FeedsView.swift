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
    /// Sites that could be followed (owner's request, approved 2026-12-10): the ones pages were
    /// saved from, and, once a topic is searched, the feeds about it in Feedly's directory.
    @State private var suggested: [Api.SuggestionOut] = []
    @State private var found: [Api.FoundSite]?
    @State private var topic = ""
    @State private var searched = ""
    @State private var searching = false
    @State private var topicRefused: String?
    /// The site being followed, and what each site's Follow came to when it could not be.
    @State private var following: String?
    @State private var noFeed: [String: String] = [:]
    @FocusState private var typingTopic: Bool
    /// The site whose reasons are open in a sheet.
    @State private var shown: Site?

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

            // Its words say what the owner gets, feeds to follow, and only then where from: as
            // "Search by topic" with no button it read as a search of where it asked (2026-12-10).
            Field(label: "Find feeds by topic", hint: "Lists feeds about it to follow, from Feedly’s directory of feeds.", wrong: topicRefused) {
                HStack(spacing: 8) {
                    TextField("A topic, like travel", text: $topic)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($typingTopic)
                        .onSubmit(search)
                        .modifier(MunimField(focused: typingTopic))
                        .accessibilityLabel("Find feeds by topic")
                    Button(searching ? "Finding…" : "Find feeds", action: search)
                        .buttonStyle(MunimButton())
                        .frame(width: 112)
                        .disabled(searching)
                }
            }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 20, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(theme.bg)

            if let found {
                Group {
                    Button("‹ Back to suggested") {
                        self.found = nil
                        topic = ""
                        topicRefused = nil
                    }
                    .font(.sans(15, .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                    SectionLabel("Feeds about “\(searched)”")
                    if found.isEmpty { Quiet("No feed was found for this topic.") }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(theme.bg)
                ForEach(found, id: \.feed) { feed in
                    // Followed by the feed's own address, which the directory gave.
                    let readers = "\(feed.followers.formatted()) \(feed.followers == 1 ? "reader follows" : "readers follow")"
                    siteRow(Site(name: feed.title, host: feed.host, follows: feed.feed, why: [feed.host, feed.followers > 0 ? "\(feed.followers.formatted()) \(feed.followers == 1 ? "reader" : "readers") on Feedly" : ""].filter { !$0.isEmpty }.joined(separator: " · "), reason: "Found by your search in Feedly’s directory of feeds, where \(readers) it.", about: feed.about, led: [], passable: false))
                }
            } else if !suggested.isEmpty {
                SectionLabel("Suggested").listRowSeparator(.hidden).listRowBackground(theme.bg)
                ForEach(suggested, id: \.host) { site in
                    // Followed by the site's own address: the server adds the feed its page names.
                    let saved = "\(site.pages.count) \(site.pages.count == 1 ? "page" : "pages") saved"
                    siteRow(Site(name: site.host, host: site.host, follows: "https://\(site.host)", why: saved, reason: "Suggested because of \(saved).", about: "", led: site.pages.map(\.title), passable: true))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("RSS feeds")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reader.loadFeeds()
            await loadSuggested()
        }
        .sheet(item: $shown) { site in
            SiteSheet(site: site, refused: noFeed[site.follows]) {
                shown = nil
                follow(site.name, at: site.follows)
            } pass: {
                shown = nil
                pass(site.name)
            }
            .presentationDetents([.medium, .large])
        }
        .task {
            await reader.loadFeeds()
            await loadSuggested()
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

    /// A site that could be followed: its name, why it is listed or why it could not be
    /// followed, Follow, and for a suggestion the way to have it never suggested again.
    private func siteRow(_ site: Site) -> some View {
        let name = site.name, follows = site.follows, passable = site.passable
        return HStack(spacing: 8) {
            // Its name leads to why it is listed and what led to it, as the web's pane says.
            Button { shown = site } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.sans(16, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                    if let reason = noFeed[follows] {
                        Text(reason).font(.sans(13, relativeTo: .footnote)).foregroundStyle(theme.a3).lineLimit(2)
                    } else {
                        Text(site.why).font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("Why it is listed")
            Button(following == follows ? "Following…" : "Follow") { follow(name, at: follows) }
                .font(.sans(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(theme.onAccent)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(theme.accent, in: .rect(cornerRadius: 8))
                .frame(minHeight: 44)
                .contentShape(.rect)
                .disabled(following != nil)
                .accessibilityLabel("Follow \(name)")
            if passable {
                Button { pass(name) } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.mute).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Not interested in \(name)")
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(theme.bg)
        .listRowSeparatorTint(Theme.rule)
        .contextMenu {
            Button("Follow feed", systemImage: "plus") { follow(name, at: follows) }
            if passable { Button("Not interested", systemImage: "xmark") { pass(name) } }
        }
    }

    private func loadSuggested() async {
        await reader.call { suggested = try await $0.readerApiListSuggestions().ok.body.json }
    }

    /// Asks Feedly's directory of feeds once, because the owner asked.
    private func search() {
        let asked = topic.split(separator: " ").joined(separator: " ")
        guard !searching else { return }
        guard !asked.isEmpty else {
            topicRefused = "Type a topic to find feeds for"
            return
        }
        searching = true
        topicRefused = nil
        Task {
            await reader.call(or: { topicRefused = $0 }) { api in
                found = try await api.readerApiSearchSuggestions(body: .json(.init(q: asked))).ok.body.json
                searched = asked
                typingTopic = false
            }
            searching = false
        }
    }

    /// Follows what an address leads to: a feed, or a site, of which the server adds the feed
    /// its page names, if it names one.
    private func follow(_ name: String, at address: String) {
        guard following == nil else { return }
        following = address
        Task {
            do {
                try await reader.addFeed(address)
                noFeed[address] = nil
                found?.removeAll { $0.feed == address }
                reader.say("Following \(name).")
                await loadSuggested()
            } catch {
                noFeed[address] = reason(error)
            }
            following = nil
        }
    }

    /// Never suggested again, unless taken back within ten seconds.
    private func pass(_ host: String, _ passed: Bool = true) {
        Task {
            await reader.call { api in
                suggested = try await api.readerApiPassSuggestion(body: .json(.init(host: host, passed: passed))).ok.body.json
                if passed { reader.say("\(host) will not be suggested again.") { pass(host, false) } }
            }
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

/// A site that could be followed, as its row and its sheet say it.
struct Site: Identifiable {
    let name: String
    let host: String
    /// What the add-a-feed call is given: the site's own address, or a found feed's.
    let follows: String
    /// Why it is listed: a few words for its row, and a sentence for its sheet.
    let why: String
    let reason: String
    /// What a found feed says of itself. Often nothing.
    let about: String
    /// The pages saved from it, which led to its being suggested.
    let led: [String]
    /// A suggestion can be passed over for good; an answer to one search cannot.
    let passable: Bool
    var id: String { follows }
}

/// Why a site is listed and what led to it, with the two things to do about it: the iPhone's
/// form of the pane the web shows a chosen site in (owner's request, 2026-12-10).
private struct SiteSheet: View {
    @Environment(\.theme) private var theme
    let site: Site
    /// Why it could not be followed, if that was tried.
    let refused: String?
    let follow: () -> Void
    let pass: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(site.name).font(.sans(20, .semibold)).foregroundStyle(theme.ink)
                    if site.name != site.host { Text(site.host).font(.meta(13)).foregroundStyle(theme.mute) }
                }
                Text("\(site.reason) Munim has not asked this site for anything yet.").font(.sans(15)).foregroundStyle(theme.mute)
                if !site.about.isEmpty { Text(site.about).font(.sans(16)).foregroundStyle(theme.ink) }
                if let refused { Text(refused).font(.sans(14)).foregroundStyle(theme.a3) }
                HStack(spacing: 8) {
                    Button("Follow feed", action: follow).buttonStyle(MunimButton())
                    if site.passable { Button("Not interested", action: pass).buttonStyle(MunimButton(quiet: true)) }
                }
                if !site.led.isEmpty {
                    SectionLabel("What led here")
                    ForEach(Array(site.led.enumerated()), id: \.offset) { _, title in
                        Text(title).font(.sans(16)).foregroundStyle(theme.ink)
                        Rectangle().fill(theme.line).frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.bg)
    }
}
