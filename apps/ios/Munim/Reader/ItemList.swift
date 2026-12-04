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

    var body: some View {
        List {
            header
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(theme.bg)
            if let rows = reader.lists[query]?.filter(keep) {
                if rows.isEmpty {
                    quiet(Text(empty))
                } else {
                    ForEach(rows) { item in
                        row(item)
                    }
                }
            } else if let problem = reader.problems[query] {
                Problem(reason: problem) { await reader.load(query) }.listRowSeparator(.hidden).listRowBackground(theme.bg)
            } else {
                quiet(ProgressView())
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .refreshable { await reader.load(query) }
        .task(id: query) {
            await reader.load(query)
            // Asked again once a minute while this list is on screen, as the web app does.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await reader.load(query) }
            }
        }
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
        .listRowInsets(EdgeInsets(top: theme.rowPadding, leading: 16, bottom: theme.rowPadding, trailing: 16))
        // The rule under a row is drawn here: the list's own keeps the colour of the theme it was
        // first drawn in when the owner switches between dark and light.
        .listRowSeparator(.hidden)
        .listRowBackground(theme.bg.overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).padding(.horizontal, 16) })
        .swipeActions(edge: .trailing) {
            Button(item.savedAt == nil ? "Save" : "Unsave", systemImage: "bookmark") {
                Task { await reader.change(item.id, saved: item.savedAt == nil) }
            }
            .tint(theme.accent)
            Button(item.laterAt == nil ? "Later" : "Not later", systemImage: "clock") {
                Task { await reader.change(item.id, later: item.laterAt == nil) }
            }
            .tint(theme.a2)
        }
        .swipeActions(edge: .leading) {
            Button(item.unread ? "Read" : "Unread", systemImage: item.unread ? "envelope.open" : "envelope.badge") {
                Task { await reader.change(item.id, read: item.unread) }
            }
            .tint(theme.dim)
        }
    }
}

struct ItemRow: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let item: Api.ItemOut

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SourceTag(source: item.source.rawValue, icon: item.icon).frame(width: 24, alignment: .leading).alignmentGuide(.firstTextBaseline) { $0[.top] + 15 }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.sans(16, item.unread ? .semibold : .regular))
                    .foregroundStyle(theme.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if begun {
                        // A long item that was begun: how much of it is read, as a short bar.
                        Capsule().fill(theme.line).frame(width: 40, height: 3)
                            .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: 40 * item.progress, height: 3) }
                            .accessibilityHidden(true)
                    }
                    Text(facts).font(.mono(12)).foregroundStyle(theme.mute).lineLimit(1)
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
