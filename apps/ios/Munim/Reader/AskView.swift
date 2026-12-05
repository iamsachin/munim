import SwiftUI

/// Where a question is typed: the accent-tinted bar, with Send beside it.
struct AskBar: View {
    @Environment(\.theme) private var theme
    let prompt: String
    let busy: Bool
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
                .foregroundStyle(theme.onAccent)
                .frame(width: 38, height: 38)
                .background(theme.accent, in: .rect(cornerRadius: 8))
                .opacity(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .disabled(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // The keyboard has a key of the same name: this says which is the bar's own.
                .accessibilityIdentifier("send-question")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 50)
        .background(theme.aiFill, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.aiLine))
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
    @State private var busy = false
    @State private var refused: String?

    /// The web app's own suggestions.
    private static let suggestions = ["Summarize what I saved this week", "What is new about sync protocols?"]
    private static let scopes: [(Reader.Scope, String)] = [(.everything, "Everything"), (.saved, "Saved"), (.week, "This week")]

    var body: some View {
        NavigationStack(path: $path) {
            List {
                VStack(alignment: .leading, spacing: 12) {
                    AskBar(prompt: "Ask across your feeds, saved items and threads", busy: busy, send: ask)
                    HStack(spacing: 8) {
                        Text("Search in").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
                        ForEach(Self.scopes, id: \.0) { each, name in
                            Chip(title: name, on: scope == each) { scope = each }
                        }
                    }
                    if let refused { StatusLine(text: refused, bad: true) }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowBackground(theme.bg)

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
                                            .font(.mono(12))
                                            .foregroundStyle(theme.mute)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .listRowBackground(theme.bg)
                            .listRowSeparatorTint(theme.line)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowSeparator(.hidden).listRowBackground(theme.bg)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .screenHeader("Ask") { AIBadge() }
            .refreshable { await reader.loadAsks() }
            .task { await reader.loadAsks() }
            .readerPlaces($path)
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
    @State private var refused: String?
    @State private var removing = false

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
                VStack(alignment: .leading, spacing: 14) {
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
                        Exchange(asked: asked, plain: plain, open: open).id(asked.id)
                    }
                    if let refused { StatusLine(text: refused, bad: true) }
                }
                .padding(16)
            }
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
            // A conversation is the owner's to remove, once there is one. It asks first.
            if let first = group.first {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove conversation", systemImage: "trash") { removing = true }
                        .confirmationDialog("Remove this conversation?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove it", role: .destructive) {
                                Task {
                                    do {
                                        try await reader.removeConversation(first.id)
                                        dismiss()
                                    } catch {
                                        refused = reason(error)
                                    }
                                }
                            }
                        } message: {
                            Text(Removal.conversation)
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AskBar(prompt: group.isEmpty ? "Ask about this" : "Ask a follow-up", busy: busy, send: ask)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(theme.panel)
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

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AIBadge()
                if !plain { Text(Self.from[asked.scope.rawValue] ?? "").font(.mono(11.5)).foregroundStyle(theme.mute) }
                if asked.status == .pending, !asked.answer.isEmpty { Text("· writing").font(.mono(11.5)).foregroundStyle(theme.mute) }
            }
            if !asked.answer.isEmpty {
                // Each line is a unit, as a paragraph of an item is: once the answer is finished,
                // words in one can be highlighted.
                ForEach(Array(answerLines(asked, plain: plain).enumerated()), id: \.offset) { unit, line in
                    UnitText(
                        spans: [Api.Span(text: line)],
                        size: 16,
                        marks: answerMarks(line, unit: unit, ask: asked.id, highlights: reader.highlights ?? []),
                        place: asked.status == .answered ? (nil, unit) : nil,
                        actions: TextActions(
                            highlight: { _, unit, start, end, quote in
                                Task { await reader.highlight(answer: asked.id, unit: unit, start: start, end: end, quote: quote) }
                            },
                            open: { editing = $0 }
                        )
                    )
                }
            } else if !asked.problem.isEmpty {
                Text(asked.problem).font(.sans(16)).lineSpacing(5)
            } else {
                Text("Waiting for the answer.").font(.sans(16)).foregroundStyle(theme.mute)
            }
            ForEach(Array(asked.cites.enumerated()), id: \.offset) { n, cite in
                // Said plainly, a citation with no words to show would only repeat the item.
                if !plain || !(cite.quote ?? "").isEmpty {
                    Button {
                        if let item = cite.itemId { open(Opened(id: item, quote: cite.quote ?? "", reply: cite.reply)) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(n + 1)").font(.mono(12)).foregroundStyle(theme.accent).frame(width: 18, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                if !plain {
                                    HStack(spacing: 6) {
                                        SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 14)
                                        Text(cite.title).font(.sans(14.5, .medium, relativeTo: .subheadline)).lineLimit(1)
                                    }
                                }
                                if let quote = cite.quote, !quote.isEmpty {
                                    Text("\u{201C}\(quote)\u{201D}").font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(theme.mute).multilineTextAlignment(.leading)
                                }
                                // Words from a reply are said with who wrote them.
                                Text((cite.who ?? "").isEmpty ? cite.origin : cite.who ?? "").font(.mono(12)).foregroundStyle(theme.a2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(theme.bg.opacity(0.5), in: .rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
                    }
                    .buttonStyle(.plain)
                    .disabled(cite.itemId == nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(theme.aiFill, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.aiLine))
        .sheet(item: Binding { editing.map(EditingNote.init) } set: { editing = $0?.id }) { NoteSheet(id: $0.id) }
    }
}

private struct EditingNote: Identifiable {
    let id: Int
}
