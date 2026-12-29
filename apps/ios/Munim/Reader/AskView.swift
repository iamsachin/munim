import SwiftUI

/// Where a question is typed: the accent-tinted bar, with Send beside it.
struct AskBar: View {
    @Environment(\.theme) private var theme
    let prompt: String
    let busy: Bool
    /// What it holds to begin with, to be gone on with.
    var begun = ""
    let send: (String) -> Void
    @State private var question = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField(prompt, text: $question, axis: .vertical)
                .lineLimit(1...4)
                .font(.sans(16))
                .focused($typing)
                .submitLabel(.send)
                .onSubmit(submit)
                .accessibilityLabel(prompt)
            Button("Send", systemImage: "arrow.up", action: submit)
                .labelStyle(.iconOnly)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.ai)
                .frame(width: 44, height: 44)
                .background(theme.aiChip, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.aiLine))
                .opacity(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .disabled(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // The keyboard has a key of the same name: this says which is the bar's own.
                .accessibilityIdentifier("send-question")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 50)
        .background(theme.bg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.dim))
        .onChange(of: begun, initial: true) { if !begun.isEmpty { question = begun; typing = true } }
    }

    private func submit() {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !asked.isEmpty else { return }
        question = ""
        typing = false
        send(asked)
    }
}

/// What was asked, as a list of conversations, and the place to ask something new. The
/// questions about one item are one conversation, named by the item; a question about nothing
/// in particular starts its own, named by the question.
struct AskView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var path = NavigationPath()
    @State private var scope = Reader.Scope.everything
    @State private var finds = Finds.own
    @Environment(\.pad) private var pad
    @State private var busy = false
    @State private var refused: String?

    /// The web app's own suggestions.
    private static let suggestions = ["Summarize what I saved this week", "What is new about sync protocols?"]
    private static let scopes: [(Reader.Scope, String)] = [(.everything, "Everything"), (.saved, "Saved"), (.week, "This week")]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch pad == nil ? finds : .own {
                case .own: own
                case .read: DiscoverView(switches: false) { path.append($0) }
                case .sites: SitesView()
                }
            }
            // An iPhone has no room for a tab of Discover's: it is asked for beside one's own things.
            .screenHeader("Ask") {
                EmptyView()
            } below: {
                if pad == nil {
                    HStack(spacing: 8) {
                        ForEach(Finds.allCases, id: \.self) { each in Chip(title: each.rawValue, on: finds == each) { finds = each } }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .readerPlaces($path)
        }
    }

    /// What is asked of: what the owner has, or the internet.
    private enum Finds: String, CaseIterable { case own = "Your things", read = "To read", sites = "Sites" }

    private var own: some View {
        List {
            if pad != nil {
                VStack(alignment: .leading, spacing: 12) {
                    bar
                    about
                    if let refused { StatusLine(text: refused, bad: true) }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowBackground(theme.bg)
            }

            if let asks = reader.asks {
                let groups = conversations(asks)
                if groups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel("Try")
                        ForEach(Self.suggestions, id: \.self) { suggestion in
                            Button(suggestion) { ask(suggestion) }
                                .font(.sans(15))
                                .foregroundStyle(theme.mute)
                                .padding(.horizontal, 14)
                                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
                                .buttonStyle(.plain)
                        }
                        Text("Nothing is sent to a model until you ask.").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.bg)
                }
                ForEach(groups, id: \.first?.id) { group in
                    if let first = group.first, let last = group.last {
                        Button {
                            path.append(Place.conversation(first: first.id))
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Group {
                                    if let about = first.about {
                                        SourceTag(source: about.source.rawValue, icon: about.icon)
                                    } else {
                                        AIBadge()
                                    }
                                }
                                .frame(width: 26, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 15 }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(first.about?.title ?? first.question).font(.sans(16)).foregroundStyle(theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                                    Text("\(group.count) \(group.count == 1 ? "question" : "questions") · \(age(of: last.askedAt))")
                                        .font(.meta(12))
                                        .foregroundStyle(theme.mute)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .listRowBackground(theme.bg)
                        .listRowSeparatorTint(Theme.rule)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowSeparator(.hidden).listRowBackground(theme.bg)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        // On an iPhone it is under the thumb, as in a conversation (owner's choice, 2026-12-29).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pad == nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let refused { StatusLine(text: refused, bad: true) }
                    about
                    bar
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(theme.panel)
                .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
            }
        }
        .refreshable { await reader.loadAsks() }
        .task { await reader.loadAsks() }
    }

    private var bar: some View { AskBar(prompt: "Ask across your feeds, saved items and threads", busy: busy, send: ask) }

    private var about: some View {
        HStack(spacing: 8) {
            Text("Ask about").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
            ForEach(Self.scopes, id: \.0) { each, name in
                Chip(title: name, on: scope == each) { scope = each }
            }
        }
    }

    private func ask(_ question: String) {
        busy = true
        refused = nil
        Task {
            do {
                if let made = try await reader.ask(question, scope: scope) {
                    // It is opened at once: the answer is written into it as it arrives.
                    let first = conversations(reader.asks ?? []).first { $0.contains { $0.id == made.id } }?.first
                    path.append(Place.conversation(first: first?.id ?? made.id))
                }
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}

/// One conversation: its questions in the order asked, each with its answer and what the
/// answer rests on, and the place to ask a follow-up.
struct ConversationView: View {
    enum Talk: Hashable {
        /// By its first question.
        case conversation(first: Int)
        /// The questions about one item, of which there may be none yet.
        case about(item: Int)
    }

    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let talk: Talk
    let open: (Opened) -> Void
    @State private var busy = false
    @State private var begun = ""
    @State private var refused: String?
    @Environment(\.pad) private var pad
    /// What the Pencil draws on, on an iPad: every answer of the conversation is on it.
    @State private var paper = Paper()

    private var group: [Api.AskOut] {
        conversations(reader.asks ?? []).first { group in
            switch talk {
            case .conversation(let first): group.first?.id == first
            case .about(let item): group.first?.about?.itemId == item
            }
        } ?? []
    }

    private var item: Int? {
        if case .about(let item) = talk { return item }
        return group.first?.about?.itemId
    }

    var body: some View {
        let group = group
        // About one item, which is named once above: the answers do not say again what they are from.
        let plain = group.first?.about != nil || { if case .about = talk { true } else { false } }()
        ScrollViewReader { scroll in
            ScrollView {
                paged(VStack(alignment: .leading, spacing: 14) {
                    if let about = group.first?.about ?? reader.items[item ?? -1].map(cite(of:)) {
                        Button {
                            if let id = about.itemId { open(Opened(id: id)) }
                        } label: {
                            HStack(spacing: 8) {
                                SectionLabel("About")
                                SourceTag(source: about.source.rawValue, icon: about.icon, size: 16)
                                Text(about.title).font(.sans(15)).foregroundStyle(theme.ink).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
                        }
                        .buttonStyle(.plain)
                    }
                    if group.isEmpty, reader.asks != nil {
                        // Nothing asked yet: the one suggestion the web app makes, and the reminder that asking is what costs.
                        Button("Summarize this") { ask("Summarize this") }
                            .font(.sans(15))
                            .foregroundStyle(theme.mute)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
                            .buttonStyle(.plain)
                        Quiet("Nothing is summarised automatically. A question is sent to the model you chose for Ask, and costs tokens only when asked.")
                    }
                    ForEach(group) { asked in
                        Exchange(asked: asked, plain: plain, paper: pad == nil ? nil : paper, open: open).id(asked.id)
                    }
                    if let refused { StatusLine(text: refused, bad: true) }
                })
            }
            .pencilTools(pad == nil ? nil : paper, column: 660)
            .onChange(of: reader.highlights, initial: true) { take() }
            .onChange(of: group.map(\.id)) { take() }
            .onChange(of: group.last?.id) {
                if let last = group.last?.id { withAnimation { scroll.scrollTo(last, anchor: .top) } }
            }
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .navigationTitle("Ask")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            // A conversation is the owner's to remove, once there is one: at once, with Undo.
            if !group.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove conversation", systemImage: "trash") {
                        reader.removeConversationLater(group.map(\.id))
                        dismiss()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let bar = AskBar(prompt: group.isEmpty ? "Ask about this" : "Ask a follow-up", busy: busy, begun: begun, send: ask)
            Group {
                if pad == nil {
                    bar.padding(.horizontal, 16).padding(.vertical, 10)
                } else {
                    // Under the text, as wide as it is.
                    Columns(column: 660, room: 10) { bar; Color.clear }
                }
            }
            .background(theme.panel)
        }
        .onAppear {
            guard case .about(let item) = talk, let written = reader.question, written.item == item else { return }
            begun = written.words
            reader.question = nil
        }
        .task {
            async let asks: Void = reader.loadAsks()
            async let highlights: Void = reader.loadHighlights()
            _ = await (asks, highlights)
        }
        // An answer is written a little at a time: while one is still coming it is asked for again.
        .task(id: group.contains { $0.status == .pending }) {
            while !Task.isCancelled, self.group.contains(where: { $0.status == .pending }) {
                try? await Task.sleep(for: .milliseconds(500))
                await reader.loadAsks()
            }
        }
    }

    /// The marks made in each answer.
    private func take() {
        guard pad != nil, let all = reader.highlights else { return }
        for asked in group { paper.take(all.filter { $0.askId == asked.id }.map(\.place), on: .ask(asked.id)) }
    }

    @ViewBuilder private func paged(_ text: some View) -> some View {
        if pad == nil { text.padding(16) } else { PencilPage(paper: paper, column: 660) { text } }
    }

    /// The item a conversation is about, said as a citation says an item, before anything is asked.
    private func cite(of item: Api.ItemDetail) -> Api.Cite {
        Api.Cite(itemId: item.id, source: .init(rawValue: item.source.rawValue) ?? .rss, title: item.title, origin: item.origin, icon: item.icon)
    }

    private func ask(_ question: String) {
        busy = true
        refused = nil
        Task {
            do {
                _ = try await reader.ask(question, scope: .item, item: item, follows: group.last)
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}

/// One question and its answer. The answer is a model's, so it is marked and tinted as that,
/// and says what it rests on: each citation opens its item at the words quoted.
private struct Exchange: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let asked: Api.AskOut
    let plain: Bool
    /// The page it is on, on an iPad.
    let paper: Paper?
    let open: (Opened) -> Void
    @State private var editing: Int?

    private static let from = ["everything": "From everything", "saved": "From saved", "week": "From this week", "item": "From open item"]

    var body: some View {
        Text(asked.question)
            .font(.sans(16))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(theme.card, in: .rect(cornerRadius: 10))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)

        Group {
            if !asked.answer.isEmpty {
                AISheet { answer } under: { if !sources.isEmpty { VStack(spacing: 0) { ForEach(sources, id: \.offset) { source($0.offset, $0.element) } }.padding(.vertical, 6) } }
            } else if !asked.problem.isEmpty {
                Text(asked.problem).font(.sans(16)).lineSpacing(5).modifier(PlainCard())
            } else {
                Text("Waiting for the answer.").font(.sans(16)).foregroundStyle(theme.mute).modifier(PlainCard())
            }
        }
        .sheet(item: Binding { editing.map(EditingNote.init) } set: { editing = $0?.id }) { NoteSheet(id: $0.id) }
    }

    /// Said plainly, a citation with no words to show would only repeat the item.
    private var sources: [(offset: Int, element: Api.Cite)] {
        Array(asked.cites.enumerated()).filter { !plain || !($0.element.quote ?? "").isEmpty }
    }

    @ViewBuilder private var answer: some View {
        let count = sources.count
        HStack(spacing: 8) {
            AIBadge()
            Text([
                plain ? nil : asked.scope == .tag ? "From the tag \(asked.named)" : asked.scope == .feed ? "From \(asked.named)" : Self.from[asked.scope.rawValue],
                !plain && count > 0 ? "\(count) \(count == 1 ? "source" : "sources")" : nil,
                asked.status == .pending ? "writing" : nil,
            ].compactMap(\.self).joined(separator: " · ")).font(.meta(11.5)).foregroundStyle(theme.mute)
        }
        // Each line is a unit, as a paragraph of an item is: once the answer is finished,
        // words in one can be highlighted.
        let actions = TextActions(
            highlight: { [paper] passage in
                if let paper { return _ = paper.add(.highlight, on: .ask(asked.id), passage) }
                Task { await reader.highlight(answer: asked.id, passage) }
            },
            open: { [paper] in if let paper { paper.open($0) } else { editing = $0 } },
            cite: { if asked.cites.indices.contains($0 - 1) { show(asked.cites[$0 - 1]) } }
        )
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(answerLines(asked, plain: plain).enumerated()), id: \.offset) { unit, line in
                // The model's own knowledge cites nothing, so it stands apart from what does.
                if line.hasPrefix(general) { theme.dim.frame(height: 1) }
                UnitText(
                    spans: [Api.Span(text: line)],
                    size: 16,
                    marks: paper.map { lineMarks(line, unit: unit, $0.drawn.filter { $0.on == .ask(asked.id) }.map(\.place)) }
                        ?? answerMarks(line, unit: unit, ask: asked.id, highlights: reader.highlights ?? []),
                    place: asked.status == .answered ? (nil, unit) : nil,
                    actions: actions,
                    cited: true
                )
                .environment(\.markedOn, .ask(asked.id))
            }
        }
        .choosing(asked.status == .answered ? actions : nil)
    }

    private func show(_ cite: Api.Cite) {
        if let item = cite.itemId { open(Opened(id: item, quote: cite.quote ?? "", reply: cite.reply)) }
    }

    private func source(_ n: Int, _ cite: Api.Cite) -> some View {
        Button { show(cite) } label: {
            HStack(spacing: 8) {
                Text("\(n + 1)")
                    .font(.meta(12, .semibold))
                    .foregroundStyle(theme.ai)
                    .frame(minWidth: 22, minHeight: 20)
                    .background(theme.aiChip, in: .rect(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 4) {
                    if !plain {
                        HStack(spacing: 6) {
                            SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 16)
                            Text(cite.title).font(.sans(14.5, relativeTo: .subheadline)).lineLimit(1)
                        }
                    }
                    if let quote = cite.quote, !quote.isEmpty {
                        Text("\u{201C}\(quote)\u{201D}").font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(theme.mute).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                // Words from a reply are said with who wrote them.
                Text((cite.who ?? "").isEmpty ? cite.origin : cite.who ?? "").font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1).frame(maxWidth: 110, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(cite.itemId == nil)
    }
}

private struct EditingNote: Identifiable {
    let id: Int
}
