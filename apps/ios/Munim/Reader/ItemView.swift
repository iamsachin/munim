import SwiftUI

/// A reply that is drawn, and how many under it a fold has put away.
struct ShownReply: Identifiable, Equatable {
    let index: Int
    let hidden: Int
    var id: Int { index }
}

/// Which replies are drawn: a folded one hides every reply under it, down to the next of its own depth.
func shown(_ replies: [Api.Comment]) -> [ShownReply] {
    var drawn: [ShownReply] = []
    var at = 0
    while at < replies.count {
        var next = at + 1
        if replies[at].folded {
            while next < replies.count, replies[next].depth > replies[at].depth { next += 1 }
        }
        drawn.append(ShownReply(index: at, hidden: next - at - 1))
        at = next
    }
    return drawn
}

/// The first place to bring on screen in an item: the highlight it was opened at, or else the
/// first thing the search that led to it matched.
func focus(in marks: [[Marks]], highlight: Int?) -> UnitPlace? {
    for (part, units) in marks.enumerated() {
        for (unit, marks) in units.enumerated() {
            let here = highlight.map { id in marks.marked.contains { $0.id == id } } ?? !marks.found.isEmpty
            if here { return UnitPlace(reply: part == 0 ? nil : part - 1, unit: unit) }
        }
    }
    return nil
}

/// An item open to read: its text, then its whole discussion.
struct ItemView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let opened: Opened
    @State private var problem: String?
    /// The highlight whose note is open.
    @State private var editing: Editing?
    @State private var removing = false
    @State private var shownFocus = false

    private var id: Int { opened.id }

    var body: some View {
        Group {
            if let item = reader.items[id] {
                page(item)
            } else if let problem {
                Problem(reason: problem, retry: load)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .task(load)
        .sheet(item: $editing) { NoteSheet(id: $0.id) }
    }

    private func load() async {
        do {
            try await reader.open(id, search: opened.search)
            problem = nil
            // Opening an item is reading it.
            if reader.items[id]?.unread == true { await reader.change(id, read: true) }
            // The server looks up the titles of the pages it links to, a few at a time: while
            // some are still to come the item is asked for again, less and less often.
            var wait = 4.0
            while reader.items[id]?.linksPending == true, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { break }
                try await reader.open(id, search: opened.search)
                wait = min(30, wait * 2)
            }
        } catch {
            // A failed asking-again leaves what is already on screen.
            if reader.items[id] == nil { problem = reason(error) }
        }
    }

    private func page(_ item: Api.ItemDetail) -> some View {
        let links = Dictionary(item.links.map { ($0.href, $0) }, uniquingKeysWith: { first, _ in first })
        // What to mark in the item's own text, then in each reply.
        let marks = marksFor(parts: [item.blocks.map(\.block)] + item.comments.map { $0.blocks.map(\.block) }, highlights: item.highlights, found: item.found)
        let actions = TextActions(
            highlight: { reply, unit, start, end, quote in
                Task { await reader.highlight(item: id, reply: reply, unit: unit, start: start, end: end, quote: quote) }
            },
            open: { editing = Editing(id: $0) }
        )
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(item.title)
                        .font(.sans(22, .semibold, relativeTo: .title2))
                        .accessibilityAddTraits(.isHeader)
                    Text([item.sub, item.minutes > 0 && item.media != .video ? "\(item.minutes) min" : "", age(of: item.publishedAt)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.mono(12))
                        .foregroundStyle(theme.mute)
                    Blocks(blocks: item.blocks.map(\.block), links: links, watch: URL(string: item.url), marks: marks[0], actions: actions)
                        .padding(.top, 4)

                    if !item.comments.isEmpty {
                        SectionLabel("\(item.comments.count) \(item.comments.count == 1 ? "reply" : "replies")")
                            .padding(.top, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                        // No gaps between replies, so that the thread lines run unbroken down the page.
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shown(item.comments)) { reply in
                                ReplyView(
                                    reply: item.comments[reply.index],
                                    index: reply.index,
                                    hidden: reply.hidden,
                                    links: links,
                                    marks: marks.indices.contains(reply.index + 1) ? marks[reply.index + 1] : [],
                                    actions: actions
                                ) {
                                    Task { await reader.fold(item: id, reply: reply.index, !item.comments[reply.index].folded) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .task(id: item.id) {
                // Once: brought to the highlight it was opened at, or to what the search found.
                guard !shownFocus, opened.highlight != nil || !opened.search.isEmpty, let place = focus(in: marks, highlight: opened.highlight) else { return }
                shownFocus = true
                // A reply far down is not drawn yet: the list is brought to it first, then to the words.
                if let reply = place.reply { scroll.scrollTo(reply, anchor: .top) }
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation { scroll.scrollTo(place, anchor: .center) }
            }
        }
        .foregroundStyle(theme.ink)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    SourceTag(source: item.source.rawValue, icon: item.icon, size: 16)
                    Text(item.origin).font(.sans(16, .semibold)).lineLimit(1)
                }
            }
            // A page the owner saved and an email are theirs to remove. Nothing else is.
            if item.source == .web || item.source == .nl {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove from Munim", systemImage: "trash") { removing = true }
                        .confirmationDialog(
                            item.source == .web ? "Remove this page from Munim?" : "Remove this email from Munim?",
                            isPresented: $removing,
                            titleVisibility: .visible
                        ) {
                            Button("Remove it", role: .destructive) {
                                Task {
                                    do {
                                        try await reader.remove(id)
                                        dismiss()
                                    } catch {
                                        problem = reason(error)
                                    }
                                }
                            }
                        } message: {
                            Text("Its highlights go with it. Questions asked about it stay.")
                        }
                }
            }
            // What can be done with the item, under the thumb. No reply control: nothing is written back.
            ToolbarItemGroup(placement: .bottomBar) {
                Button(item.savedAt == nil ? "Save" : "Saved", systemImage: item.savedAt == nil ? "bookmark" : "bookmark.fill") {
                    Task { await reader.change(id, saved: item.savedAt == nil) }
                }
                Button(item.laterAt == nil ? "Read later" : "On the Read later list", systemImage: item.laterAt == nil ? "clock" : "clock.fill") {
                    Task { await reader.change(id, later: item.laterAt == nil) }
                }
                if let url = URL(string: item.url), ["http", "https"].contains(url.scheme) {
                    ShareLink(item: url)
                    Link(destination: url) { Label("Open the original", systemImage: "safari") }
                }
            }
        }
    }
}

private struct Editing: Identifiable {
    let id: Int
}

/// One reply. Its thread line, and those of the replies it is under, run down its left edge;
/// tapping its name folds it with everything under it, and the line turns to the accent.
struct ReplyView: View {
    @Environment(\.theme) private var theme
    let reply: Api.Comment
    /// Which reply of the item this is: a highlight in it is kept under that number.
    let index: Int
    let hidden: Int
    var links: [String: Api.LinkOut] = [:]
    var marks: [Marks] = []
    var actions: TextActions?
    let fold: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<min(reply.depth, 6), id: \.self) { _ in
                Rectangle().fill(theme.line).frame(width: 2).padding(.trailing, 12)
            }
            Rectangle().fill(reply.folded ? theme.accent : theme.line).frame(width: 2).padding(.trailing, 12)
            VStack(alignment: .leading, spacing: 2) {
                Button(action: fold) {
                    HStack(spacing: 8) {
                        Text(reply.who).font(.sans(14.5, .medium, relativeTo: .subheadline)).foregroundStyle(theme.a2)
                        Text(reply.meta).font(.mono(12)).foregroundStyle(theme.mute)
                        if reply.folded {
                            Text(hidden > 0 ? "+ \(hidden) hidden" : "+ folded").font(.mono(12)).foregroundStyle(theme.accent)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(reply.folded ? "Unfold" : "Fold") reply by \(reply.who)")
                if !reply.folded {
                    Blocks(blocks: reply.blocks.map(\.block), size: 15.5, links: links, reply: index, marks: marks, actions: actions).padding(.bottom, 14)
                }
            }
        }
    }
}
