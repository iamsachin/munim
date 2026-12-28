import SwiftUI

/// What is asked about: an open item, or the page of a link that was previewed.
enum WorthOf: Hashable {
    case item(Int)
    case page(String)
}

/// What a model called a passage: the web's words (`reader/Worth.tsx`).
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

/// What a model said of an item when the owner asked if it is worth reading, as a small picture in
/// a list (owner's request, mocked and approved 2026-12-27; the web's `VerdictIcon`). An item
/// never asked about has none.
struct VerdictIcon: View {
    @Environment(\.theme) private var theme
    let verdict: String

    var body: some View {
        switch verdict {
        case "Read it all": page([1, 1, 1, 1], theme.ok)
        case "Skim it": page([1, 0.3, 1, 0.3], theme.accent)
        case "Skip it":
            page([0.55, 0.55, 0.55, 0.55], theme.dim)
                .overlay { Path { $0.move(to: CGPoint(x: 1, y: 14)); $0.addLine(to: CGPoint(x: 14, y: 1)) }.stroke(theme.dim, lineWidth: 1.8) }
        case "Read the replies":
            Image(systemName: "bubble.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.a2).accessibilityLabel(verdict)
        default: EmptyView()
        }
    }

    /// Four lines of text, each as lit as the owner would read it.
    private func page(_ lit: [Double], _ tone: Color) -> some View {
        VStack(alignment: .leading, spacing: 1.6) {
            ForEach(lit.indices, id: \.self) { n in
                Capsule().fill(tone.opacity(lit[n])).frame(width: n == 3 ? 9 : 15, height: 2.2)
            }
        }
        .frame(width: 15, height: 15)
        .accessibilityElement()
        .accessibilityLabel(verdict)
    }
}

/// A passage a model marked: `n` is which of the answer's marks it is.
struct Judged: Equatable {
    var range: Range<Int>
    var kind: WorthKind
    var n: Int
    var why = ""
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
            marks[part][mark.unit].judged.append(Judged(range: mark.start..<mark.end, kind: kind, n: n, why: mark.why, chosen: n == chosen))
        }
        return marks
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
    /// What the button asks, where it is not of the whole item.
    var asks = "Is it worth reading?"
    /// Nil where its passages cannot be gone to.
    let go: ((Int) -> Void)?
    @State private var refused: String?

    var body: some View {
        // One view whatever it shows, so that the asking is begun once.
        VStack(alignment: .leading, spacing: 8) {
            if let worth = reader.worths[of] {
                switch worth.status {
                case .none: EmptyView()
                case .ready:
                    Button(action: ask) {
                        Text(asks)
                        .font(.sans(15, .semibold))
                        .foregroundStyle(theme.ai)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(theme.aiChip, in: .capsule)
                        .overlay(Capsule().strokeBorder(theme.aiLine))
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Sends its \(worth.words.formatted()) words, about \(worth.tokens.formatted()) tokens")
                case .asked:
                    HStack(spacing: 8) {
                        ProgressView().tint(theme.ai)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reading \(worth.words.formatted()) words…").font(.sans(15, .semibold))
                            Text("You can go on reading.").foregroundStyle(theme.mute)
                        }
                        Spacer(minLength: 8)
                        Button("Stop") { Task { await reader.stopWorth(of) } }.buttonStyle(MunimButton(quiet: true)).frame(width: 80)
                    }
                    .modifier(PlainCard())
                case .failed:
                    VStack(alignment: .leading, spacing: 12) {
                        Text(worth.needs == .model ? "No model is chosen for this" : worth.needs == .limit ? "AI is paused" : "Nothing was marked").font(.sans(16, .semibold)).accessibilityAddTraits(.isHeader)
                        Text(worth.problem ?? "").foregroundStyle(theme.mute)
                        if worth.needs == .model || worth.needs == .limit {
                            if settings { NavigationLink("Open AI settings") { AiView() }.buttonStyle(MunimButton(quiet: true)) }
                        } else {
                            Button("Try again", action: ask).buttonStyle(MunimButton(quiet: true))
                        }
                    }
                    .modifier(PlainCard())
                case .done: answer(worth)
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

    private func answer(_ worth: Api.WorthOut) -> some View {
        let marks = worth.marks ?? []
        let lead = worth.lead ?? ""
        return AISheet {
            HStack(spacing: 8) {
                AIBadge()
                Text(worth.verdict ?? "").font(.sans(22, .semibold, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
            }
            Text(worth.why ?? "").font(.sans(16))
            if let partly = worth.partly, partly > 0 {
                Text("Only its first \(partly.formatted()) words were read, of \(worth.words.formatted()).").font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            Text("A model’s opinion of the words; the facts are not checked.").font(.meta(12.5)).foregroundStyle(theme.mute)
        } under: {
            if !marks.isEmpty || !lead.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !lead.isEmpty { Text(lead).font(.meta(14)) }
                    if !marks.isEmpty {
                        strip(worth.strip ?? [])
                        // Two to a line, so that the four fit at any text size.
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                            ForEach(WorthKind.allCases, id: \.self) { kind in
                                let many = marks.count { $0.kind.rawValue == kind.rawValue }
                                if many > 0 {
                                    HStack(spacing: 7) {
                                        WorthLine(kind: kind).frame(width: 6, height: 16)
                                        Text("\(many) \(kind.name)")
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                        .font(.meta(14))
                        if marked, let go, let good = marks.firstIndex(where: { $0.kind == .good }) {
                            Button("Go to the first good \(marks[good].reply == nil ? "part" : "reply")") { go(good) }.buttonStyle(MunimButton(quiet: true))
                        }
                        Toggle("Marks", isOn: $marked).tint(theme.accent).frame(minHeight: 44)
                    }
                }
                .padding(.vertical, 14)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(asks.trimmingCharacters(in: ["?"]))
    }

    /// Where each kind is, from the start to the end.
    private func strip(_ steps: [Api.WorthStep]) -> some View {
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
        .accessibilityElement()
        .accessibilityLabel("Where each kind is, from the start to the end")
    }
}
