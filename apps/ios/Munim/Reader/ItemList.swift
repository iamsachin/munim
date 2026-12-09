import SwiftUI

/// A list of items, as the Stream draws it: the source's code, the title, one mono line of facts.
/// Read later and Saved are the same list of other items.
struct ItemList<Header: View>: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let query: Reader.Query
    /// Narrows what the server sent, for the filters it has no notion of.
    var keep: (Api.ItemOut) -> Bool = { _ in true }
    /// What to say when there is nothing to list.
    let empty: String
    let open: (Api.ItemOut) -> Void
    @ViewBuilder var header: Header
    /// How many have been asked for, and the list as it was before more were.
    @State private var limit = Reader.page
    @State private var before: Reader.Query?

    var body: some View {
        List {
            header
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(theme.bg)
            // While older ones are on their way, the list it had stays on screen.
            if let all = reader.lists[asked] ?? before.flatMap({ reader.lists[$0] }) {
                let rows = all.filter(keep)
                if rows.isEmpty {
                    quiet(Text(empty))
                } else {
                    ForEach(rows) { item in
                        row(item)
                    }
                    // The server gave as many as were asked for, so there may be older ones:
                    // the list says where it stops, and one touch brings them.
                    if all.count >= asked.limit {
                        HStack {
                            Text("Showing the newest \(asked.limit)").font(.meta(12)).foregroundStyle(theme.mute)
                            Spacer()
                            Button("Show older") {
                                before = asked
                                limit += Reader.page
                            }
                            .font(.sans(15, .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(minHeight: 44)
                            .buttonStyle(.plain)
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.bg)
                    }
                }
            } else if let problem = reader.problems[asked] {
                Problem(reason: problem) { await reader.load(asked) }.listRowSeparator(.hidden).listRowBackground(theme.bg)
            } else {
                quiet(ProgressView())
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .refreshable { await reader.load(asked) }
        .task(id: asked) {
            await reader.load(asked)
            // Asked again once a minute while this list is on screen, as the web app does.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await reader.load(asked) }
            }
        }
        .onChange(of: query) { limit = query.limit }
    }

    /// The list as it is asked for now: the one given, with as many as have been asked for.
    private var asked: Reader.Query {
        var asked = query
        asked.limit = max(limit, query.limit)
        return asked
    }

    private func quiet(_ view: some View) -> some View {
        view
            .font(.sans(15))
            .foregroundStyle(theme.mute)
            .frame(maxWidth: .infinity, minHeight: 120)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.bg)
    }

    private func row(_ item: Api.ItemOut) -> some View {
        Button {
            open(item)
        } label: {
            ItemRow(item: item)
        }
        // Room at the left for the dot of an unread row, 8 pt clear of the icon.
        .listRowInsets(EdgeInsets(top: theme.rowPadding, leading: 22, bottom: theme.rowPadding, trailing: 16))
        // The rule under a row is drawn here: the list's own keeps the colour of the theme it was
        // first drawn in when the owner switches between dark and light.
        .listRowSeparator(.hidden)
        .listRowBackground(theme.bg.overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).padding(.horizontal, 16) })
        .swipeActions(edge: .trailing) {
            save(item).tint(theme.accent)
            later(item).tint(theme.a2)
        }
        .swipeActions(edge: .leading) {
            read(item).tint(theme.dim)
        }
        // A swipe is not seen until it is known: a long press offers the same (owner's request, 2026-12-06).
        .contextMenu {
            save(item)
            later(item)
            read(item)
        }
    }

    private func save(_ item: Api.ItemOut) -> some View {
        Button(item.savedAt == nil ? "Save" : "Unsave", systemImage: "bookmark") {
            Task { await reader.change(item.id, saved: item.savedAt == nil) }
        }
    }

    private func later(_ item: Api.ItemOut) -> some View {
        Button(item.laterAt == nil ? "Read later" : "Remove from Read later", systemImage: "clock") {
            Task { await reader.change(item.id, later: item.laterAt == nil) }
        }
    }

    private func read(_ item: Api.ItemOut) -> some View {
        Button(item.unread ? "Read" : "Unread", systemImage: item.unread ? "envelope.open" : "envelope.badge") {
            Task { await reader.change(item.id, read: item.unread) }
        }
    }
}

struct ItemRow: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let item: Api.ItemOut

    var body: some View {
        // The source's icon is large and in the middle of the row's height (owner's request,
        // 2026-12-06); the rest is set on the title's first line.
        HStack(alignment: .center, spacing: 10) {
            SourceTag(source: item.source.rawValue, icon: item.icon, size: 28).frame(width: 32, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                // What is read steps back, and what is not has a dot in the margin (owner's
                // request, 2026-12-06: weight alone took reading each row to tell apart).
                Text(item.title)
                    .font(.sans(16, item.unread ? .semibold : .regular))
                    .foregroundStyle(item.unread ? theme.ink : theme.mute)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let match = item.match {
                    // In a search: the words round the match, when the title has none.
                    let text = match.text as NSString
                    let start = min(match.start, text.length), end = min(max(match.end, start), text.length)
                    let hit = Text(text.substring(with: NSRange(location: start, length: end - start))).foregroundStyle(theme.ink).fontWeight(.semibold)
                    Text("\(match.reply ? "In a reply: " : "")\(text.substring(to: start))\(hit)\(text.substring(from: end))")
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                else if !item.opening.isEmpty {
                    // How an email, an article or a saved page begins (owner's request,
                    // 2026-12-09): a title alone did not say whether to open it.
                    Text(item.opening)
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    if begun {
                        // A long item that was begun: how much of it is read, as a short bar.
                        Capsule().fill(theme.line).frame(width: 40, height: 3)
                            .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: 40 * item.progress, height: 3) }
                            .accessibilityHidden(true)
                    }
                    Text(facts).font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let thumb = item.thumb, let server = session.server {
                // The still of a video or a picture post, asked of the owner's Munim like any picture.
                AsyncImage(url: URL(string: thumb, relativeTo: server)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        theme.card
                    }
                }
                .frame(width: 96, height: 54)
                .clipShape(.rect(cornerRadius: 5))
                .alignmentGuide(.firstTextBaseline) { $0[.top] + 14 }
                .accessibilityHidden(true)
            }
            if item.savedAt != nil {
                Image(systemName: "bookmark.fill").font(.system(size: 11)).foregroundStyle(theme.accent).accessibilityLabel("Saved")
            }
            }
        }
        // Beside the icon, so in the middle of the row's height as it is.
        .overlay(alignment: .leading) {
            if item.unread { Circle().fill(theme.accent).frame(width: 7, height: 7).offset(x: -15).accessibilityHidden(true) }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(item.unread ? "Unread" : "")
    }

    /// Begun and not finished: it says how much is left in place of how long it is.
    private var begun: Bool { started(minutes: item.minutes, video: item.media == .video, progress: item.progress) }

    private var facts: String {
        [
            begun ? "\(minutesLeft(minutes: item.minutes, progress: item.progress)) min left" : "",
            item.origin,
            item.sub,
            item.replies > 0 ? "\(item.replies) \(item.replies == 1 ? "reply" : "replies")" : "",
            !begun && item.minutes > 0 && item.replies == 0 && item.media != .video ? "\(item.minutes) min" : "",
            age(of: item.publishedAt),
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }
}
