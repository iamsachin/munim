import SwiftUI

// Explain (owner's request, mocked and approved 2026-12-28): chosen words said in simpler ones by
// a model when the owner asks, and kept. In an item it is shown and marked as a Fact check is.

extension Api.FactIn {
    init(_ passage: Passage, explain: Bool, level: Int = 0) {
        self.init(
            kind: explain ? .explain : .fact, level: level, reply: passage.reply, unit: passage.unit,
            start: passage.start, end: passage.end, endUnit: passage.endUnit, quote: passage.quote
        )
    }
}

extension Api.FactOut {
    var explains: Bool { kind == .explain }
    var passage: Passage { Passage(reply: reply, unit: unit, start: start, end: end, endUnit: endUnit, quote: quote) }
}

/// The question the owner goes on with, to be read and changed before it is sent.
func meaning(of words: String) -> String {
    "What does “\(words.count > 120 ? "\(words.prefix(120))…" : words)” mean here?"
}

/// What an explanation says, and what can be asked after it.
struct Explained: View {
    @Environment(\.theme) private var theme
    let fact: Api.FactOut
    let again: (_ level: Int) -> Void
    let more: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("In simple words").font(.sans(18, .semibold)).accessibilityAddTraits(.isHeader)
                    AIBadge()
                }
                Text(fact.why ?? "").font(.sans(17)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if let terms = fact.terms, !terms.isEmpty {
                    Rectangle().fill(theme.line).frame(height: 1).padding(.vertical, 4)
                    ForEach(terms, id: \.term) { one in
                        (Text(one.term).font(.sans(16, .semibold)) + Text("  \(one.means)").font(.sans(16)).foregroundStyle(theme.mute))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.aiFill)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    // The first is kept: going back to it sends nothing.
                    if (fact.level ?? 0) > 0 { button("First version") { again(0) } } else { button("Simpler", ai: true) { again(1) } }
                    button("Ask more", ai: true, act: more)
                }
                Text("A model’s wording, and it can be wrong. The original is what counts.").font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            .padding(20)
        }
    }

    private func button(_ title: String, ai: Bool = false, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.sans(15.5, .semibold))
                .foregroundStyle(ai ? theme.ai : theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(ai ? theme.aiChip : .clear, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ai ? theme.aiLine : theme.dim))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Words of a book to be explained, and where they are in the window.
struct BookWords: Identifiable, Equatable {
    var id: String { "\(passage.unit) \(passage.start) \(passage.quote)" }
    let passage: Passage
    let at: CGRect
}

/// The explanation of a book's words, beside them. A book has no signs in its margin: the same
/// words chosen again show what was kept.
struct BookExplained: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let book: Int
    let words: BookWords
    let close: () -> Void
    let more: () -> Void
    @State private var fact: Api.FactOut?
    @State private var level = 0
    @State private var tries = 0
    @State private var refused: String?

    var body: some View {
        Group {
            if let refused {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nothing was explained").font(.sans(17, .semibold))
                    Text(refused).foregroundStyle(theme.mute).fixedSize(horizontal: false, vertical: true)
                }
                .font(.sans(16)).foregroundStyle(theme.ink)
                .padding(20).frame(width: 330, alignment: .leading)
                .presentationBackground(theme.bg)
            } else {
                FactCard(fact: fact ?? waiting, actions: nil, doing: .init(stop: stop, again: { level = $0; tries += 1 }, more: more))
            }
        }
        .task(id: "\(level) \(tries)") { await ask() }
    }

    private var waiting: Api.FactOut {
        .init(id: 0, kind: .explain, level: level, reply: nil, unit: 0, start: 0, end: 0, quote: words.passage.quote, status: .asked)
    }

    private func ask() async {
        refused = nil
        fact = nil
        await reader.call(or: { refused = $0 }) { api in
            var now = try await api.readerBookApiExplainWords(path: .init(bookId: book), body: .json(.init(words.passage, explain: true, level: level))).ok.body.json
            fact = now
            while now.status == .asked, !Task.isCancelled {
                try await Task.sleep(for: .seconds(1))
                now = try await api.readerApiGetFact(path: .init(checkId: now.id)).ok.body.json
                fact = now
            }
        }
    }

    private func stop() {
        close()
        guard let id = fact?.id, id > 0 else { return }
        Task { await reader.call { _ = try await $0.readerApiStopFact(path: .init(checkId: id)).noContent } }
    }
}
