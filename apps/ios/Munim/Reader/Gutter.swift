import SwiftUI

/// Words checked against the web, where they are now. `open` is whether the answer is shown.
struct Checked: Equatable {
    var range: Range<Int>
    var fact: Api.FactOut
    var open = false
    /// Whether this is the first unit its words are in, and the last.
    var first = true
    var last = true
}

/// The line beside a passage a model judged (the web's `LINE` in `reader/Worth.tsx`).
struct WorthLine: View {
    @Environment(\.theme) private var theme
    let kind: WorthKind

    var body: some View {
        switch kind {
        case .good: Capsule().fill(theme.ok).frame(width: 4)
        case .fluff: Capsule().fill(theme.dim).frame(width: 2)
        case .selling:
            GeometryReader { room in
                Path { path in
                    path.move(to: CGPoint(x: 2, y: 0))
                    path.addLine(to: CGPoint(x: 2, y: room.size.height))
                }
                .stroke(theme.a4, style: StrokeStyle(lineWidth: 4, dash: [7, 4]))
            }
            .frame(width: 4)
        case .low: Capsule().fill(theme.a3).frame(width: 4)
        }
    }
}

/// A verdict's sign, by its shape as well as its colour.
struct FactSign: View {
    @Environment(\.theme) private var theme
    let fact: Api.FactOut
    var size: CGFloat = 20

    var body: some View {
        let (sign, tone): (String, Color) = switch fact.verdict {
        case .supported: ("checkmark", theme.ok)
        case .contradicted: ("xmark", theme.a3)
        case .partly: ("plusminus", theme.accent)
        case .opinion, .unfound: ("questionmark", theme.mute)
        default: (fact.explains && fact.status == .done ? "info" : "ellipsis", theme.ai)
        }
        Image(systemName: sign)
            .font(.system(size: size * 0.52, weight: .bold))
            .foregroundStyle(theme.bg)
            .frame(width: size, height: size)
            .background(tone, in: .circle)
            .accessibilityHidden(true)
    }
}

/// What a model said of a unit of text, beside it: a line along each passage it judged and a sign
/// at each that was checked (owner's request, mocked and approved 2026-12-27; the web's
/// `Gutter.tsx`). A tap opens the reason or the answer under the words.
struct Gutter: View {
    let marks: Marks
    let actions: TextActions?
    /// The lines of text each judged passage is on, then each checked one.
    let lines: [[CGRect]]
    /// How far the unit is set in from the edge of the text.
    let inset: CGFloat
    /// How large a sign is: beside a list an iPad has no more room than an iPhone.
    private let side: CGFloat = 16

    var body: some View {
        let judged = Array(marks.judged.enumerated())
        let spans = judged.map { n, _ in lines.indices.contains(n) && !lines[n].isEmpty ? Shapes.union(lines[n]) : nil }
        let lanes = Shapes.lanes(spans)
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(judged, id: \.offset) { n, said in
                if let span = spans[n] {
                    Button { actions?.why(said.chosen ? nil : said.n) } label: {
                        WorthLine(kind: said.kind)
                            .frame(width: 22, height: span.height)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("\(said.kind.name): \(said.why)")
                    .offset(x: -21 - inset - CGFloat(lanes[n]) * 7, y: span.minY)
                }
            }
            let tops = signs
            ForEach(Array(marks.checked.enumerated()), id: \.element.fact.id) { n, one in
                if let top = tops[n] {
                    Button { actions?.fact(one.open ? nil : one.fact.id) } label: {
                        FactSign(fact: one.fact, size: side)
                            .frame(width: side + 8, height: 44, alignment: .bottom)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(one.fact.explains ? "Explanation: \(one.fact.quote)" : "Fact check: \(one.fact.says?.isEmpty == false ? one.fact.says ?? "" : "searching")")
                    // Upwards alone, so that a line beside the same words can still be pressed.
                    .offset(x: -23 - inset, y: top + side - 44)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// Where each sign is: those on one line of text stand under each other.
    private var signs: [CGFloat?] {
        var used: [CGFloat] = []
        return marks.checked.indices.map { n in
            let at = marks.judged.count + n
            guard lines.indices.contains(at), let line = lines[at].first, marks.checked[n].first, marks.checked[n].fact.status != .failed, (marks.checked[n].fact.level ?? 0) == 0 else { return nil }
            // It stands above a line that begins with it, or it would lie over it.
            let over = lines.prefix(marks.judged.count).contains { $0.first.map { abs($0.minY - line.minY) < 4 } ?? false }
            var top = over ? line.minY - side + 2 : line.midY - side / 2
            while used.contains(where: { abs($0 - top) < side + 2 }) { top += side + 3 }
            used.append(top)
            return top
        }
    }
}

/// Why a passage was marked, under its words.
struct Reason: View {
    @Environment(\.theme) private var theme
    let said: Judged

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AIBadge()
                Text(said.kind.name).font(.sans(16, .semibold)).foregroundStyle(said.kind.tone(theme))
            }
            Text(said.why).font(.sans(16)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        // A width of its own: with only a widest one, the popup is made as tall as one line.
        .frame(width: 330, alignment: .leading)
        .foregroundStyle(theme.ink)
        .presentationBackground(theme.card)
    }
}

/// What was found about some words, or that it is being searched for, or why it was not (the
/// web's `FactCard`, word for word).
struct FactCard: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.markedOn) private var on
    let fact: Api.FactOut
    let actions: TextActions?
    /// What its buttons do in a book, which has no such actions.
    struct Doing { let stop: () -> Void, again: (_ level: Int) -> Void, more: () -> Void }
    var doing: Doing?
    /// How tall it would be, up to which it does not scroll.
    @State private var tall: CGFloat = 120

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if fact.explains, fact.status == .done {
                    Explained(fact: fact, again: again) {
                        if let doing { doing.more() } else { actions?.more(fact.passage) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) { head }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(fact.status == .done ? theme.aiFill : .clear)
                    if fact.status != .failed { foot }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .font(.sans(16))
        .foregroundStyle(theme.ink)
        .frame(width: 360)
        // No taller than the screen has room for: what does not fit is scrolled to.
        .frame(idealHeight: min(tall, 420), maxHeight: min(tall, 420))
        .presentationBackground(theme.bg)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fact.explains ? "Explanation" : "Fact check")
    }

    private func again(_ level: Int) {
        if let doing { doing.again(level) } else { actions?.again(fact.passage, level) }
    }

    @ViewBuilder private var head: some View {
        switch fact.status {
        case .asked:
            HStack(spacing: 10) {
                ProgressView().tint(theme.ai)
                Text(fact.explains ? "Putting it simply…" : "Searching the web…").font(.sans(16, .semibold))
                Spacer(minLength: 8)
                Button("Stop") {
                    if let doing { return doing.stop() }
                    actions?.fact(nil)
                    if case .item(let item) = on { Task { await reader.stopFact(fact.id, in: item) } }
                }
                .buttonStyle(MunimButton(quiet: true))
                .frame(width: 80)
            }
        case .failed:
            Text(fact.needs == .model ? "No model is chosen for this" : fact.needs == .limit ? "AI is paused" : fact.explains ? "Nothing was explained" : "Nothing was checked").font(.sans(17, .semibold)).accessibilityAddTraits(.isHeader)
            Text(fact.problem ?? "").foregroundStyle(theme.mute).fixedSize(horizontal: false, vertical: true)
            if fact.needs != .model, fact.needs != .limit {
                Button("Try again") { if fact.explains { again(fact.level ?? 0) } else { actions?.check?(fact.passage) } }.buttonStyle(MunimButton(quiet: true))
            }
        case .done:
            HStack(spacing: 8) {
                FactSign(fact: fact, size: 22)
                Text(fact.says ?? "").font(.sans(18, .semibold)).accessibilityAddTraits(.isHeader)
                AIBadge()
            }
            Text(fact.why ?? "").fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var foot: some View {
        let sources = fact.sources ?? []
        if fact.status == .done || !sources.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if fact.status == .asked { SectionLabel("Pages found so far") }
                ForEach(sources, id: \.url) { source in
                    Button {
                        guard let url = URL(string: source.url) else { return }
                        // What asks about a link cannot come up while this is.
                        actions?.fact(nil)
                        Task {
                            try? await Task.sleep(for: .milliseconds(500))
                            openURL(url)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).font(.sans(16, .semibold)).underline(color: theme.dim)
                            Text(source.says.isEmpty ? URL(string: source.url)?.host() ?? "" : source.says).font(.meta(13)).foregroundStyle(theme.mute)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isLink)
                }
                if fact.status == .done {
                    Text(sources.isEmpty ? "A model’s answer, and it can be wrong." : "A model’s reading of \(sources.count == 1 ? "this page. Open it" : "these pages. Open them") before you rely on it.")
                        .font(.meta(12.5)).foregroundStyle(theme.mute)
                }
            }
            .padding(20)
        }
    }
}
