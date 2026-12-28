import SwiftUI

/// Where what Munim reads comes from: each source, how it stands, and what can be changed here.
struct ConnectionsView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var hackerNews: Api.ConnectionOut?
    @State private var youtube: Api.YouTubeOut?
    @State private var x: Api.XOut?
    @State private var newsletters: Api.NewslettersOut?
    @State private var bookMail: Api.BookMailOut?
    @State private var feeds: Int?
    @State private var token = ""
    @State private var refused: String?
    @State private var asking: Asking?

    private enum Asking: String, Identifiable {
        case youtube, x
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                hackerNewsRow
                youtubeRow
                NavigationLink(value: Place.feeds) {
                    row("RSS", code: "RSS", facts: feeds.map { "\($0) \($0 == 1 ? "feed" : "feeds")" } ?? "", status: nil)
                }
                NavigationLink {
                    NewslettersView()
                } label: {
                    row(
                        "Newsletters", code: "NL",
                        facts: newsletters.map { $0.setUp ? $0.address : "Not set up" } ?? "",
                        status: newsletters.map { !$0.setUp ? nil : $0.problem.isEmpty ? "Connected" : "Not syncing" } ?? nil,
                        bad: newsletters?.problem.isEmpty == false
                    )
                }
                NavigationLink {
                    BookMailView()
                } label: {
                    row(
                        "Books by mail", code: "BOOK",
                        facts: bookMail.map { $0.address.isEmpty ? "Not set up" : $0.address } ?? "",
                        status: bookMail.map { $0.address.isEmpty ? nil : $0.problem.isEmpty ? "Connected" : "Last book failed" } ?? nil,
                        bad: bookMail?.problem.isEmpty == false
                    )
                }
                xRow
            } header: {
                SectionLabel("Sources")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let refused { StatusLine(text: refused, bad: true) }
                    Text("Sign-ins to sources are sealed on the server and never sent to this app. Each source is read through its own official API.")
                }
            }
            .listRowBackground(theme.panel)
            .listRowSeparatorTint(Theme.rule)

            // Modules that are planned and not designed yet: said, and nothing to press.
            Section {
                ForEach(["Calendar", "Mail", "Budget"], id: \.self) { name in
                    LabeledContent(name, value: "not designed yet").foregroundStyle(theme.mute)
                }
            } header: {
                SectionLabel("Later modules")
            }
            .listRowBackground(theme.panel)
            .listRowSeparatorTint(Theme.rule)
        }
        .font(.sans(16))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(asking == .youtube ? "Disconnect YouTube?" : "Disconnect X?", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, titleVisibility: .visible, presenting: asking) { which in
            Button("Disconnect", role: .destructive) {
                change {
                    if which == .youtube {
                        youtube = try await $0.readerApiDisconnectYoutube().ok.body.json
                    } else {
                        x = try await $0.readerApiForgetXToken().ok.body.json
                    }
                }
            }
        } message: { which in
            Text(which == .youtube ? "Munim stops reading your subscriptions. What it already has stays." : "Munim stops looking on X. Watches stay, and are matched in everything else.")
        }
    }

    private func load() async {
        _ = try? await session.attempt { api in
            async let hn = api.readerApiHackerNews().ok.body.json
            async let yt = api.readerApiYoutubeState().ok.body.json
            async let x = api.readerApiXState().ok.body.json
            async let nl = api.readerApiNewslettersState().ok.body.json
            async let books = api.readerBookApiBookMail().ok.body.json
            async let feeds = api.readerApiListFeeds().ok.body.json
            (hackerNews, youtube, self.x, newsletters, bookMail, self.feeds) = try await (hn, yt, x, nl, books, feeds.count)
        }
    }

    private func change(_ work: @escaping (Client) async throws -> Void) {
        Task {
            do {
                _ = try await session.attempt(work)
                refused = nil
            } catch {
                refused = reason(error)
            }
        }
    }

    private func row(_ name: String, code: String, facts: String, status: String?, bad: Bool = false) -> some View {
        HStack(spacing: 12) {
            Group {
                if code == "BOOK" {
                    Image(systemName: "book").font(.system(size: 17)).foregroundStyle(theme.a2).accessibilityHidden(true)
                } else {
                    SourceTag(source: code, icon: ["HN", "YT"].contains(code) ? "/api/sources/\(code)/icon" : nil, size: 20)
                }
            }
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.sans(16, .semibold)).foregroundStyle(theme.ink)
                if !facts.isEmpty { Text(facts).font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1) }
                if let status {
                    HStack(spacing: 6) {
                        Circle().fill(bad ? theme.a3 : theme.ok).frame(width: 7, height: 7)
                        Text(status).font(.sans(13, relativeTo: .footnote)).foregroundStyle(bad ? theme.a3 : theme.mute)
                    }
                }
            }
        }
        .frame(minHeight: 44)
    }

    /// Followed as a whole, and off until switched on: switching it on queues its first fetch on the server.
    private var hackerNewsRow: some View {
        Toggle(isOn: Binding { hackerNews?.enabled ?? false } set: { on in
            change { hackerNews = try await $0.readerApiSetHackerNews(body: .json(.init(enabled: on))).ok.body.json }
        }) {
            row(
                "Hacker News", code: "HN",
                facts: "Front page" + (hackerNews.flatMap { $0.enabled ? $0.syncedAt : nil }.map { " · fetched \(age(of: $0)) ago" } ?? ""),
                status: hackerNews.map { !$0.enabled ? "Disconnected" : $0.problem.isEmpty ? "Connected" : "Not syncing: \($0.problem)" },
                bad: hackerNews.map { !$0.enabled || !$0.problem.isEmpty } ?? false
            )
        }
        .tint(theme.accent)
        .disabled(hackerNews == nil)
        .accessibilityLabel("Hacker News")
    }

    /// YouTube is the owner's own subscriptions, by signing in to Google, which a browser does.
    @ViewBuilder private var youtubeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(
                "YouTube", code: "YT",
                facts: youtube.map { $0.connected ? $0.account : $0.configured ? "Ready to connect" : "Not set up" } ?? "",
                status: youtube.map { !$0.connected ? "Disconnected" : $0.problem.isEmpty ? "Connected" : "Not syncing: \($0.problem)" },
                bad: youtube.map { !$0.connected || !$0.problem.isEmpty } ?? false
            )
            if youtube?.connected == true {
                Button("Disconnect YouTube") { asking = .youtube }.font(.sans(15, .semibold)).tint(theme.a3).buttonStyle(.borderless)
            } else if let server = session.server {
                Text("Signing in to Google is done in a browser, at your Munim's address.").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
                Link("Open Connections in a browser", destination: server.appending(path: "connections")).font(.sans(15, .semibold))
            }
        }
    }

    /// X is read only for watches, with a token from the owner's own developer app.
    @ViewBuilder private var xRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(
                "X", code: "X",
                facts: (x.map { $0.connected ? "Token ending \($0.tail)" : "Not set up" } ?? "") + " · watches only",
                status: x.map { !$0.connected ? nil : $0.problem.isEmpty ? "Connected" : $0.problem } ?? nil,
                bad: x?.problem.isEmpty == false
            )
            if x?.connected == true {
                Button("Disconnect X") { asking = .x }.font(.sans(15, .semibold)).tint(theme.a3).buttonStyle(.borderless)
            } else {
                Text("Munim reads X only for watches. A keyword or a person you switch on for X is searched there once a day, and at most 10 posts come back. X charges your developer account for each post it returns.")
                    .font(.sans(13.5, relativeTo: .footnote))
                    .foregroundStyle(theme.mute)
                Field(label: "Bearer Token", hint: "From your app in X's developer console") {
                  HStack(spacing: 8) {
                    SecureField("", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .modifier(MunimField())
                        .accessibilityLabel("Bearer Token of your X app")
                    Button("Save token") {
                        let pasted = token.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pasted.isEmpty else {
                            refused = "Paste the Bearer Token"
                            return
                        }
                        token = ""
                        change { x = try await $0.readerApiSetXToken(body: .json(.init(token: pasted))).ok.body.json }
                    }
                    .buttonStyle(MunimButton())
                    .frame(width: 118)
                  }
                }
            }
        }
    }
}

/// How newsletters arrive, and who they come from. The key and the address are set where Munim
/// is installed, so there is nothing to type here.
struct NewslettersView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var state: Api.NewslettersOut?
    @State private var refused: String?
    @State private var leaving: Api.SenderOut?

    var body: some View {
        List {
            if let state {
                Section {
                    if !state.setUp {
                        Text("Munim can read newsletters sent to an address of yours. The mail is received by Resend and collected from there every fifteen minutes. It is set up where Munim is installed: set MUNIM_RESEND_KEY and MUNIM_NEWSLETTER_ADDRESS, then start Munim again. The README has the steps.")
                            .foregroundStyle(theme.mute)
                    } else {
                        if !state.problem.isEmpty { StatusLine(text: state.problem, bad: true) }
                        Text("Subscribe to newsletters with this address. Each email that arrives at it becomes an item under Newsletters. A blocked sender's later mail is not kept.")
                            .foregroundStyle(theme.mute)
                        HStack {
                            Text(state.address).font(.meta(15)).textSelection(.enabled).lineLimit(1)
                            Spacer()
                            Button("Copy") { UIPasteboard.general.string = state.address }.buttonStyle(.borderless).font(.sans(15, .semibold))
                        }
                        if let refused { StatusLine(text: refused, bad: true) }
                    }
                } header: {
                    SectionLabel("Your newsletter address")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

                if state.setUp {
                    Section {
                        if state.senders.isEmpty { Text("No newsletters have arrived yet.").foregroundStyle(theme.mute) }
                        ForEach(state.senders, id: \.id) { sender in
                            row(sender)
                        }
                    } header: {
                        SectionLabel("Senders")
                    }
                    .listRowBackground(theme.panel)
                    .listRowSeparatorTint(Theme.rule)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowBackground(theme.bg)
            }
        }
        .font(.sans(15.5))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Newsletters")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        // Unsubscribing writes to the sender, which cannot be taken back from here.
        .confirmationDialog("Unsubscribe from \(leaving?.name ?? "this sender")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible, presenting: leaving) { sender in
            Button("Unsubscribe", role: .destructive) {
                change { state = try await $0.readerApiUnsubscribeSender(path: .init(senderId: sender.id)).ok.body.json }
            }
        } message: { _ in
            Text("Munim tells the sender to stop, in the standard one-tap way, and blocks its later mail. What has arrived stays.")
        }
    }

    private func load() async {
        _ = try? await session.attempt { state = try await $0.readerApiNewslettersState().ok.body.json }
    }

    private func change(_ work: @escaping (Client) async throws -> Void) {
        Task {
            do {
                _ = try await session.attempt(work)
                refused = nil
            } catch {
                refused = reason(error)
            }
        }
    }

    private func row(_ sender: Api.SenderOut) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(sender.name.isEmpty ? sender.address : sender.name).font(.sans(16, .semibold)).foregroundStyle(sender.blocked ? theme.mute : theme.ink)
            Text([sender.address, "\(sender.emails) \(sender.emails == 1 ? "email" : "emails")", sender.lastAt.map { "\(age(of: $0)) ago" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.meta(12))
                .foregroundStyle(theme.mute)
                .lineLimit(1)
            HStack(spacing: 18) {
                Button(sender.blocked ? "Unblock" : "Block") {
                    change { state = try await $0.readerApiBlockSender(path: .init(senderId: sender.id), body: .json(.init(blocked: !sender.blocked))).ok.body.json }
                }
                .tint(sender.blocked ? theme.accent : theme.a3)
                // Offered only where the sender supports the standard one-tap kind and its mail proved who sent it.
                if sender.unsubscribedAt != nil {
                    Text("Unsubscribed").foregroundStyle(theme.mute)
                } else if sender.canUnsubscribe {
                    Button("Unsubscribe") { leaving = sender }.tint(theme.ink)
                }
            }
            .font(.sans(15, .semibold))
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }
}
