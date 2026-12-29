import SwiftUI

/// A book to open, and where.
struct BookAt: Identifiable {
    let id: Int
    let title: String
    var at: Int?
    var until: Int?
}

/// What was highlighted in the open book, with its notes, each leading to its page.
struct BookHighlights: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let reading: BookReading
    let gone: () -> Void
    @State private var noted = false
    @State private var tint: Tint?
    @State private var sharing: Shared?

    var body: some View {
        let all = reading.highlights
        let shown = all.filter { (!noted || $0.place.noted) && (tint == nil || $0.place.tint == tint) }
        VStack(alignment: .leading, spacing: 4) {
            BookPanelHead(title: "Highlights")
            if all.isEmpty {
                Quiet("No highlights in this book yet. Choose some words on a page to highlight them.").padding(.horizontal, 20)
                Spacer()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(title: "All \(all.count)", on: !noted && tint == nil) { noted = false; tint = nil }
                        Chip(title: "With a note", on: noted) { noted.toggle() }
                        TintDots(on: tint) { tint = tint == $0 ? nil : $0 }
                    }
                    .padding(.horizontal, 20)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if shown.isEmpty { Quiet("Nothing matches this filter.") }
                        ForEach(shown) { row($0) }
                        if !shown.isEmpty {
                            Button("Share as Markdown") { Task { sharing = await reader.markdown(shown.map(\.id)).map(Shared.init) } }
                                .font(.sans(15, .semibold)).foregroundStyle(theme.accent).frame(minHeight: 48)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
        .sheet(item: $sharing) { ShareSheet(file: $0.id).presentationDetents([.medium, .large]) }
    }

    private func row(_ highlight: Api.HighlightOut) -> some View {
        Button {
            gone()
            if let at = highlight.at { reading.jump(to: at) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(highlight.place.tint.tone(theme)).frame(width: 4).accessibilityLabel(highlight.place.tint.name)
                VStack(alignment: .leading, spacing: 4) {
                    Text(highlight.quote).font(.sans(15.5)).lineLimit(5)
                    if let note = highlight.note, !note.isEmpty { Text(note).font(.sans(14.5)).foregroundStyle(theme.mute) }
                    Text("Page \(BookMeasure.page(at: highlight.at ?? 0))").font(.meta(12.5)).foregroundStyle(theme.mute)
                }
                .multilineTextAlignment(.leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 0.5) }
    }
}

/// Questions about the open book, answered from passages of it by the model chosen for Ask. It is
/// used only as far as the owner has read, unless they switch that off.
struct BookAsk: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let reading: BookReading
    let gone: () -> Void
    @State private var asks: [Api.BookAskOut]?
    @State private var safe = true
    @State private var busy = false
    @State private var wrong: String?
    @State private var removing = false
    /// Words chosen on the page, to ask about, and the unit they are in.
    @State private var begun = ""
    @State private var unit: Int?

    private static let ready = ["What has happened so far?", "Who is who so far?", "Explain this page"]
    private static let general = "From general knowledge:"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BookPanelHead(title: "Ask about this book")
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let asks {
                            if asks.isEmpty { Quiet("Answers come from the book, and say on which page.") }
                            ForEach(asks, id: \.id) { exchange($0).id($0.id) }
                            ready
                            if !asks.isEmpty {
                                Button("Remove these questions") { removing = true }
                                    .font(.sans(15, .semibold)).foregroundStyle(theme.a3).frame(minHeight: 44)
                                    .confirmationDialog("Remove these questions?", isPresented: $removing, titleVisibility: .visible) {
                                        Button("Remove them", role: .destructive) { remove() }
                                    } message: { Text("Their answers go with them.") }
                            }
                        } else if wrong == nil {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                .onChange(of: asks?.last?.id) { if let last = asks?.last?.id { withAnimation { scroll.scrollTo(last, anchor: .top) } } }
            }
            foot
        }
        .task { await load() }
        .task(id: asks?.contains { $0.status == .pending }) {
            // An answer is written a little at a time.
            while !Task.isCancelled, asks?.contains(where: { $0.status == .pending }) == true {
                try? await Task.sleep(for: .milliseconds(500))
                await load()
            }
        }
        .onAppear {
            guard let passage = reading.asking else { return }
            (begun, unit) = (meaning(of: passage.quote), passage.unit)
            reading.asking = nil
        }
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $safe) {
                Text("No spoilers").font(.sans(15.5))
                Text(safe ? "Only up to page \(BookMeasure.page(at: reading.seen.upperBound)), where you are" : "The whole book may be used").font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            .tint(theme.accent)
            if let wrong { StatusLine(text: wrong, bad: true) }
            AskBar(prompt: "Ask about this book", busy: busy, begun: begun, send: ask)
            Text("Sends the passages that fit the question, about 5,000 tokens. One about the whole story sends up to 15,000.")
                .font(.meta(12)).foregroundStyle(theme.mute)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private var ready: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.ready, id: \.self) { question in
                    Button(question) { ask(question) }
                        .font(.sans(14, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.ink)
                        .padding(.horizontal, 14).frame(minHeight: 36).overlay(Capsule().strokeBorder(theme.aiLine)).frame(minHeight: 44)
                        .buttonStyle(.plain).disabled(busy)
                }
            }
        }
    }

    private func load() async {
        await reader.call(or: { wrong = $0 }) { asks = try await $0.readerBookApiListBookAsks(path: .init(bookId: reading.book.id)).ok.body.json }
    }

    private func ask(_ question: String) {
        busy = true
        wrong = nil
        // About the words it was begun with, if it still is, and otherwise about the page.
        let about = !begun.isEmpty && question.hasPrefix(begun.prefix(20)) ? unit : nil
        Task {
            defer { busy = false }
            do {
                let body = Api.BookAskIn(question: question, upto: safe ? reading.seen.upperBound : nil, unit: about ?? reading.unitShown)
                if let now = try await reader.attempt({ try await $0.readerBookApiAskBook(path: .init(bookId: reading.book.id), body: .json(body)).created.body.json }) { asks = now }
                begun = ""
            } catch { wrong = reason(error) }
        }
    }

    private func remove() {
        Task {
            await reader.call(or: { wrong = $0 }) {
                _ = try await $0.readerBookApiForgetBookAsks(path: .init(bookId: reading.book.id)).noContent
                asks = []
            }
        }
    }

    @ViewBuilder private func exchange(_ asked: Api.BookAskOut) -> some View {
        Text(asked.question).font(.sans(16)).padding(.horizontal, 14).padding(.vertical, 10)
            .background(theme.card, in: .rect(cornerRadius: 12)).frame(maxWidth: .infinity, alignment: .trailing)
        if !asked.answer.isEmpty {
            AISheet {
                HStack(spacing: 8) {
                    AIBadge()
                    Text(asked.upto.map { "From the book up to page \(BookMeasure.page(at: $0))" } ?? "From the whole book").font(.meta(12)).foregroundStyle(theme.mute)
                    if asked.status == .pending { ProgressView().controlSize(.mini) }
                }
                ForEach(Array(asked.answer.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    // The model's own knowledge cites nothing, so it stands apart from what does.
                    if line.hasPrefix(Self.general) { Rectangle().fill(theme.dim).frame(height: 0.5) }
                    Text(line).font(.sans(16)).lineSpacing(4).textSelection(.enabled)
                }
            } under: {
                if !asked.cites.isEmpty {
                    SectionLabel("From the book").padding(.top, 12)
                    ForEach(Array(asked.cites.enumerated()), id: \.offset) { n, cite in source(n + 1, cite) }
                }
            }
        } else if !asked.problem.isEmpty {
            Text(asked.problem).modifier(PlainCard())
        } else {
            HStack(spacing: 8) { ProgressView(); Text("Waiting for the answer.").foregroundStyle(theme.mute) }
        }
    }

    private func source(_ n: Int, _ cite: Api.BookCite) -> some View {
        Button {
            gone()
            reading.jump(to: cite.at, found: cite.at..<(cite.at + max(1, cite.quote.utf16.count)))
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text("\(n)").font(.meta(12, .semibold)).foregroundStyle(theme.ai).frame(width: 22, height: 22).background(theme.aiChip, in: .rect(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 2) {
                    if !cite.quote.isEmpty { Text("“\(cite.quote)”").font(.sans(15)) }
                    Text(["Page \(BookMeasure.page(at: cite.at))", cite.chapter].filter { !$0.isEmpty }.joined(separator: " · ")).font(.meta(12.5)).foregroundStyle(theme.mute)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// How long the owner reads and how much, of the book being read or of all of them (the web's
/// `YourReading`, in the design the owner chose).
struct YourReading: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    /// Opens a book where it was left.
    let open: (BookAt) -> Void
    @State private var wide = false
    /// The session that was pressed.
    @State private var told: String?

    /// As many books are listed; the figures are of all of them.
    private static let listed = 6

    var body: some View {
        if let all = reader.reading {
            let timed = all.books.filter { $0.sessions > 0 }
            if !timed.isEmpty {
                let now = all.books.first { $0.id == all.current }
                let book = wide ? nil : now
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your reading").font(.sans(17, .semibold)).accessibilityAddTraits(.isHeader)
                        if let book {
                            Button { open(BookAt(id: book.id, title: book.title)) } label: {
                                HStack(spacing: 6) {
                                    Text(book.title).font(.sans(15, .semibold)).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(theme.accent)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(book.title)")
                        }
                    }
                    if now != nil {
                        HStack(spacing: 8) {
                            Chip(title: "This book", on: !wide) { wide = false }
                            Chip(title: "All books", on: wide) { wide = true }
                        }
                        .padding(.vertical, -6)
                    }
                    if let book { strip(book, all.sessions) } else { rows(timed) }
                    figures(book, timed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(theme.panel, in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line))
            }
        }
    }

    /// The book from its first page to its last, with a piece for what each session read of it.
    private func strip(_ book: Api.BookRead, _ sessions: [Api.ReadSession]) -> some View {
        let pieces = sessions.flatMap { session in
            session.pieces.compactMap { pair -> (from: Int, to: Int, says: String, aloud: Bool)? in
                // From and to: the generator knows a pair only as a list of anything.
                let ends = pair.value.compactMap { $0 as? Int }
                guard ends.count == 2 else { return nil }
                let (from, to) = (ends[0], ends[1])
                let day = session.beganAt.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.abbreviated).day().month(.abbreviated))
                return (from, to, "\(day): \(session.aloud ? "listened to " : "")\(BookMeasure.inPages(session.letters)) in \(BookMeasure.time(minutes: Double(session.seconds) / 60)), from page \(BookMeasure.page(at: from))", session.aloud)
            }
        }
        let untold = book.at - BookMeasure.covered(pieces.map { $0.from..<max($0.from, min($0.to, book.at)) }) > BookMeasure.page
        let says = "Each piece was read in one session." + (pieces.contains(where: \.aloud) ? " What you listened to is blue." : "") + (untold ? " The paler part was not timed." : "")
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { room in
                let share = { (letters: Int) -> CGFloat in room.size.width * BookMeasure.share(letters, of: book.letters) }
                ZStack(alignment: .leading) {
                    theme.line
                    theme.accent.opacity(0.25).frame(width: share(book.at))
                    ForEach(pieces.indices, id: \.self) { n in
                        let long: CGFloat = share(pieces[n].to - pieces[n].from) - 2
                        (pieces[n].aloud ? theme.a2 : theme.accent).frame(width: max(2, long)).offset(x: share(pieces[n].from))
                    }
                }
                .contentShape(.rect)
                .onTapGesture { at in
                    let letters = Int(at.x / max(1, room.size.width) * CGFloat(book.letters))
                    func away(_ n: Int) -> Int { abs((pieces[n].from + pieces[n].to) / 2 - letters) }
                    told = pieces.indices.min { away($0) < away($1) }.map { pieces[$0].says }
                }
            }
            .frame(height: 44)
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sessions")
            .accessibilityValue(pieces.map(\.says).joined(separator: ". "))
            Text(told ?? says).font(.meta(12.5)).foregroundStyle(theme.mute)
        }
    }

    private func rows(_ books: [Api.BookRead]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(books.prefix(Self.listed), id: \.id) { book in
                Button { open(BookAt(id: book.id, title: book.title)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(book.title).font(.sans(15)).foregroundStyle(theme.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(BookMeasure.time(minutes: Double(book.seconds + book.listened) / 60)), \(book.sessions) \(book.sessions == 1 ? "session" : "sessions")").font(.meta(12.5)).foregroundStyle(theme.mute)
                        }
                        BookProgress(at: book.shelf == .done ? book.letters : book.at, letters: book.letters, bare: true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the book")
            }
            if books.count > Self.listed { Text("The \(Self.listed) read last. The figures are of all \(books.count).").font(.meta(12.5)).foregroundStyle(theme.mute) }
        }
    }

    private func figures(_ book: Api.BookRead?, _ timed: [Api.BookRead]) -> some View {
        let (seconds, read, sessions) = book.map { ($0.seconds, $0.read, $0.sessions) } ?? timed.reduce((0, 0, 0)) { ($0.0 + $1.seconds, $0.1 + $1.read, $0.2 + $1.sessions) }
        let (listened, heard, plain) = book.map { ($0.listened, $0.heard, $0.plain) } ?? timed.reduce((0, 0, 0)) { ($0.0 + $1.listened, $0.1 + $1.heard, $0.2 + $1.plain) }
        // Told once there is a page to tell it from.
        let pace = read >= BookMeasure.page && seconds > 0 ? Double(read) / Double(BookMeasure.page) / (Double(seconds) / 60) : nil
        let length = book.map { "\(min(BookMeasure.page(at: $0.at), BookMeasure.pages(in: $0.letters))) of \(BookMeasure.pages(in: $0.letters)) pages" }
            ?? "\(BookMeasure.inPages(read + heard)) in \(timed.count) \(timed.count == 1 ? "book" : "books")"
        let all: [(String, String?)] = [
            ("Time read", seconds == 0 ? "None yet" : BookMeasure.time(minutes: Double(seconds) / 60)), ("Length", length),
            ("Time listened", listened == 0 ? nil : BookMeasure.time(minutes: Double(listened) / 60)),
            ("Usual speed", listened == 0 ? nil : ((Double(plain) / Double(listened) * 20).rounded() / 20).times),
            ("Saved by speed", plain - listened < 60 ? nil : BookMeasure.time(minutes: Double(plain - listened) / 60)),
            ("Pages a minute", pace.map { String(format: "%.1f", $0) }), ("Sessions", "\(sessions)"),
            ("Average session", sessions == 0 ? nil : BookMeasure.time(minutes: Double(seconds + listened) / 60 / Double(sessions))),
            ("Left at your pace", book.flatMap { book in pace.map { BookMeasure.time(minutes: Double(book.letters - book.at) / Double(BookMeasure.page) / $0) } }),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 10) {
            ForEach(all.filter { $0.1 != nil }, id: \.0) { name, value in
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.meta(12.5)).foregroundStyle(theme.mute)
                    Text(value ?? "").font(.sans(15.5, .semibold))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension BookMeasure {
    /// How many pages so many letters are. What was read is never told as none.
    static func inPages(_ letters: Int) -> String {
        let pages = max(1, Int((Double(letters) / Double(page)).rounded()))
        return "\(pages.formatted(.number.locale(Locale(identifier: "en_US")))) \(pages == 1 ? "page" : "pages")"
    }

    /// How many letters some pieces cover, with what is in two of them counted once.
    static func covered(_ pieces: [Range<Int>]) -> Int {
        var (sum, upto) = (0, 0)
        for piece in pieces.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            sum += max(0, piece.upperBound - max(piece.lowerBound, upto))
            upto = max(upto, piece.upperBound)
        }
        return sum
    }
}
