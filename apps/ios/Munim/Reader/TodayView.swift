import SwiftUI

/// Where a day starts: how long the owner has and what fits in it, the morning's digest and what
/// it drew on, what is new, and what they keep (owner's choice, 2026-12-27).
struct TodayView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    @Environment(Session.self) private var session
    @State private var path = NavigationPath()
    /// Kept on this device, so that it is as it was left. What comes in meanwhile never changes it.
    @State private var sitting: Sitting?
    /// Which of the day's highlights is shown.
    @State private var shown = 0
    @State private var settings = false
    /// A book opened from here, and one that came by mail whose details are shown.
    @State private var opened: BookAt?
    @State private var came: Api.BookOut?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    checked
                    stretch
                    going
                    if pad != nil {
                        HStack(alignment: .top, spacing: 16) {
                            fresh.frame(maxWidth: .infinity)
                            digest.frame(maxWidth: .infinity)
                        }
                        YourReading { opened = $0 }
                        HStack(alignment: .top, spacing: 16) {
                            later.boxed().frame(maxWidth: .infinity)
                            watches.boxed().frame(maxWidth: .infinity)
                            highlights.boxed().frame(maxWidth: .infinity)
                        }
                    } else {
                        YourReading { opened = $0 }
                        digest
                        fresh
                        later
                        watches
                        highlights
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            // On an iPhone the button for Settings takes the date's place, and the date stands
            // under the title (owner's choice, 2026-12-27). An iPad has Settings in its sidebar.
            .screenHeader("Today") {
                if pad == nil {
                    Button("Settings", systemImage: "slider.horizontal.3") { settings = true }
                        .labelStyle(.iconOnly)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                } else {
                    date
                }
            } below: {
                if pad == nil { date.padding(.horizontal, 16).padding(.top, -10) }
            }
            .sheet(isPresented: $settings) { SettingsView().modifier(Everywhere()) }
            .sheet(item: $came) { BookDetails(id: $0.id, title: $0.title) { opened = BookAt(id: $0.id, title: $0.title) }.modifier(Everywhere()) }
            .fullScreenCover(item: $opened) { BookScreen(id: $0.id, title: $0.title, at: $0.at, until: $0.until) }
            .onChange(of: opened == nil) {
                guard opened == nil else { return }
                sit()
                Task { await loadBooks() }
            }
            .refreshable { await load() }
            // Read again when the app is come back to: the day has moved on meanwhile.
            .task(id: session.returns) { await load() }
            .readerPlaces($path)
            .onChange(of: Push.shared.leads, initial: true) { follow() }
        }
    }

    private func loadBooks() async {
        async let books: Void = reader.loadBooks()
        async let read: Void = reader.loadReading()
        _ = await (books, read)
    }

    /// What came by mail in the last day and was not begun yet.
    private var mailed: [Api.BookOut] {
        (reader.books ?? []).filter { $0.mailed && $0.shelf == .want && $0.addedAt > .now.addingTimeInterval(-86400) }
    }

    private var date: some View {
        Text(Date.now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide)))
            .font(.meta(12))
            .foregroundStyle(theme.mute)
    }

    /// Goes where a notification that was tapped leads.
    private func follow() {
        switch Push.shared.leads {
        case .item(let id): path = NavigationPath([Opened(id: id)])
        case .digest: path = NavigationPath([Place.digest])
        case .several, nil: return
        }
        Push.shared.leads = nil
    }

    private func load() async {
        async let items: Void = reader.load(Reader.Query())
        async let queue: Void = reader.load(Reader.Query(show: .later))
        async let begun: Void = reader.load(TodayView.unfinished)
        async let digests: Void = reader.loadDigests()
        async let watches: Void = reader.loadWatches()
        async let highlights: Void = reader.loadTodaysHighlights()
        async let counts: Void = reader.loadCounts()
        async let checked: Void = reader.loadChecked()
        async let books: Void = loadBooks()
        // The sitting is drawn once what it is made of is here, and waits for nothing else.
        _ = await (items, queue, begun, books)
        sit()
        async let going: Void = reader.load(Reader.begun)
        _ = await (going, digests, watches, highlights, counts, checked)
    }

    // MARK: The sitting

    /// Every item the sitting may be filled with or holds, and them in the order of choice. Nil
    /// until the lists are here.
    private var offer: (items: [Int: Api.ItemOut], pieces: [Piece])? {
        guard let recent, let queue = reader.lists[Reader.Query(show: .later)], let begun = reader.lists[TodayView.unfinished] else { return nil }
        let items = Dictionary((begun + recent + queue).filter { !Piece($0).onAir }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pieces = Sitting.choices(begun: begun.map(Piece.init), fresh: recent.map(Piece.init), later: queue.map(Piece.init))
        return (items, pieces.filter { items[$0.id]?.unread == true || $0.begun })
    }

    /// Takes up the day's sitting, or makes it. One already made for today stays as it is.
    private func sit() {
        guard let offer else { return }
        let today = dayWritten()
        // Read again where it is kept: the open book notes there that its part was read.
        var now = Sitting.kept(for: today)
        if let sitting, sitting.day == today, !sitting.plan.isEmpty || sitting.book != nil {
            if let part = sitting.book, (now.book?.id == part.id && now.book?.done == true) || reader.bookEnded == part.id { self.sitting?.book?.done = true }
            return
        }
        if now.book == nil, !now.plan.contains(where: { offer.items[$0] != nil }) { now = now.lasting(now.minutes, offer.pieces, book: reader.bookSitting) }
        sitting = now
    }

    private func keep(_ now: Sitting) {
        sitting = now
        now.keep()
    }

    @ViewBuilder private var stretch: some View {
        if let sitting, let offer {
            let items = sitting.plan.compactMap { offer.items[$0] }
            // It may have been taken off the shelf since.
            let book = sitting.book.flatMap { part in reader.books?.first { $0.id == part.id } }
            let more = offer.pieces.contains { !sitting.plan.contains($0.id) && !sitting.opened.contains($0.id) }
            if items.isEmpty, !more, book == nil {
                // A new install has nothing at all yet, and says where things come from.
                Quiet(reader.counts?.stream == 0 ? "Nothing here yet. Switch on a source or add a feed, in your Munim in a browser." : "Nothing is waiting. New items show up here as they come in.")
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .background(theme.panel, in: .rect(cornerRadius: 20))
            } else {
                StretchView(
                    sitting: sitting, items: items.map { part($0, of: sitting) } + [book].compactMap { $0 }.map { part($0, of: sitting) }, more: more, across: pad != nil,
                    last: { keep(sitting.lasting($0, offer.pieces, book: reader.bookSitting)) },
                    swap: { id in
                        // What was opened may be swapped too, so it counts for the room it takes.
                        let there = items.map(Piece.init).filter { one in !offer.pieces.contains { $0.id == one.id } }
                        if id < 0 {
                            keep(sitting.withoutBook(offer.pieces + there))
                            return true
                        }
                        guard let next = sitting.swapping(id, offer.pieces + there) else { return false }
                        keep(next)
                        return true
                    },
                    shuffle: { keep(sitting.shuffled(offer.pieces, book: reader.bookSitting)) },
                    open: { id in
                        if id < 0 {
                            // Kept as it is, so that what is read of it is known afterwards.
                            keep(sitting)
                            if let book { opened = BookAt(id: book.id, title: book.title, until: sitting.book?.to) }
                            return
                        }
                        var now = sitting
                        if !now.opened.contains(id) { now.opened.append(id) }
                        keep(now)
                        path.append(Opened(id: id))
                    }
                )
            }
        } else if let problem = reader.problems[Reader.Query()] {
            Quiet(problem, bad: true)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 340)
        }
    }

    private func part(_ item: Api.ItemOut, of sitting: Sitting) -> StretchPart {
        let piece = Piece(item)
        // Opened from here, or read elsewhere meanwhile.
        let done = sitting.opened.contains(item.id) || !(item.unread || piece.begun)
        let why = if done { "Opened" } else if piece.begun { "You are \(Int((item.progress * 100).rounded()))% through" } else if item.replies > 0 {
            "\(item.replies.formatted(.number.locale(Locale(identifier: "en_US")))) \(item.replies == 1 ? "reply" : "replies")"
        } else { item.laterAt == nil ? "New" : "In Read later" }
        return StretchPart(id: item.id, title: item.title, takes: piece.takes, why: why, done: done, progress: piece.begun ? item.progress : nil, left: piece.begun) {
            AnyView(StandIn(picture: item.picture, source: item.source.rawValue, icon: item.icon, at: $0))
        }
    }

    /// The part of the book, which is last. Its cover is drawn without its words: they are on it already.
    private func part(_ book: Api.BookOut, of sitting: Sitting) -> StretchPart {
        let part = sitting.book
        let (from, to) = (part?.from ?? 0, part?.to ?? 0)
        let read = part?.done == true || book.shelf == .done || book.at >= to
        let why = read ? "Read" : book.at > from ? "\(BookMeasure.time(to - book.at)) to go" : part?.says ?? ""
        return StretchPart(id: -book.id, title: book.title, takes: part?.minutes ?? 0, why: why, done: read, progress: BookMeasure.share(book.at, of: book.letters)) { _ in
            AnyView(theme.card.overlay {
                if let src = book.cover, let url = URL(string: src, relativeTo: session.server) {
                    AsyncImage(url: url.absoluteURL) { $0.resizable().scaledToFill() } placeholder: { theme.card }
                } else {
                    Image(systemName: "book").font(.system(size: 26)).foregroundStyle(theme.mute)
                }
            }.clipped())
        }
    }

    private static let unfinished = Reader.Query(show: .started, limit: 4)

    /// What was published in the last day.
    private var recent: [Api.ItemOut]? {
        reader.lists[Reader.Query()]?.filter { $0.publishedAt > Date.now.addingTimeInterval(-86400) }
    }

    /// When a source was last checked, and whether the last look at any went wrong: the way to
    /// the activity log.
    @ViewBuilder private var checked: some View {
        if let checked = reader.checked {
            PlaceLink(place: .activity) {
                HStack(spacing: 8) {
                    Circle().fill(checked.problems > 0 ? theme.a3 : theme.ok).frame(width: 7, height: 7)
                    Text("Last checked \(age(of: checked.at)) ago" + (checked.problems == 0 ? "" : " · \(checked.problems) \(checked.problems == 1 ? "source has" : "sources have") a problem"))
                        .font(.meta(12))
                        .foregroundStyle(theme.mute)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    /// The morning's digest: what a model wrote, so it is marked and tinted as that. Under it, the
    /// items it says it drew on, each once, to open from here.
    @ViewBuilder private var digest: some View {
        let picks = picked(reader.digests?.daily?.sections.flatMap(\.cites) ?? [])
        if let lead = reader.digests?.daily?.lead, !lead.isEmpty {
            AISheet { opening(lead, ai: true) } under: {
                if !picks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel("Drawn from")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: pad == nil ? 2 : 4), alignment: .leading, spacing: 12) {
                            ForEach(picks, id: \.id) { pick in
                                NavigationLink(value: Opened(id: pick.id)) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        StandIn(picture: pick.cite.thumb, source: pick.cite.source.rawValue, icon: pick.cite.siteIcon ?? pick.cite.icon)
                                            .aspectRatio(16 / 9, contentMode: .fit)
                                            .clipShape(.rect(cornerRadius: 8))
                                        Text(pick.cite.title).font(.sans(13.5, relativeTo: .footnote)).lineLimit(2).multilineTextAlignment(.leading)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        } else {
            opening(reader.digests.map { $0.daily?.problem ?? ($0.on ? Empty.digest : "Digest is off. Switch it on under Digest.") }, ai: false)
                .modifier(PlainCard())
        }
    }

    private func opening(_ words: String?, ai: Bool) -> some View {
        PlaceLink(place: .digest) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if ai { AIBadge() }
                    // Said as this morning's only if it is today's.
                    Text(reader.digests?.daily.map { $0.day == dayWritten() } == false ? "The last digest" : "This morning's digest")
                        .font(.sans(16, .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.dim)
                }
                if let words {
                    Text(words)
                        .font(.sans(15, relativeTo: .subheadline))
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The items a digest cites, each once, the first four.
    private func picked(_ cites: [Api.DigestCite]) -> [(id: Int, cite: Api.DigestCite)] {
        var seen = Set<Int>()
        return Array(cites.compactMap { cite in cite.itemId.flatMap { seen.insert($0).inserted ? ($0, cite) : nil } }.prefix(4))
    }

    /// What is new and not in the sitting, by its picture, the most discussed first.
    private var fresh: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "New since yesterday")
            if let recent {
                let others = recent
                    // What is queued stands in its own list.
                    .filter { $0.unread && $0.laterAt == nil && sitting?.plan.contains($0.id) != true }
                    .sorted { ($0.replies, $0.picture == nil ? 0 : 1) > ($1.replies, $1.picture == nil ? 0 : 1) }
                    .prefix(pad == nil ? 6 : 4)
                if others.isEmpty, mailed.isEmpty {
                    Quiet(recent.isEmpty ? Empty.newItems : "All of it is in your sitting, or read.")
                } else if pad == nil {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(mailed) { tile($0).frame(width: 240) }
                            ForEach(Array(others)) { tile($0).frame(width: 240) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 2), spacing: 16) {
                        ForEach(mailed) { tile($0) }
                        ForEach(Array(others)) { tile($0) }
                    }
                }
            } else if let problem = reader.problems[Reader.Query()] {
                Quiet(problem, bad: true)
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    private func tile(_ book: Api.BookOut) -> some View {
        Button { came = book } label: {
            VStack(alignment: .leading, spacing: 6) {
                theme.panel.aspectRatio(16 / 9, contentMode: .fit).overlay { BookCover(title: "", author: "", src: book.cover, width: 76) }.clipShape(.rect(cornerRadius: 14))
                Text(book.title).font(.sans(15.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text([book.author, "by mail"].filter { !$0.isEmpty }.joined(separator: " · ")).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ item: Api.ItemOut) -> some View {
        NavigationLink(value: Opened(id: item.id)) {
            VStack(alignment: .leading, spacing: 6) {
                StandIn(picture: item.picture, source: item.source.rawValue, icon: item.icon)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) {
                        Text(Piece(item).time).font(.meta(12.5)).padding(.horizontal, 8).padding(.vertical, 2).background(theme.scrim, in: .capsule).padding(8)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                Text(item.title).font(.sans(15.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.origin, item.replies > 0 ? "\(item.replies) \(item.replies == 1 ? "reply" : "replies")" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(item.laterAt == nil ? "Read later" : "Remove from Read later", systemImage: "clock") {
                Task { await reader.change(item.id, later: item.laterAt == nil) }
            }
        }
    }

    /// The watches that matched something this week.
    private var watches: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Watches", more: "All watches", place: .watches)
            if let all = reader.watches?.watches {
                let matched = all.filter { $0.on && $0.week > 0 }.prefix(4)
                if matched.isEmpty { Quiet(Empty.matches) }
                ForEach(Array(matched)) { watch in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(watch.name).font(.sans(16, .semibold))
                        Text("\(watch.week) new").font(.meta(12.5)).foregroundStyle(theme.accent)
                        Spacer()
                        if let last = watch.last {
                            Text("\(age(of: last)) ago").font(.meta(12.5)).foregroundStyle(theme.mute)
                        }
                    }
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                    // Its newest matches, to open from here. Only one a model judged is marked as its work.
                    ForEach(Array((reader.watches?.matches ?? []).filter { $0.watch == watch.name }.prefix(2).enumerated()), id: \.offset) { _, match in
                        NavigationLink(value: Opened(id: match.itemId)) {
                            HStack(spacing: 10) {
                                SourceTag(source: match.source.rawValue, icon: match.icon, size: 20).frame(width: 26, alignment: .leading)
                                Text(match.title).font(.sans(15)).foregroundStyle(theme.mute).lineLimit(1)
                                Spacer(minLength: 0)
                                if match.judged { AIBadge() }
                            }
                            .frame(minHeight: 40)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    /// The last four begun, beside the way to all of them. Nothing where nothing is.
    @ViewBuilder private var going: some View {
        if let begun = reader.begun, !begun.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionHead(title: "Continue reading", more: "See all", place: .begun)
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(begun.prefix(4)) { one in
                            Button {
                                switch one.what {
                                case .item(let item): path.append(Opened(id: item.id))
                                case .book(let book): opened = BookAt(id: book.id, title: book.title)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(one.title).font(.sans(16, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    BegunLeft(one: one)
                                }
                                .padding(14)
                                .frame(width: 220, height: 104, alignment: .topLeading)
                                .background(theme.panel, in: .rect(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    private var later: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Also in Read later", more: "Open queue", place: .later)
            if let queue = reader.lists[Reader.Query(show: .later)] {
                // What is in the sitting already does not stand here as well.
                let others = queue.filter { sitting?.plan.contains($0.id) != true }
                if others.isEmpty { Quiet(queue.isEmpty ? Empty.later : "All of it is in your sitting.") }
                ForEach(others.prefix(4)) { item in
                    NavigationLink(value: Opened(id: item.id)) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            SourceTag(source: item.source.rawValue, icon: item.icon, size: 20)
                                .frame(width: 22, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 13 }
                            Text(item.title).font(.sans(16)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(started(minutes: item.minutes, video: item.media == .video, progress: item.progress) ? "\(minutesLeft(minutes: item.minutes, progress: item.progress)) min left" : Piece(item).time)
                                .font(.meta(12.5))
                                .foregroundStyle(theme.mute)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "From your highlights", more: "All highlights", place: .highlights)
            if let all = reader.todaysHighlights {
                if all.isEmpty { Quiet(Empty.highlights) }
                // One at a time, of the day's three.
                ForEach(all.isEmpty ? [] : [all[shown % all.count]]) { highlight in
                    let said = VStack(alignment: .leading, spacing: 6) {
                        QuoteMarked(place: highlight.place, size: 15.5)
                        HStack(spacing: 6) {
                            if highlight.source == nil, highlight.bookId == nil { AIBadge() }
                            Text("\(highlight.title) · \(highlight.origin)").font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                    // An item's highlight opens the item at it; an answer's has no such place yet.
                    Group {
                        if let item = highlight.itemId {
                            NavigationLink(value: Opened(id: item, highlight: highlight.id)) { said }.buttonStyle(.plain)
                        } else if let book = highlight.bookId {
                            Button { opened = BookAt(id: book, title: highlight.title, at: highlight.at) } label: { said }.buttonStyle(.plain)
                        } else {
                            said
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
                if all.count > 1 {
                    HStack {
                        Text("\(shown % all.count + 1) of \(all.count) for today").font(.meta(12.5)).foregroundStyle(theme.mute)
                        Spacer()
                        Button("Next highlight") { shown += 1 }.font(.sans(14, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.accent).frame(minHeight: 44)
                    }
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }
}
