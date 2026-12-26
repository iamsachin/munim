import SwiftUI

/// A list of items, as the Stream draws it: the source's code, the title, one mono line of facts.
/// Read later and Saved are the same list of other items.
struct ItemList<Header: View>: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    let query: Reader.Query
    /// Narrows what the server sent, for the filters it has no notion of.
    var keep: (Api.ItemOut) -> Bool = { _ in true }
    /// What to say when there is nothing to list.
    let empty: String
    /// Opens a row, which carries the rows it was among.
    let open: (Opened) -> Void
    /// Whether many can be marked read here: all of the list, or the ones selected in it
    /// (owner's request, 2026-12-09). `unreadChip` adds the filter for a list whose screen has
    /// none of its own; `narrowed` says the screen's own filter hides some of the list, so
    /// that "all" means the rows.
    var marking = false
    var unreadChip = false
    var narrowed = false
    @ViewBuilder var header: Header
    /// The rows ticked while selecting; nil when nothing is being selected.
    @State private var selected: Set<Int>?
    /// Only the unread, unless switched off (owner's request, 2026-12-26). What was opened
    /// meanwhile stays listed, or it would be gone when the owner comes back from it.
    @State private var onlyUnread = true
    @State private var keptOpen: Set<Int> = []
    @State private var muting = false
    /// How many have been asked for, and the list as it was before more were.
    @State private var limit = Reader.page
    @State private var before: Reader.Query?
    /// The rows circled with the Pencil, the ring while it is drawn, and where each row's title is.
    @State private var circled: Set<Int> = []
    @State private var ring: [CGPoint] = []
    @State private var titles = Titles()
    @Environment(Look.self) private var look
    private final class Titles { var at: [Int: CGFloat] = [:] }

    var body: some View {
        if pad == nil {
            list
        } else {
            list
                .coordinateSpace(.named("munim.rows"))
                .gesture(PencilStroke(finger: look.pencil.finger, moved: { ring = $0 }, ended: pick))
                .overlay(alignment: .topLeading) {
                    Path(Shapes.path(ring)).stroke(theme.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)).allowsHitTesting(false)
                }
                .safeAreaInset(edge: .bottom) { if !circled.isEmpty { picked } }
        }
    }

    /// Circling rows picks them, whichever tool is chosen.
    private func pick(_ points: [CGPoint]?) {
        ring = []
        guard let points else { return }
        guard Shapes.closed(points) else { return reader.say("Circle rows to pick them.") }
        let box = Shapes.bounds(points)
        let shown = Set(reader.lists[asked]?.map(\.id) ?? [])
        circled = Set(titles.at.filter { shown.contains($0.key) && $0.value > box.minY && $0.value < box.maxY }.keys)
    }

    /// What can be done with the rows circled.
    private var picked: some View {
        let ids = Array(circled)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(ids.count) picked").font(.sans(15, .semibold))
                Spacer()
                tool("Done") { circled = [] }
            }
            HStack(spacing: 8) {
                tool("Read later") { for id in ids { Task { await reader.change(id, later: true) } }; circled = [] }
                tool("Save") { for id in ids { Task { await reader.change(id, saved: true) } }; circled = [] }
                tool("Mark as read") { Task { await reader.markRead(ids: ids) }; circled = [] }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .padding(12)
        .background(theme.card, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.dim))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private var list: some View {
        List {
            header
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(theme.bg)
            // While older ones are on their way, the list it had stays on screen.
            if let all = reader.lists[asked] ?? before.flatMap({ reader.lists[$0] }) {
                let rows = all.filter { keep($0) && (!unreadChip || !onlyUnread || waits($0)) }
                if marking, !all.isEmpty {
                    tools(rows)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowBackground(theme.bg)
                }
                if rows.isEmpty {
                    quiet(Text(unreadChip && onlyUnread && !all.isEmpty ? Empty.filter : empty))
                } else {
                    ForEach(rows) { item in
                        let also = selected == nil ? item.also ?? [] : []
                        row(item, among: rows, ruled: also.isEmpty)
                        if !also.isEmpty {
                            // Set in as far as the title above it, which it belongs to.
                            AlsoUnder(also: also, open: open)
                                .listRowInsets(EdgeInsets(top: 0, leading: 64, bottom: 4, trailing: 16))
                                .listRowSeparator(.hidden)
                                .listRowBackground(ground(ruled: true))
                        }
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
        .sheet(isPresented: $muting) { MuteSheet() }
    }

    /// The list as it is asked for now: the one given, with as many as have been asked for.
    private var asked: Reader.Query {
        var asked = query
        asked.limit = max(limit, query.limit)
        return asked
    }

    /// Whether a row is still to be read. On Read later one begun and not finished is too:
    /// opening it marked it read, and it is what waits to be gone on with.
    private func waits(_ item: Api.ItemOut) -> Bool {
        item.unread || keptOpen.contains(item.id)
            || query.show == .later && started(minutes: item.minutes, video: item.media == .video, progress: item.progress)
    }

    private func quiet(_ view: some View) -> some View {
        view
            .font(.sans(15))
            .foregroundStyle(theme.mute)
            .frame(maxWidth: .infinity, minHeight: 120)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.bg)
    }

    /// Above the rows: the Unread filter where the screen has none, Mark all as read and
    /// Select; and while rows are being selected, how many are and what to do with them.
    private func tools(_ rows: [Api.ItemOut]) -> some View {
        HStack(spacing: 8) {
            if let selected {
                let chosen = rows.filter { selected.contains($0.id) }.map(\.id)
                Text("\(chosen.count) selected").font(.meta(13)).foregroundStyle(theme.mute)
                Spacer(minLength: 0)
                tool("Select all") { self.selected = Set(rows.map(\.id)) }
                tool("Mark as read", strong: true) {
                    // Live with nothing selected: it says what is missing.
                    guard !chosen.isEmpty else { return reader.say("Select an item to mark first.") }
                    self.selected = nil
                    Task { await reader.markRead(ids: chosen) }
                }
                tool("Done") { self.selected = nil }
            } else {
                if unreadChip { Chip(title: "Unread", on: onlyUnread) { onlyUnread.toggle(); keptOpen = [] } }
                Spacer(minLength: 0)
                tool("Mark all as read") {
                    // A search or a filter shows only some of the list: all then means the rows.
                    let some = narrowed || query.show != .all || !query.search.isEmpty
                    Task { await reader.markRead(ids: some ? rows.map(\.id) : nil, of: query) }
                }
                tool("Select") { selected = [] }
            }
        }
        .buttonStyle(.plain)
    }

    /// A button of the strip: drawn small, with 44 pt to take the touch.
    private func tool(_ name: String, strong: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(.sans(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(strong ? theme.onAccent : theme.ink)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(strong ? theme.accent : .clear, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(strong ? theme.accent : theme.dim))
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
    }

    private func row(_ item: Api.ItemOut, among rows: [Api.ItemOut], ruled: Bool) -> some View {
        Button {
            // While selecting, a touch ticks the row and opens nothing.
            if selected != nil {
                if selected?.remove(item.id) == nil { selected?.insert(item.id) }
            } else {
                // Any of them may be opened from here, by going on from one to the next.
                keptOpen.formUnion(rows.map(\.id))
                open(Opened(id: item.id, search: query.search, among: rows.map(\.id)))
            }
        } label: {
            // A list of newsletters alone has no envelope on every row (owner's request,
            // 2026-12-09): it said nothing the screen's name had not.
            ItemRow(item: item, ticked: selected.map { $0.contains(item.id) }, icon: query.source != "NL")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("munim.rows")).midY } action: { titles.at[item.id] = $0 }
                .onDisappear { titles.at[item.id] = nil }
        }
        // Room at the left for the dot of an unread row, 8 pt clear of the icon.
        .listRowInsets(EdgeInsets(top: theme.rowPadding, leading: 22, bottom: theme.rowPadding, trailing: 16))
        // The rule under a row is drawn here: the list's own keeps the colour of the theme it was
        // first drawn in when the owner switches between dark and light.
        .listRowSeparator(.hidden)
        .listRowBackground(ground(ruled: ruled, here: pad?.shown == item.id, circled: circled.contains(item.id)))
        .accessibilityAddTraits(pad?.shown == item.id ? .isSelected : [])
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
            MuteMenu(item: item) { muting = true }
        }
    }

    /// `here` is the row whose item is open beside the list.
    private func ground(ruled: Bool, here: Bool = false, circled: Bool = false) -> some View {
        (here ? theme.card : theme.bg)
            .overlay { if circled { theme.mark } }
            .overlay(alignment: .leading) { Rectangle().fill(here ? theme.accent : .clear).frame(width: 3) }
            .overlay(alignment: .bottom) { Rectangle().fill(ruled ? theme.line : .clear).frame(height: 1).padding(.horizontal, 16) }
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
    @Environment(Reader.self) private var reader
    let item: Api.ItemOut
    /// While rows are being selected: whether this one is. Its box stands where its icon was.
    var ticked: Bool?
    /// Whether its source's icon is drawn: not where every row's would be the same.
    var icon = true

    var body: some View {
        // The source's icon is large and in the middle of the row's height (owner's request,
        // 2026-12-06); the rest is set on the title's first line.
        HStack(alignment: .center, spacing: 10) {
            if let ticked {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(ticked ? theme.accent : theme.dim)
                    .frame(width: 32, alignment: .leading)
                    .accessibilityHidden(true)
            } else if icon {
                SourceTag(source: item.source.rawValue, icon: item.icon, size: 28).frame(width: 32, alignment: .leading)
            }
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
                    // Kept whole on this iPhone, so it opens with no connection.
                    if reader.onPhone.contains(item.id) {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                            Text("On this \(thisDevice)").font(.meta(12)).lineLimit(1)
                        }
                        .foregroundStyle(theme.ok)
                        .layoutPriority(1)
                    }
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
        .accessibilityValue([ticked == true ? "Selected" : "", item.unread ? "Unread" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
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
