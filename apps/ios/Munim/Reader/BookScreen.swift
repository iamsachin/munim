import SwiftUI

/// An open book, which fills the screen: its pages, and the bars that come with a tap in the
/// middle and go when a page is turned.
struct BookScreen: View {
    @Environment(Reader.self) private var reader
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    @Environment(AloudPlayer.self) private var player
    let id: Int
    let title: String
    /// A place to open at, in letters, if not where the owner was.
    var at: Int?
    /// How far today's sitting goes in it.
    var until: Int?
    @State private var reading: BookReading?
    @State private var wrong: String?

    var body: some View {
        Group {
            if let reading {
                OpenBook(reading: reading) { dismiss() }.modifier(Everywhere(above: 60))
            } else {
                VStack(spacing: 24) {
                    if let wrong { Problem(reason: wrong, retry: load) } else { ProgressView() }
                    Button("Close") { dismiss() }.frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(look.page.bg.ignoresSafeArea())
        .environment(\.theme, look.page)
        .tint(look.page.accent)
        // The whole of the cover, so that the clock is seen on paper too.
        .preferredColorScheme(look.page.light ? .light : .dark)
        .task { if reading == nil { await load() } }
    }

    private func load() async {
        wrong = nil
        // Read aloud while it was closed: the same book is opened, where the voice is.
        if let open = player.listening(to: .book(id))?.reading as? BookReading {
            open.onScreen = true
            if let at { open.jump(to: at) }
            return reading = open
        }
        await reader.call(or: { wrong = $0 }) { api in
            let book = try await api.readerBookApiGetBook(path: .init(bookId: id)).ok.body.json
            reading = BookReading(book, reader: reader, at: at, until: until)
            Task { if reader.highlights == nil { await reader.loadHighlights() }; reading?.repaint() }
        }
    }
}

private struct Noting: Identifiable { let id: Int }

private struct OpenBook: View {
    @Environment(Reader.self) private var reader
    @Environment(Look.self) private var look
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    let reading: BookReading
    let close: () -> Void
    /// Begun, a book opens on its page alone. A new one shows what there is to press.
    @State private var quiet: Bool
    @State private var atEnd = false
    @State private var panel: Panel?
    /// Where the slider is while it is held.
    @State private var held: Double?
    @AppStorage("munim.book.foot") private var foot = 0
    @Environment(AloudPlayer.self) private var player

    init(reading: BookReading, close: @escaping () -> Void) {
        self.reading = reading
        self.close = close
        _quiet = State(initialValue: reading.book.at > 0)
    }

    @State private var room = CGRect.zero

    /// The words being explained, as this screen measures.
    private var besideWords: CGRect { (reading.explaining?.at ?? .zero).offsetBy(dx: -room.minX, dy: -room.minY) }

    enum Panel: String, Identifiable { case contents, highlights, search, ask, text, player; var id: Self { self } }

    var body: some View {
        GeometryReader { room in
            ZStack {
                pages(room.size)
                if quiet { running } else { bars }
                // In the margin under the page, where neither covers a word of it.
                if quiet {
                    VStack {
                        Spacer()
                        if let listening { ListenFoot(listening: listening) { panel = .player }.padding(.horizontal, 8).padding(.bottom, -10) } else if reading.ended, !reading.goesOn { sitting } else if let back = reading.back { wayBack(back) }
                    }
                }
                if reading.waiting { ProgressView() }
                if look.book.layout == .pages { keys }
                if let problem = reading.problem { Problem(reason: problem) { reading.retry() }.background(theme.bg) }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
        .popover(item: Bindable(reading).explaining, attachmentAnchor: .rect(.rect(besideWords)), arrowEdge: besideWords.midY > room.height / 2 ? .bottom : .top) { words in
            BookExplained(book: reading.book.id, words: words) { reading.explaining = nil } more: {
                reading.explaining = nil
                // The popup is gone first: a sheet is not opened over it.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    reading.asking = words.passage
                }
            }
            .environment(\.theme, theme)
            .environment(\.colorScheme, theme.light ? .light : .dark)
            .presentationCompactAdaptation(.popover)
        }
        .foregroundStyle(theme.ink)
        // On an iPad the page would grow with the clock gone, and its words move.
        .statusBarHidden(quiet && UIDevice.current.userInterfaceIdiom == .phone)
        // No page makes room for a keyboard: only its panels are typed in. After a turn of an iPad
        // iOS goes on keeping the place of one that is gone (see `PadView`).
        .ignoresSafeArea(.keyboard)
        .persistentSystemOverlays(quiet ? .hidden : .automatic)
        .sheet(item: $panel) { panel in
            Group {
                switch panel {
                case .contents: BookContents(reading: reading) { away() }
                case .highlights: BookHighlights(reading: reading) { away() }
                case .ask: BookAsk(reading: reading) { away() }
                case .search: BookSearch(reading: reading) { away() }
                case .text: BookTextSettings()
                case .player: if let listening { ListenPanel(listening: listening) }
                }
            }
            .environment(\.theme, theme)
            .tint(theme.accent)
            .environment(\.colorScheme, theme.light ? .light : .dark)
            .presentationDetents(panel == .text ? [.height(470), .large] : panel == .player ? [.height(560), .large] : [.medium, .large])
            .presentationBackground(theme.panel)
        }
        .sheet(item: Binding(get: { reading.noting.map(Noting.init) }, set: { reading.noting = $0?.id })) { NoteSheet(id: $0.id) }
        .onChange(of: reader.highlights) { reading.repaint() }
        .onChange(of: reading.leaving) {
            guard let url = reading.leaving else { return }
            reading.leaving = nil
            openURL(url)
        }
        .onChange(of: listening == nil) { if listening != nil { withAnimation(.easeOut(duration: 0.16)) { quiet = true } } }
        .onChange(of: reading.aloud) {
            guard let from = reading.aloud else { return }
            reading.aloud = nil
            quiet = true
            player.read(reading, at: from) { reader.say($0) }
        }
        .onChange(of: reading.asking) { if reading.asking != nil { panel = .ask } }
        .onChange(of: reading.ended, initial: true) {
            guard reading.ended else { return }
            reader.bookEnded = reading.book.id
            Sitting.bookDone(reading.book.id)
        }
        .onChange(of: phase) {
            reading.inView(phase == .active)
            if phase == .active { listening?.back() }
        }
        .onChange(of: listening?.problem) { if let problem = listening?.problem { reader.say("Not read aloud. \(problem)") } }
        .onAppear {
            player.shown(.book(reading.book.id))
            reading.onScreen = true
            listening?.back()
        }
        .onDisappear {
            player.left(.book(reading.book.id))
            reading.onScreen = false
            Task { await reading.close() }
        }
        .offersVoices(for: .book(reading.book.id), theme: theme)
    }

    // MARK: Pages

    private let above: CGFloat = 52, below: CGFloat = 46

    private func pages(_ room: CGSize) -> some View {
        let kept = look.book
        // Two pages side by side where there is room for them, as on the web. Upright, even a
        // large iPad is one page.
        let two = kept.layout == .pages && room.width >= 900 && room.width > room.height
        let gap: CGFloat = 72
        let most = two ? 2 * kept.column + gap : kept.column
        let margin = room.width > 700 ? 60 : kept.margin
        let width = min(room.width - 2 * margin, most)
        let page = CGSize(width: (two ? (width - gap) / 2 : width).rounded(.down), height: (room.height - above - below).rounded(.down))
        return Group {
            if kept.layout == .pages {
                BookPager(reading: reading, version: reading.version, margin: ((room.width - width) / 2).rounded(), gap: gap, accent: UIColor(theme.accent)) { tap in
                    switch tap {
                    case .middle: withAnimation(.easeOut(duration: 0.16)) { quiet.toggle() }
                    case .back: turn(-1)
                    case .on: turn(1)
                    }
                } turned: {
                    withAnimation(.easeOut(duration: 0.16)) { quiet = true }
                }
                .frame(width: room.width, height: page.height)
                .padding(.top, above)
                .padding(.bottom, below)
            } else {
                BookScroll(reading: reading, version: reading.version, accent: UIColor(theme.accent), margin: max(margin, (room.width - width) / 2), tapped: { withAnimation(.easeOut(duration: 0.16)) { quiet.toggle() } }, atEnd: $atEnd)
                    .overlay(alignment: .bottom) { if atEnd { ways } }
            }
        }
        .frame(width: room.width, height: room.height, alignment: .top)
        .onChange(of: [page.width, page.height, two ? 2 : 1], initial: true) { fit(page, two) }
        .onChange(of: look.book) { fit(page, two) }
        .onChange(of: type) { fit(page, two) }
    }

    private func fit(_ page: CGSize, _ two: Bool) {
        reading.fit(page, across: two ? 2 : 1, look: look.book, theme: look.page, ground: "\(look.book.ground) \(look.light) \(look.accent) \(type)")
    }

    /// From a panel to a page, which is then seen whole.
    private func away() {
        panel = nil
        quiet = true
    }

    private func turn(_ by: Int) {
        withAnimation(.easeOut(duration: 0.16)) { quiet = true }
        reading.turn(by)
    }

    /// The web app's keys, for a keyboard: they are nowhere to be seen, and pressed by it alone.
    private var keys: some View {
        Group {
            Button("Next page") { turn(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Next page") { turn(1) }.keyboardShortcut(.space, modifiers: [])
            Button("Previous page") { turn(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// From one part to the next, where the book is scrolled.
    private var ways: some View {
        HStack(spacing: 12) {
            if reading.leaf.part > 0 { Button("Previous") { reading.go(part: reading.leaf.part - 1) }.buttonStyle(MunimButton(quiet: true)) }
            if reading.leaf.part + 1 < reading.book.parts.count { Button("Go on") { reading.go(part: reading.leaf.part + 1) }.buttonStyle(MunimButton()) }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, quiet ? 24 : 164)
        .frame(maxWidth: 520)
    }

    // MARK: Reading aloud

    private var listening: Listening? { player.listening(to: .book(reading.book.id)) }

    private func listen() {
        guard listening == nil else { return panel = .player }
        player.read(reading) { reader.say($0) }
    }

    // MARK: Bars

    private var measures: [String] {
        let (from, letters) = (reading.seen.lowerBound, reading.book.letters)
        return ["\(BookMeasure.time(reading.chapter.end - from)) left in chapter", "\(BookMeasure.time(letters - from)) left in book", BookMeasure.percent(from, of: letters)]
    }

    private var place: String {
        "Page \(BookMeasure.page(at: reading.seen.lowerBound)) of \(BookMeasure.pages(in: reading.book.letters)) · \(measures[foot % measures.count])"
    }

    /// With the bars away: the chapter above the page and the place under it, small.
    private var running: some View {
        VStack {
            Text(reading.chapter.title).lineLimit(1).padding(.top, 18)
            Spacer()
            // What stands in the margin instead would let its ends be seen.
            if listening == nil, reading.back == nil, !reading.ended || reading.goesOn { Text(place).padding(.bottom, 12) }
        }
        .font(.meta(12.5))
        .foregroundStyle(theme.mute)
        .padding(.horizontal, 48)
        .overlay(alignment: .topTrailing) {
            if reading.bookmark != nil { Image(systemName: "bookmark.fill").foregroundStyle(theme.accent).padding(.trailing, 22).padding(.top, 12).accessibilityLabel("Bookmarked") }
        }
        .allowsHitTesting(false)
    }

    private var bars: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !phone { closing }
                VStack(spacing: 0) {
                    Text(reading.book.title).font(.sans(16, .semibold)).lineLimit(1)
                    if !reading.chapter.title.isEmpty { Text(reading.chapter.title).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1) }
                }
                .frame(maxWidth: .infinity)
                if !phone { marking }
            }
            .padding(.horizontal, 8)
            .frame(height: 50)
            .background(theme.panel.ignoresSafeArea(edges: .top))
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
            Spacer()
            Group {
                if reading.ended, !reading.goesOn { sitting } else if let back = reading.back { wayBack(back) }
            }
            .padding(.bottom, 12)
            lower
        }
        .transition(.opacity)
    }

    private var sitting: some View {
        HStack(spacing: 0) {
            Button("That was your sitting. Back to Today", action: close).padding(.horizontal, 16).frame(minHeight: 44)
            Rectangle().fill(theme.line).frame(width: 1, height: 44)
            Button("Keep reading", systemImage: "xmark") { reading.goesOn = true }.labelStyle(.iconOnly).frame(width: 48, height: 44)
        }
        .font(.sans(14.5, .semibold))
        .foregroundStyle(theme.ink)
        .background(theme.card, in: .capsule)
        .overlay(Capsule().strokeBorder(theme.dim))
    }

    private func wayBack(_ back: Int) -> some View {
        HStack(spacing: 0) {
            Button("Back to page \(BookMeasure.page(at: back))") { reading.goBack() }.padding(.horizontal, 16).frame(minHeight: 44)
            Rectangle().fill(theme.line).frame(width: 1, height: 44)
            Button("Stay here", systemImage: "xmark") { reading.back = nil }.labelStyle(.iconOnly).frame(width: 48, height: 44)
        }
        .font(.sans(14.5, .semibold))
        .foregroundStyle(theme.ink)
        .background(theme.card, in: .capsule)
        .overlay(Capsule().strokeBorder(theme.dim))
    }

    /// On an iPhone these two are beside the page's number, where a thumb reaches them (owner's
    /// choice, 2026-12-29); an iPad has them in the corners at the top.
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var closing: some View {
        Button(action: close) { Label("Close the book", systemImage: "chevron.left").labelStyle(.iconOnly).font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44).contentShape(.rect) }
    }

    private var marking: some View {
        Button { Task { await reading.toggleBookmark() } } label: {
            Label(reading.bookmark == nil ? "Bookmark" : "Bookmarked", systemImage: reading.bookmark == nil ? "bookmark" : "bookmark.fill")
                .labelStyle(.iconOnly).font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44).contentShape(.rect)
        }
    }

    private var lower: some View {
        VStack(spacing: 2) {
            // Pause does not go when the bars come.
            if let listening { ListenFoot(listening: listening) { panel = .player }.padding(.horizontal, 8) }
            Slider(value: Binding(get: { held ?? Double(reading.seen.lowerBound) }, set: { held = $0 }), in: 0...Double(max(1, reading.book.letters))) { holding in
                guard !holding, let to = held else { return }
                held = nil
                reading.jump(to: Int(to))
            }
            .accessibilityLabel("Place in the book")
            .accessibilityValue(place)
            .padding(.horizontal, 16)
            HStack(spacing: 0) {
                if phone { closing }
                Button { foot += 1 } label: {
                    Text(held.map { "Page \(BookMeasure.page(at: Int($0)))" } ?? place).font(.meta(13)).foregroundStyle(theme.mute).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: phone ? 44 : 30).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows another measure")
                if phone { marking }
            }
            .padding(.horizontal, 8)
            HStack(spacing: 0) {
                tool("Contents", "list.bullet", .contents)
                tool("Highlights", "highlighter", .highlights)
                tool("Search", "magnifyingglass", .search)
                tool("Ask", "sparkles", .ask)
                tool("Text", "textformat.size", .text)
                // Under the thumb, for starting it on a walk (owner's choice, 2026-12-29).
                Button { listen() } label: { face("Listen", "headphones") }
                    .accessibilityLabel(listening == nil ? "Read aloud" : "Player")
                    .foregroundStyle(theme.accent)
            }
            .frame(maxWidth: 520)
        }
        .padding(.top, 8)
        .background(theme.panel.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func tool(_ name: String, _ picture: String, _ opens: Panel) -> some View {
        Button { panel = opens } label: { face(name, picture) }.foregroundStyle(opens == .ask ? theme.ai : theme.ink)
    }

    private func face(_ name: String, _ picture: String) -> some View {
        Label(name, systemImage: picture).labelStyle(Stacked(even: true)).font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect)
    }
}

/// The head of a panel over an open book.
struct BookPanelHead: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    var done = "Done"

    var body: some View {
        HStack {
            Text(title).font(.sans(20, .semibold, relativeTo: .title3)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(done) { dismiss() }.font(.sans(16, .semibold)).frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }
}

/// The book's chapters, and the pages the owner marked.
struct BookContents: View {
    @Environment(\.theme) private var theme
    let reading: BookReading
    let gone: () -> Void
    @State private var marks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BookPanelHead(title: marks ? "Bookmarks" : "Contents")
            HStack(spacing: 8) {
                Chip(title: "Contents", on: !marks) { marks = false }
                Chip(title: "Bookmarks \(reading.book.bookmarks.count)", on: marks) { marks = true }
            }
            .padding(.horizontal, 20)
            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if marks {
                            if reading.book.bookmarks.isEmpty { Quiet("No bookmarks yet. The bookmark \(UIDevice.current.userInterfaceIdiom == .phone ? "beside the page number" : "at the top right") of an open book makes one.") }
                            ForEach(reading.book.bookmarks, id: \.id) { mark in line(mark.words, at: mark.at) }
                        } else {
                            let here = reading.book.contents.lastIndex { $0.at <= reading.seen.lowerBound }
                            if reading.book.contents.isEmpty { Quiet("This book has no table of contents.") }
                            ForEach(Array(reading.book.contents.enumerated()), id: \.offset) { n, chapter in
                                line(chapter.text, at: chapter.at, depth: chapter.depth, here: n == here).id(n)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .onAppear { list.scrollTo(reading.book.contents.lastIndex { $0.at <= reading.seen.lowerBound }, anchor: .center) }
            }
        }
    }

    private func line(_ words: String, at: Int, depth: Int = 0, here: Bool = false) -> some View {
        Button {
            gone()
            reading.jump(to: at)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(words).font(.sans(16, here ? .semibold : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("\(BookMeasure.page(at: at))").font(.meta(13)).foregroundStyle(theme.mute)
            }
            .foregroundStyle(here ? theme.accent : theme.ink)
            .padding(.leading, CGFloat(depth) * 16)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(here ? .isSelected : [])
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 0.5) }
    }
}

/// Words looked for in the whole book, on the server.
struct BookSearch: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let reading: BookReading
    let gone: () -> Void
    @State private var typed = ""
    @State private var hits: [Api.BookFound]?
    @State private var wrong: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookPanelHead(title: "Search this book")
            TextField("Words in the book", text: $typed)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .modifier(MunimField(focused: typing))
                .padding(.horizontal, 20)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let wrong { StatusLine(text: wrong, bad: true).padding(.vertical, 10) }
                    if let hits {
                        Text(hits.isEmpty ? "Nothing in this book has those words." : hits.count >= 200 ? "The first 200 places" : hits.count == 1 ? "1 place" : "\(hits.count) places")
                            .font(.meta(13)).foregroundStyle(theme.mute).padding(.vertical, 8)
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in row(hit) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .onAppear { typing = true }
        .task(id: typed) {
            let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard words.count >= 3 else { return hits = nil }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            wrong = nil
            await reader.call(or: { wrong = $0 }) { hits = try await $0.readerBookApiSearchBook(path: .init(bookId: reading.book.id), query: .init(q: words)).ok.body.json }
        }
    }

    private func row(_ hit: Api.BookFound) -> some View {
        Button {
            gone()
            // `at` is where its unit's words begin to be counted, with the hit's own start added.
            reading.jump(to: hit.at, found: hit.at..<(hit.at + hit.end - hit.start))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Text(hit.before))\(Text(hit.words).bold().foregroundStyle(theme.accent))\(Text(hit.after))").font(.sans(15)).lineLimit(3).multilineTextAlignment(.leading)
                Text(["Page \(BookMeasure.page(at: hit.at))", hit.chapter].filter { !$0.isEmpty }.joined(separator: " · ")).font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 0.5) }
    }
}

/// How a book's pages are set. Each choice is seen at once in the page behind the sheet.
struct BookTextSettings: View {
    @Environment(\.theme) private var theme
    @Environment(Look.self) private var look

    var body: some View {
        @Bindable var look = look
        VStack(alignment: .leading, spacing: 6) {
            BookPanelHead(title: "Text")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    row("Move by", $look.book.layout) { $0.rawValue.capitalized }
                    row("Font", $look.book.face) { $0.name }
                    row("Size", $look.book.size) { $0.name }
                    row("Spacing", $look.book.spacing) { $0.name }
                    row("Width", $look.book.width) { $0.name }
                    row("Page", $look.book.ground) { $0.name }
                    Text("For books. Kept on this \(thisDevice) only, on top of the text size set in iOS.").font(.meta(12)).foregroundStyle(theme.mute)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    private func row<Choice: CaseIterable & Identifiable & Equatable>(_ name: String, _ chosen: Binding<Choice>, _ says: @escaping (Choice) -> String) -> some View where Choice.AllCases: RandomAccessCollection {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.meta(13)).foregroundStyle(theme.mute)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Choice.allCases) { choice in Chip(title: says(choice), on: chosen.wrappedValue == choice) { chosen.wrappedValue = choice } }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}
