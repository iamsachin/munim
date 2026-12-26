import SwiftUI

/// What is asked about: an open item, or the page of a link that was previewed.
enum WorthOf: Hashable {
    case item(Int)
    case page(String)
}

/// What a model called a passage, and how the text shows it. The web's words and looks
/// (`reader/Worth.tsx`): by a line or a fill, never by colour alone.
enum WorthKind: String, CaseIterable {
    case good, fluff, selling, low

    var name: String {
        switch self {
        case .good: "Worth it"
        case .fluff: "Fluff"
        case .selling: "Selling"
        case .low: "Low quality"
        }
    }

    func tone(_ theme: Theme) -> Color {
        switch self {
        case .good: theme.ok
        case .fluff: theme.mute
        case .selling: theme.a4
        case .low: theme.a3
        }
    }
}

/// A passage a model marked: `n` is which of the answer's marks it is.
struct Judged: Equatable {
    var range: Range<Int>
    var kind: WorthKind
    var n: Int
    /// Whether its reason is the one being shown.
    var chosen = false
}

extension [[Marks]] {
    /// The same marks with what a model said of each passage, as the web's `withWorth` has them.
    func with(_ worth: Api.WorthOut?, chosen: Int?) -> [[Marks]] {
        guard let said = worth?.marks, !said.isEmpty else { return self }
        var marks = self
        for (n, mark) in said.enumerated() {
            let part = mark.reply.map { $0 + 1 } ?? 0
            guard marks.indices.contains(part), marks[part].indices.contains(mark.unit), mark.start < mark.end,
                  let kind = WorthKind(rawValue: mark.kind.rawValue) else { continue }
            marks[part][mark.unit].judged.append(Judged(range: mark.start..<mark.end, kind: kind, n: n, chosen: n == chosen))
        }
        return marks
    }
}

/// A kind's name drawn as the text shows it, for the card's key and the reason's heading.
private struct KindName: View {
    @Environment(\.theme) private var theme
    let kind: WorthKind

    var body: some View {
        switch kind {
        case .good: Text(kind.name).underline(color: theme.ok)
        case .fluff: Text(kind.name).foregroundStyle(theme.mute)
        case .selling: Text(kind.name).underline(pattern: .dash, color: theme.a4)
        case .low: Text(kind.name).padding(.horizontal, 4).background(theme.low, in: .rect(cornerRadius: 2))
        }
    }
}

/// Whether something is worth reading (owner's request, designed and approved 2026-12-26; the
/// web's `WorthCard`): the button that asks, that it is being read, why it could not be, or the
/// answer. Nothing is sent to a model until the button is tapped.
struct WorthView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let of: WorthOf
    @Binding var marked: Bool
    /// Whether AI settings can be opened from here: there is no way there from a sheet.
    var settings = true
    let go: (Int) -> Void
    @State private var refused: String?

    var body: some View {
        // One view whatever it shows, so that the asking is begun once.
        VStack(alignment: .leading, spacing: 8) {
            if let worth = reader.worths[of] {
                switch worth.status {
                case .none: EmptyView()
                case .ready:
                    Button(action: ask) {
                        HStack(spacing: 8) {
                            AIBadge()
                            Text("Is it worth reading?").font(.sans(15, .semibold))
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(theme.aiFill, in: .capsule)
                        .overlay(Capsule().strokeBorder(theme.aiLine))
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    // By its words: nothing is written by AI until it is pressed.
                    .accessibilityLabel("Is it worth reading?")
                    .accessibilityHint("Sends its \(worth.words.formatted()) words, about \(worth.tokens.formatted()) tokens")
                case .asked:
                    card {
                        heading("Reading \(worth.words.formatted()) words…")
                        Text("You can go on reading. The marks appear when it is done.").foregroundStyle(theme.mute)
                        Button("Stop") { Task { await reader.stopWorth(of) } }.buttonStyle(MunimButton(quiet: true))
                    }
                case .failed:
                    card {
                        heading(worth.needs == .model ? "No model is chosen for this" : worth.needs == .limit ? "AI is paused" : "Nothing was marked")
                        Text(worth.problem ?? "").foregroundStyle(theme.mute)
                        if worth.needs == .model || worth.needs == .limit {
                            if settings { NavigationLink("Open AI settings") { AiView() }.buttonStyle(MunimButton(quiet: true)) }
                        } else {
                            Button("Try again", action: ask).buttonStyle(MunimButton(quiet: true))
                        }
                    }
                case .done: card { answer(worth) }
                }
            }
            if let refused { StatusLine(text: refused, bad: true) }
        }
        .font(.sans(15))
        .task(id: of) { await reader.loadWorth(of) }
    }

    private func ask() {
        refused = nil
        Task { do { try await reader.askWorth(of) } catch { refused = reason(error) } }
    }

    private func heading(_ words: String) -> some View {
        HStack(spacing: 8) {
            AIBadge()
            Text(words).font(.sans(16, .semibold)).accessibilityAddTraits(.isHeader)
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.aiFill, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.aiLine))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Is it worth reading")
    }

    @ViewBuilder private func answer(_ worth: Api.WorthOut) -> some View {
        let marks = worth.marks ?? []
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                AIBadge()
                Text(worth.verdict ?? "").font(.sans(22, .semibold, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
            }
            if let lead = worth.lead, !lead.isEmpty { Text(lead).font(.meta(14)).foregroundStyle(theme.mute) }
        }
        Text(worth.why ?? "").font(.sans(16))
        if marked, let good = marks.firstIndex(where: { $0.kind == .good }) {
            Button("Go to the first good \(marks[good].reply == nil ? "part" : "reply")") { go(good) }.buttonStyle(MunimButton())
        }
        if !marks.isEmpty {
            strip(worth.strip ?? [])
            // Two to a line, so that the four fit at any text size.
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(WorthKind.allCases, id: \.self) { kind in
                    let many = marks.count { $0.kind.rawValue == kind.rawValue }
                    if many > 0 {
                        HStack(spacing: 5) {
                            Text("\(many)")
                            KindName(kind: kind)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .font(.meta(14))
            Toggle("Marks", isOn: $marked).tint(theme.accent).frame(minHeight: 44)
        }
        if let partly = worth.partly, partly > 0 {
            Text("Only its first \(partly.formatted()) words were read, of \(worth.words.formatted()).").font(.meta(12.5)).foregroundStyle(theme.mute)
        }
        Text("A model’s opinion of the words; the facts are not checked. Kept, so opening this again costs nothing.")
            .font(.meta(12.5)).foregroundStyle(theme.mute)
    }

    /// Where each kind is, from the start to the end.
    private func strip(_ steps: [Api.WorthStep]) -> some View {
        VStack(spacing: 4) {
            GeometryReader { room in
                let whole = CGFloat(max(1, steps.reduce(0) { $0 + $1.size }))
                HStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(WorthKind(rawValue: step.kind.rawValue)?.tone(theme) ?? theme.line)
                            .padding(.trailing, 2)
                            .frame(width: room.size.width * CGFloat(step.size) / whole)
                    }
                }
            }
            .frame(height: 12)
            HStack {
                Text("Start")
                Spacer()
                Text("End")
            }
            .font(.meta(12))
            .foregroundStyle(theme.mute)
        }
        .accessibilityElement()
        .accessibilityLabel("Where each kind is, from the start to the end")
    }
}

/// Why a passage was marked: a tap on it opens this, low, with the text still in view above
/// (owner's request, 2026-12-26: a tap, since holding selects words to highlight).
struct ReasonSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let marks: [Api.WorthMark]
    @Binding var chosen: Int?
    @Binding var marked: Bool
    /// How much of the screen it covers: the text keeps this much room, so that the last lines
    /// can still be brought above it.
    static let height: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let chosen, marks.indices.contains(chosen), let kind = WorthKind(rawValue: marks[chosen].kind.rawValue) {
                HStack(spacing: 8) {
                    AIBadge()
                    KindName(kind: kind).font(.sans(17, .semibold))
                }
                Text(marks[chosen].why).font(.sans(17)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Hide marks") {
                        marked = false
                        dismiss()
                    }
                    .buttonStyle(MunimButton(quiet: true))
                    if marks.count > 1 {
                        Button("Next mark") { self.chosen = (chosen + 1) % marks.count }
                            .buttonStyle(MunimButton(quiet: true))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.ink)
        .presentationDetents([.height(ReasonSheet.height), .medium])
        .presentationBackgroundInteraction(.enabled)
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.panel)
    }
}
