import SwiftUI

/// The latest daily or weekly digest: what came in, written up by the model chosen for Digest,
/// with the items it is about. Nothing is written until the owner switches Digest on.
struct DigestView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let open: (Opened) -> Void
    @State private var weekly = false
    @State private var refused: String?
    /// An earlier digest, for a highlight made in one: by its kind and its day.
    var past: (kind: Api.DigestOut.KindPayload, day: String)?
    @State private var earlier: Api.DigestOut?
    @Environment(\.pad) private var pad
    @State private var paper = Paper()
    /// The highlight whose note is open, on an iPhone.
    @State private var editing: Editing?

    private struct Editing: Identifiable { let id: Int }

    /// The one shown now.
    private var digest: Api.DigestOut? { past == nil ? (weekly ? reader.digests?.weekly : reader.digests?.daily) : earlier }

    var body: some View {
        ScrollView {
            paged(VStack(alignment: .leading, spacing: 18) {
              if past != nil {
                if let earlier { written(earlier) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
              } else {
                Picker("Which digest", selection: $weekly) {
                    Text("Daily").tag(false)
                    Text("Weekly").tag(true)
                }
                .pickerStyle(.segmented)

                if let digests = reader.digests {
                    Toggle(isOn: Binding { digests.on } set: { on in
                        Task {
                            do {
                                try await reader.switchDigests(on)
                                refused = nil
                            } catch {
                                refused = reason(error)
                            }
                        }
                    }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Write digests").font(.sans(16, .semibold))
                            Text("Daily at 7:00 · Weekly on Sunday").font(.meta(12)).foregroundStyle(theme.mute)
                        }
                    }
                    .tint(theme.accent)
                    if let refused { StatusLine(text: refused, bad: true) }

                    if let digest {
                        written(digest)
                        if !digests.on { Quiet(Empty.digestOff) }
                    } else {
                        Quiet(digests.on ? Empty.digest : Empty.digestOff)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
              }
            })
        }
        .pencilTools(pad == nil ? nil : paper, column: 660)
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .sheet(item: $editing) { NoteSheet(id: $0.id) }
        .onChange(of: marked, initial: true) { if let digest, reader.highlights != nil { paper.take(marked, on: .digest(kind: digest.kind.rawValue, day: digest.day)) } }
        .navigationTitle("Digest")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadDigests() }
        .task {
            async let digests: Void = reader.loadDigests()
            async let highlights: Void = reader.loadHighlights()
            async let old: Void = loadEarlier()
            _ = await (digests, highlights, old)
        }
    }

    private var marked: [Api.HighlightPlace] { (reader.highlights ?? []).filter { $0.digestId == digest?.id }.map(\.place) }

    private func loadEarlier() async {
        guard let past else { return }
        await reader.call { earlier = try await $0.readerApiGetDigest(path: .init(kind: .init(rawValue: past.kind.rawValue) ?? .daily, day: past.day)).ok.body.json }
    }

    @ViewBuilder private func paged(_ text: some View) -> some View {
        if pad == nil { text.padding(16) } else { PencilPage(paper: paper, column: 660) { text } }
    }

    /// A run of the digest's words, which can be marked as an item's can. They are numbered: its
    /// lead, then each section's heading and its text.
    private func words(_ text: String, _ unit: Int, of digest: Api.DigestOut, size: CGFloat, heading: Bool = false) -> some View {
        let on = MarkedOn.digest(kind: digest.kind.rawValue, day: digest.day)
        let highlights = pad == nil ? (reader.highlights ?? []).filter { $0.digestId == digest.id }.map(\.place) : paper.drawn.filter { $0.on == on }.map(\.place)
        return UnitText(
            spans: [Api.Span(text: text)], size: size, heading: heading, marks: lineMarks(text, unit: unit, highlights), place: (nil, unit),
            actions: actions(on)
        )
        .environment(\.markedOn, on)
    }

    private func actions(_ on: MarkedOn) -> TextActions {
        TextActions(
            highlight: { [pad, paper] passage in
                if pad != nil { return _ = paper.add(.highlight, on: on, passage) }
                Task { await reader.highlight(digest: on, passage) }
            },
            open: { [pad, paper] in if pad == nil { editing = Editing(id: $0) } else { paper.open($0) } }
        )
    }

    @ViewBuilder private func written(_ digest: Api.DigestOut) -> some View {
        Text(digestTitle(kind: digest.kind, day: digest.day))
            .font(.sans(22, .semibold, relativeTo: .title2))
            .accessibilityAddTraits(.isHeader)
        if digest.lead.isEmpty {
            Text(digest.problem).font(.sans(17)).lineSpacing(6)
        } else {
            AISheet {
                HStack(spacing: 8) {
                    AIBadge()
                    Text("Written from your stream").font(.meta(12)).foregroundStyle(theme.mute)
                }
                words(digest.lead, 0, of: digest, size: 17)
            } under: {}
        }
        ForEach(Array(digest.sections.enumerated()), id: \.offset) { n, section in
            AISheet {
                VStack(alignment: .leading, spacing: 10) {
                    words(section.head, 1 + 2 * n, of: digest, size: 16, heading: true).accessibilityAddTraits(.isHeader)
                    words(section.text, 2 + 2 * n, of: digest, size: 16)
                }
                .choosing(actions(.digest(kind: digest.kind.rawValue, day: digest.day)))
            } under: {
                // What a claim rests on: every item the section drew on, to open and check.
                if !section.cites.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(section.cites.enumerated()), id: \.offset) { _, cite in
                            Button {
                                if let item = cite.itemId { open(Opened(id: item)) }
                            } label: {
                                Cited(cite: cite)
                            }
                            .buttonStyle(.plain)
                            .disabled(cite.itemId == nil)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        }
    }
}
