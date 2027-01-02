import SwiftUI

/// How one reply of a thread is drawn.
struct Fold: Equatable {
    /// Not drawn at all: it is under a folded reply.
    var hidden = false
    /// Drawn as one line: its own text and the replies under it are hidden.
    var folded = false
    /// For a folded reply, how many it hides: itself and those under it.
    var hides = 0
}

/// How each reply of a thread is drawn, given which the owner folded. `open` are replies that
/// must be seen (a search matched in them, a citation points there, or the highlight the item
/// was opened at is in them): they and the replies above them are drawn open whatever was
/// folded, without changing what is remembered. (The web app's `foldsOf`, with its test cases.)
func foldsOf(_ replies: [(depth: Int, folded: Bool)], open: Set<Int> = []) -> [Fold] {
    var kept = Set<Int>()
    for n in open where replies.indices.contains(n) {
        var depth = replies[n].depth
        kept.insert(n)
        var up = n - 1
        while up >= 0, depth > 0 {
            if replies[up].depth < depth {
                kept.insert(up)
                depth = replies[up].depth
            }
            up -= 1
        }
    }

    var folds: [Fold] = []
    // The folded reply now hiding those after it, until one at its depth or above comes.
    var head: Int?
    var under = 0
    for (n, reply) in replies.enumerated() {
        if let head, reply.depth > under {
            folds[head].hides += 1
            folds.append(Fold(hidden: true))
            continue
        }
        let folded = reply.folded && !kept.contains(n)
        folds.append(Fold(folded: folded, hides: folded ? 1 : 0))
        head = folded ? n : nil
        under = reply.depth
    }
    return folds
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

/// Where the owner is in the open item. It is an object of its own, read only by the line and
/// the words that show it, so that following the scrolling draws those again and never the
/// item's text: drawn again at every point scrolled, a long discussion stops the app for seconds
/// (found on the owner's iPhone, 2026-12-04).
@Observable final class ReadingPlace {
    /// How far down the owner is, from 0 to 1.
    var read = 0.0
    /// How far the item can be scrolled; whether it has been brought to where it was left; and
    /// the telling of the place that is waiting for the scrolling to pause.
    @ObservationIgnored var room: CGFloat = 0
    @ObservationIgnored var settled = false
    @ObservationIgnored var telling: Task<Void, Never>?
    /// The place last told. Telling it draws the item again, whose height then settles anew:
    /// without this that was told in turn, once a second for as long as the item was open.
    @ObservationIgnored var told = -1.0
}

/// How far through the open item the owner is, as a line under the bar.
private struct ReadingLine: View {
    @Environment(\.theme) private var theme
    let place: ReadingPlace

    var body: some View {
        GeometryReader { across in
            Rectangle().fill(theme.accent).frame(width: across.size.width * place.read, height: 2)
        }
        .frame(height: 2)
        .accessibilityElement()
        .accessibilityLabel("Read so far")
        .accessibilityValue("\(Int((place.read * 100).rounded())) percent")
    }
}

/// What stands at the end of something read (owner's request, 2026-12-06): that it is finished,
/// the way to take it off Read later if it is there, and the next thing waiting, so that
/// reading goes on without a trip back to a list. The web app's `Ending`, word for word.
private struct Ending: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let item: Api.ItemDetail

    private static let queue = Reader.Query(show: .later)

    var body: some View {
        let next = reader.lists[Ending.queue]?.first { $0.id != item.id }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Finished").font(.sans(16, .semibold))
                Text(lengthOf(words: item.words, minutes: item.minutes)).font(.meta(12)).foregroundStyle(theme.mute)
            }
            if item.laterAt != nil {
                Button("Remove from Read later") {
                    Task { await reader.change(item.id, later: false) }
                }
                .buttonStyle(MunimButton(quiet: true))
            }
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    SectionLabel("Next in Read later")
                    NavigationLink(value: Opened(id: next.id)) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(next.title).font(.sans(16, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text(Piece(next).time).font(.meta(12)).foregroundStyle(theme.mute)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.mute)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.card, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("End of this piece")
        .task { await reader.load(Ending.queue) }
    }
}

/// Under a video that has no transcript (owner's request, 2026-12-06). One that was not fetched
/// says why, with the AI badge if a model judged that it is not needed.
private struct GetTranscript: View {
    @Environment(Reader.self) private var reader
    let id: Int
    @Environment(\.theme) private var theme
    let stands: Api.ItemDetail.TranscriptPayload
    let why: Api.TranscriptWhy?
    @State private var busy = false
    @State private var refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let says = TranscriptWords.says(stands)
            if let why {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if why.judged { AIBadge() }
                    Text("\(Text(why.head).font(.sans(14.5, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.ink)) \(why.text)")
                        .font(.sans(14.5, relativeTo: .subheadline))
                        .foregroundStyle(theme.mute)
                }
                .accessibilityElement(children: .combine)
            } else if !says.isEmpty {
                Quiet(says)
            }
            if let button = TranscriptWords.button(stands) {
                Button(button) {
                    busy = true
                    refused = nil
                    Task {
                        do { try await reader.askForTranscript(id) } catch { refused = reason(error) }
                        busy = false
                    }
                }
                .buttonStyle(MunimButton(quiet: true))
                .disabled(busy)
            }
            if let refused { StatusLine(text: refused, bad: true) }
        }
        .padding(.top, 8)
    }
}

/// The way to move an item's screen to a place in its text, set once the screen can scroll.
@MainActor final class Jumper {
    /// Where each heading of the item's text is on the screen, by its unit. Written as the
    /// text moves and read only when the contents are opened: it is no part of the screen's
    /// state, so scrolling draws nothing again.
    var headings: [Int: CGFloat] = [:]
    var to: ((UnitPlace) -> Void)?
    /// The same, with the place brought to the top: a heading chosen from the contents is the
    /// start of what is read next, where a footnote is read in the middle of what was.
    var top: ((UnitPlace) -> Void)?
}

/// The line under an item's title: what kind it is, how long, how much is left of one that was
/// begun, and how old it is.
private struct ItemFacts: View {
    @Environment(\.theme) private var theme
    let sub: String
    let words: Int
    let minutes: Int
    let video: Bool
    let published: Date
    /// Where the owner is in it, if its place is kept.
    let place: ReadingPlace?

    var body: some View {
        let left = place.map { started(minutes: minutes, video: video, progress: $0.read) ? "\(minutesLeft(minutes: minutes, progress: $0.read)) min left" : "" } ?? ""
        Text([sub, video ? "" : lengthOf(words: words, minutes: minutes), left, age(of: published)].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.meta(12))
            .foregroundStyle(theme.mute)
    }
}

/// An open item, and the way to the ones before and after it in the list it was opened from
/// (owner's request, approved 2026-12-25). Each is a screen of its own, in the same place: going
/// back leads to the list, however many were read.
struct ItemPager: View {
    @State private var opened: Opened

    init(opened: Opened) { _opened = State(initialValue: opened) }

    var body: some View {
        ItemView(opened: opened) { opened = $0 }.id(opened.id)
    }
}

/// An item open to read: its text, then its whole discussion.
struct ItemView: View {
    @Environment(Reader.self) private var reader
    @Environment(Look.self) private var look
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var presented
    @Environment(\.pad) private var pad
    let opened: Opened
    let go: (Opened) -> Void
    @State private var problem: String?
    /// Whether the sheet that sets the text is up.
    @State private var setting = false
    /// Whether the list of the item's headings is up.
    @State private var listing = false
    /// The highlight whose note is open.
    @State private var editing: Editing?
    @State private var shownFocus = false
    /// How far down the owner is, and where the item is as the scroll view places it.
    @State private var reading = ReadingPlace()
    @State private var position = ScrollPosition()
    /// Moves the screen to a unit of the text, for a link within it. Held outside the screen's
    /// own state, so that pressing such a link draws nothing again.
    @State private var jumper = Jumper()
    /// Whether what a model said of its passages is marked in the text, and the one whose reason
    /// is being shown.
    @State private var marked = true
    @State private var why: Int?
    /// The fact check whose answer is open under its words.
    @State private var fact: Int?
    /// Where a question about explained words is gone on with.
    @State private var asking: Place?
    @State private var refused: String?
    /// What the Pencil draws on, on an iPad.
    @State private var paper = Paper()
    @Environment(AloudPlayer.self) private var player
    /// The item as the voice reads it, once it was asked to.
    @State private var aloud: ItemReading?
    @State private var playing = false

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
        .safeAreaInset(edge: .top, spacing: 0) { if let pad { bar(pad) } }
        .background(theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbarVisibility(pad == nil ? .automatic : .hidden, for: .navigationBar)
        .task(load)
        .toolbar {
            if pad == nil, opened.among.count > 1 {
                // The way on is in the bar under the item, for the thumb.
                ToolbarItem(placement: .topBarTrailing) { step("Previous item", "chevron.up", -1) }
            }
        }
        .sheet(item: $editing) { NoteSheet(id: $0.id) }
        .task(id: id) { await reader.loadFacts(id) }
        .navigationDestination(item: $asking) { place in
            PlaceScreen(place: place, open: { _ in asking = nil }, go: { _ in })
        }
        .onAppear {
            player.shown(.item(id))
            // Read on while its screen was away.
            if let listening { aloud = listening.reading as? ItemReading; listening.back() }
        }
        .onDisappear { player.left(.item(id)) }
        .offersVoices(for: .item(id), theme: theme)
        .onChange(of: listening?.problem) { if let problem = listening?.problem { reader.say("Not read aloud. \(problem)") } }
        .sheet(isPresented: $playing) {
            if let listening { ListenPanel(listening: listening).presentationDetents([.height(560), .large]).presentationBackground(theme.panel) }
        }
        .alert("Nothing was checked", isPresented: Binding { refused != nil } set: { if !$0 { refused = nil } }) {} message: { Text(refused ?? "") }
        // Low, and the item behind it still moves: each choice is seen at once in the text above.
        .sheet(isPresented: sheet($setting)) {
            TextSettings()
                .presentationDetents([.height(430)])
                .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: sheet($listing)) {
            if let item = reader.items[id] { contents(item).presentationDetents([.medium, .large]) }
        }
    }

    private var listening: Listening? { player.listening(to: .item(id)) }

    private func listen() {
        if listening != nil { return playing = true }
        guard let aloud else { return }
        player.read(aloud) { reader.say($0) }
    }

    private func step(_ name: String, _ picture: String, _ by: Int) -> some View {
        let next = opened.step(by)
        return Button { if let next { go(next) } } label: {
            if pad == nil { Label(name, systemImage: picture) } else { Label(name, systemImage: picture).modifier(BarFace()) }
        }
        .disabled(next == nil)
        .opacity(pad != nil && next == nil ? 0.4 : 1)
        .keyboardShortcut(by < 0 ? "k" : "j", modifiers: [])
    }

    /// An iPhone's sheet: on an iPad the same opens from its button in the bar.
    private func sheet(_ up: Binding<Bool>) -> Binding<Bool> {
        Binding { up.wrappedValue && pad == nil } set: { up.wrappedValue = $0 }
    }

    /// What can be done with the item: each says what it does in a word under its picture; what
    /// is read out is longer.
    @ViewBuilder private func buttons(_ item: Api.ItemDetail) -> some View {
        Button {
            Task { await reader.change(id, saved: item.savedAt == nil) }
        } label: {
            Label(item.savedAt == nil ? "Save" : "Saved", systemImage: item.savedAt == nil ? "bookmark" : "bookmark.fill").modifier(BarFace())
        }
        .accessibilityLabel(item.savedAt == nil ? "Save" : "Saved")
        // The web app's keys, for a keyboard.
        .keyboardShortcut("s", modifiers: [])
        .foregroundStyle(pad != nil && item.savedAt == nil ? theme.mute : theme.accent)
        Button {
            Task { await reader.change(id, later: item.laterAt == nil) }
        } label: {
            Label("Later", systemImage: item.laterAt == nil ? "clock" : "clock.fill").modifier(BarFace())
        }
        .accessibilityLabel(item.laterAt == nil ? "Read later" : "In Read later")
        .keyboardShortcut("l", modifiers: [])
        .foregroundStyle(pad != nil && item.laterAt == nil ? theme.mute : theme.accent)
        if ItemReading.can(item) {
            Button { listen() } label: { Label("Listen", systemImage: "headphones").modifier(BarFace()) }
                .accessibilityLabel(listening == nil ? "Read aloud" : "Player")
                .foregroundStyle(pad != nil && listening == nil ? theme.mute : theme.accent)
        }
        // Nothing is summarised automatically: a summary is one question away, and costs
        // tokens only when asked for.
        NavigationLink(value: Place.asking(item: id)) { Label("Ask", systemImage: "sparkles").modifier(BarFace()) }
            .accessibilityLabel("Ask about this")
        if let url = URL(string: item.url), ["http", "https"].contains(url.scheme) {
            if pad != nil { ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").modifier(BarFace()) } }
            // Opened at once, not asked about: Save and Read later are in this same bar
            // (owner's decision, 2026-12-04).
            Button {
                UIApplication.shared.open(url)
            } label: {
                Label("Original", systemImage: "safari").modifier(BarFace())
            }
            .accessibilityLabel("Open the original")
        }
        // In Share's place on an iPhone, which is at the top (owner's choice, 2026-12-29).
        if pad == nil, opened.among.count > 1 {
            let next = opened.step(1)
            Button { if let next { go(next) } } label: { Label("Next", systemImage: "chevron.down").modifier(BarFace()) }
                .accessibilityLabel("Next item")
                .disabled(next == nil)
                .opacity(next == nil ? 0.4 : 1)
                .keyboardShortcut("j", modifiers: [])
        }
    }

    /// An iPad's bar: what an iPhone has above the item and under it, in one row at the top.
    private func bar(_ pad: Pad) -> some View {
        HStack(spacing: 0) {
            // Opened from another screen, or over its list.
            if presented || pad.covers {
                Button { leave() } label: { Label("Back", systemImage: "chevron.left").modifier(BarFace()) }
            }
            if let fill = pad.fill {
                Button(action: fill) {
                    Label(pad.filled ? "Show list" : "Fill", systemImage: pad.filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").modifier(BarFace())
                }
                .accessibilityLabel(pad.filled ? "Show the lists again" : "Fill the window")
                .keyboardShortcut("f", modifiers: [])
            }
            Spacer(minLength: 0)
            if let item = reader.items[id] {
                buttons(item)
                Spacer(minLength: 0)
                if !item.contents.isEmpty {
                    Button { listing = true } label: { Label("Contents", systemImage: "list.bullet").modifier(BarFace()) }
                        .popover(isPresented: $listing) { over(contents(item), height: 480) }
                }
                Button { setting = true } label: { Label("Text", systemImage: "textformat.size").modifier(BarFace()) }
                    .popover(isPresented: $setting) { over(TextSettings(), height: 430) }
                // Where an iPhone has it, and away from Original, which is pressed often.
                if item.source == .web || item.source == .nl {
                    Button {
                        reader.removeLater(id, email: item.source == .nl)
                        leave()
                    } label: { Label("Remove", systemImage: "trash").modifier(BarFace()) }
                    .accessibilityLabel("Remove from Munim")
                    .padding(.trailing, 14)
                }
            }
            if opened.among.count > 1 {
                step("Previous", "chevron.up", -1)
                step("Next", "chevron.down", 1)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.mute)
        .padding(.horizontal, 8)
        .frame(minHeight: 60)
        .background(theme.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    /// What opens from a button of the bar, which is not drawn as the bar's buttons are.
    private func over(_ view: some View, height: CGFloat) -> some View {
        view.buttonStyle(.automatic).foregroundStyle(theme.ink).frame(width: 380, height: height)
    }

    private func onward(to next: Opened) -> some View {
        Button { go(next) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    SectionLabel("Next")
                    Text(reader.title(of: next.id) ?? "Next item").font(.sans(16, .semibold)).foregroundStyle(theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.mute)
            }
            .padding(14)
            .contentShape(.rect)
            .background(theme.card, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
        .accessibilityIdentifier("onward")
    }

    private func leave() {
        if !presented, let leave = pad?.leave { leave() } else { dismiss() }
    }

    /// The item's headings: pressing one puts the list away and moves there.
    private func contents(_ item: Api.ItemDetail) -> some View {
        // The heading being read is the last one that has come up to the top of the text:
        // within a few lines of the bar, or gone above it.
        ContentsSheet(lines: item.contents, here: item.contents.lastIndex { (jumper.headings[$0.unit] ?? .infinity) < 220 }) { unit in
            listing = false
            jumper.top?(UnitPlace(reply: nil, unit: unit))
        }
    }

    /// Brings one of a model's marks on screen, then says why it was marked.
    private func goToMark(_ n: Int) {
        guard let marks = reader.worths[.item(id)]?.marks, marks.indices.contains(n) else { return }
        jumper.to?(UnitPlace(reply: marks[n].reply, unit: marks[n].unit))
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            why = n
        }
    }

    /// Has some words checked or explained, because the owner asked, and shows the answer under
    /// them.
    private func check(_ passage: Passage, explain: Bool = false, level: Int = 0) {
        Task {
            do {
                fact = try await reader.checkFact(in: id, .init(passage, explain: explain, level: level))
                await reader.loadFacts(id, whileAsked: true)
            } catch { refused = reason(error) }
        }
    }

    private func load() async {
        do {
            try await reader.open(id, search: opened.search)
            problem = nil
            // Opening an item is reading it.
            if reader.items[id]?.unread == true { await reader.change(id, read: true, quietly: true) }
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

    /// The text's width is the owner's: on a phone, the margin at either side of it; on an iPad,
    /// a column's own, with a margin beside it for notes.
    @ViewBuilder private func paged(_ text: some View) -> some View {
        if pad == nil {
            text.padding(.horizontal, 20 + look.text.width.margin).padding(.vertical, 16)
        } else {
            PencilPage(paper: paper, column: look.text.width.column) { text }
        }
    }

    private func page(_ item: Api.ItemDetail) -> some View {
        let links = Dictionary(item.links.map { ($0.href, $0) }, uniquingKeysWith: { first, _ in first })
        // What to mark in the item's own text, then in each reply.
        // On an iPad they are the page's own, which has those not yet sent as well.
        let places = pad == nil ? item.highlights : paper.drawn.map(\.place)
        let marks = marksFor(parts: [item.blocks.map(\.block)] + item.comments.map { $0.blocks.map(\.block) }, highlights: places, found: item.found, cited: opened.quote.isEmpty ? nil : (opened.reply, opened.quote), facts: reader.facts[id] ?? [], open: fact)
            .with(marked ? reader.worths[.item(id)] : nil, chosen: why)
        // X's posts are not sent to be checked (CLAUDE.md, X).
        let checking: ((Passage) -> Void)? = item.source == .x ? nil : { check($0) }
        let actions = TextActions(
            highlight: { [pad, paper] passage in
                if pad != nil { return _ = paper.add(.highlight, on: .item(id), passage) }
                Task { await reader.highlight(item: id, passage) }
            },
            note: { [pad, paper] passage in
                // On an iPad a highlight just made is open, with its note beside it.
                if pad != nil { return _ = paper.add(.highlight, on: .item(id), passage) }
                Task { if let made = await reader.highlight(item: id, passage) { editing = Editing(id: made) } }
            },
            listen: ItemReading.can(item) ? { passage in
                guard let aloud, let from = aloud.letters(unit: passage.unit, at: passage.start) else { return }
                player.read(aloud, at: from) { reader.say($0) }
            } : nil,
            open: { [pad, paper] in if pad == nil { editing = Editing(id: $0) } else { paper.open($0) } },
            check: checking,
            explain: item.source == .x ? nil : { check($0, explain: true) },
            again: { check($0, explain: true, level: $1) },
            more: { passage in
                reader.question = (id, meaning(of: passage.quote))
                fact = nil
                // The popup is gone first: a screen is not opened over it.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    asking = .asking(item: id)
                }
            },
            why: { why = $0 },
            fact: { fact = $0 },
            jump: { [jumper] unit in jumper.to?(UnitPlace(reply: nil, unit: unit)) },
            heading: { [jumper] unit, top in jumper.headings[unit] = top }
        )
        // A reply that a search matched in, a citation points at, or the highlight opened at is
        // in, is never hidden by a fold.
        let seen = Set(item.comments.indices.filter { n in
            marks.indices.contains(n + 1) && marks[n + 1].contains { unit in
                !unit.found.isEmpty || unit.marked.contains { $0.id == opened.highlight }
            }
        })
        let folds = foldsOf(item.comments.map { ($0.depth, $0.folded) }, open: seen)
        // A long item keeps the owner's place, and is opened there again.
        let video = item.media == .video
        let kept = tracked(minutes: item.minutes, video: video)
        return ScrollViewReader { scroll in
            ScrollView {
                paged(LazyVStack(alignment: .leading, spacing: 12) {
                    Text(item.title)
                        .font(.sans(22, .semibold, relativeTo: .title2))
                        .accessibilityAddTraits(.isHeader)
                    ItemFacts(sub: item.sub, words: item.words, minutes: item.minutes, video: video, published: item.publishedAt, place: kept ? reading : nil)
                    // Its tags, each leading to everything under it, and the way to change them.
                    TagRow(tags: item.tags) { names in Task { await reader.tag(item: id, names) } }
                    if let also = item.also, !also.isEmpty { AlsoIn(also: also) }
                    // Of a Hacker News discussion it is asked of the comments, beside them.
                    let discussed = item.source == .hn && !item.comments.isEmpty
                    if !discussed { WorthView(of: .item(id), marked: $marked, go: goToMark) }
                    let text = item.blocks.map(\.block)
                    if item.described == 0 {
                        Blocks(blocks: text, links: links, watch: URL(string: item.url), without: Set(item.pages.map(\.href)), marks: marks[0], actions: actions)
                            .padding(.top, 4)
                    } else {
                        // A video with a long description: the player, the description folded to a
                        // few lines, then whatever follows it, which is the transcript.
                        let about = Array(text.dropFirst().prefix(item.described))
                        let units = unitsOf(about).count
                        // One piece of the list, as an item's text always is, so that all of it
                        // is drawn and the screen can be brought to any of its words.
                        VStack(alignment: .leading, spacing: 17 * 1.05 * look.text.size.scale) {
                            Blocks(blocks: Array(text.prefix(1)), watch: URL(string: item.url), marks: marks[0], actions: actions)
                            // Open already if what the item was opened at is in it.
                            Described(open: marks[0].prefix(units).contains { !$0.found.isEmpty || $0.marked.contains { $0.id == opened.highlight } }) {
                                Blocks(blocks: about, links: links, marks: marks[0], actions: actions)
                            }
                            Blocks(blocks: Array(text.dropFirst(1 + item.described)), firstUnit: units, links: links, marks: marks[0], actions: actions)
                        }
                        .padding(.top, 4)
                    }

                    // A video with no transcript: what is known of it, and the button that asks
                    // for it. A long video's is fetched only when asked for.
                    if let stands = item.transcript, stands != .kept {
                        GetTranscript(id: id, stands: stands, why: item.transcriptWhy)
                    }

                    // A Hacker News post: the pages it links to, each folded under it.
                    LinkedPages(pages: item.pages, pending: item.pagesPending)
                    if discussed { WorthView(of: .item(id), marked: $marked, asks: "Are the comments worth reading?", go: goToMark) }

                    // Something read, with no discussion under it, ends with what is next.
                    let ends = [.rss, .web, .nl].contains(item.source) && item.comments.isEmpty && !item.blocks.isEmpty
                    if ends { Ending(item: item) }

                    if item.source == .x, item.comments.isEmpty {
                        // How many replied is known; the replies are not fetched, and it says why (the web's words).
                        SectionLabel("\(item.replies) \(item.replies == 1 ? "reply" : "replies") on X")
                            .padding(.top, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                        Quiet("Replies on X are not fetched: X charges for each one.")
                    }
                    if !item.comments.isEmpty {
                        SectionLabel("\(item.comments.count) \(item.comments.count == 1 ? "reply" : "replies")")
                            .padding(.top, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                        // No gaps between replies, so that the thread lines run unbroken down the page.
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(folds.enumerated()), id: \.offset) { index, fold in
                                if !fold.hidden {
                                    ReplyView(
                                        reply: item.comments[index],
                                        index: index,
                                        fold: fold,
                                        links: links,
                                        marks: marks.indices.contains(index + 1) ? marks[index + 1] : [],
                                        actions: actions
                                    ) {
                                        Task { await reader.fold(item: id, reply: index, !fold.folded) }
                                    }
                                }
                            }
                        }
                    }
                    // Anything else ends with the next of the list it was opened from.
                    if !ends, let next = opened.step(1) { onward(to: next) }
                }
                // An item's own text and its replies are set as the owner chose; nothing else is.
                .environment(\.textLook, look.text)
                .environment(\.markedOn, .item(id))
                .environment(\.readAloud, aloud)
                .environment(\.drawings, places.filter { $0.mark == .picture }))
            }
            .pencilTools(pad == nil ? nil : paper, column: look.text.width.column)
            // Made anew if the text has changed, unless it is being read.
            .onChange(of: item.blocks, initial: true) { if listening == nil { aloud = ItemReading.can(item) ? ItemReading(item, reader: reader) : nil } }
            .onChange(of: item.highlights, initial: true) { paper.take(item.highlights, on: .item(id)) }
            .scrollPosition($position)
            .onScrollPhaseChange { _, now in if now == .interacting { aloud?.looked?() } }
            .onScrollGeometryChange(for: [CGFloat].self) { scrolled in
                // How far down it is, in four hundredths of the way, and how far down it can
                // go: said only when one of them changes, not for every point scrolled.
                let room = scrolled.contentSize.height + scrolled.contentInsets.top + scrolled.contentInsets.bottom - scrolled.containerSize.height
                let at = room > 0 ? min(1, max(0, (scrolled.contentOffset.y + scrolled.contentInsets.top) / room)) : 0
                return [(at * 400).rounded() / 400, (room / 40).rounded() * 40]
            } action: { _, now in
                reading.room = now[1]
                guard kept, reading.settled, now[1] > 0 else { return }
                let at = Double(now[0])
                reading.read = at
                // Told once the scrolling has paused, not for every line that goes by.
                reading.telling?.cancel()
                guard abs(at - reading.told) >= 0.01 else { return }
                reading.telling = Task {
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled else { return }
                    reading.told = at
                    await reader.note(id, progress: at)
                }
            }
            .overlay(alignment: .top) {
                if kept { ReadingLine(place: reading) }
            }
            .onAppear {
                jumper.to = { place in
                    guard let reply = place.reply else { return withAnimation { scroll.scrollTo(place, anchor: .center) } }
                    // A reply far down is not drawn yet: the list is brought to it first.
                    scroll.scrollTo(reply, anchor: .top)
                    Task {
                        try? await Task.sleep(for: .milliseconds(150))
                        withAnimation { scroll.scrollTo(place, anchor: .center) }
                    }
                }
                jumper.top = { place in withAnimation { scroll.scrollTo(place, anchor: .top) } }
            }
            .task(id: item.id) {
                // Once: brought to the highlight it was opened at, or to what the search found.
                if !shownFocus, opened.highlight != nil || !opened.search.isEmpty || !opened.quote.isEmpty, let place = focus(in: marks, highlight: opened.highlight) ?? item.highlights.first(where: { $0.id == opened.highlight }).map({ UnitPlace(picture: $0.unit) }) {
                    shownFocus = true
                    if pad != nil, let highlight = opened.highlight { paper.open(paper.number(of: highlight)) }
                    // A reply far down is not drawn yet: the list is brought to it first, then to the words.
                    if let reply = place.reply { scroll.scrollTo(reply, anchor: .top) }
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation { scroll.scrollTo(place, anchor: .center) }
                    reading.settled = true
                    return
                }
                guard !reading.settled else { return }
                // Otherwise a long item that was begun is brought to where it was left. What is
                // below is not all drawn yet, so the place is found again as it settles.
                if started(minutes: item.minutes, video: video, progress: item.progress) {
                    let left = item.progress
                    for _ in 0..<4 {
                        try? await Task.sleep(for: .milliseconds(150))
                        if reading.room > 0 { position.scrollTo(y: left * reading.room) }
                    }
                    reading.read = left
                }
                reading.settled = true
            }
        }
        .foregroundStyle(theme.ink)
        // What can be done with the item, under the thumb. No reply control: nothing is written
        // back. The bar is the app's own, so that each picture has its word under it: the
        // system's bar draws the pictures alone (owner's decision, 2026-12-06).
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
            if let listening {
                ListenFoot(listening: listening) { playing = true }
                    .padding(.horizontal, 6)
                    .background(theme.panel.opacity(0.9), in: .capsule)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 36)
                    .padding(.bottom, pad == nil ? 0 : 10)
            }
            if pad == nil {
                HStack(spacing: 0) { buttons(item) }
                .buttonStyle(TapOnly())
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 8)
                .frame(minHeight: 56)
                // The glass alone let the text behind it through, tangled with the words (found on
                // the simulator, 2026-12-06), so it has the panel's colour under it.
                .background(theme.panel.opacity(0.9), in: .capsule)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 36)
                .padding(.bottom, 2)
            }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    SourceTag(source: item.source.rawValue, icon: item.icon, size: 16)
                    Text(item.origin).font(.sans(16, .semibold)).lineLimit(1)
                }
            }
            // The item's headings to move by, for an item with enough of them.
            if !item.contents.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Contents", systemImage: "list.bullet") { listing = true }
                }
            }
            if let url = URL(string: item.url), ["http", "https"].contains(url.scheme) {
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) }
            }
            // How the text is set: its font, size, line spacing and width. "Aa" is how an iPhone
            // says so (Safari, Books); it is read out as what it is.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    setting = true
                } label: {
                    Text("Aa").font(.sans(17, .semibold))
                }
                .accessibilityLabel("Text")
            }
            // A page the owner saved and an email are theirs to remove. Nothing else is.
            if item.source == .web || item.source == .nl {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove from Munim", systemImage: "trash") {
                        reader.removeLater(id, email: item.source == .nl)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// How a button of an item's bar is drawn: a share of an iPhone's bar, or its own width in an iPad's.
private struct BarFace: ViewModifier {
    @Environment(\.pad) private var pad

    func body(content: Content) -> some View {
        content
            .labelStyle(Stacked(even: true))
            .frame(minWidth: pad == nil ? 0 : 48, maxWidth: pad == nil ? .infinity : 60, minHeight: 48)
            .contentShape(.rect)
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
    /// How it is drawn: folded or not, which is not always what the owner last chose for it.
    let fold: Fold
    var links: [String: Api.LinkOut] = [:]
    var marks: [Marks] = []
    var actions: TextActions?
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<min(reply.depth, 6), id: \.self) { _ in
                Rectangle().fill(theme.line).frame(width: 2).padding(.trailing, 12)
            }
            Rectangle().fill(fold.folded ? theme.accent : theme.line).frame(width: 2).padding(.trailing, 12)
            VStack(alignment: .leading, spacing: 2) {
                Button(action: toggle) {
                    HStack(spacing: 8) {
                        Text(reply.who).font(.sans(14.5, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.a2)
                        Text(reply.meta).font(.meta(12)).foregroundStyle(theme.mute)
                        if fold.folded {
                            Text("+ \(fold.hides) hidden").font(.meta(12)).foregroundStyle(theme.accent)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(fold.folded ? "Unfold" : "Fold") reply by \(reply.who)")
                if !fold.folded {
                    Blocks(blocks: reply.blocks.map(\.block), size: 15.5, links: links, reply: index, marks: marks, actions: actions).padding(.bottom, 14)
                }
            }
        }
    }
}
