import SwiftUI

/// The latest daily or weekly digest: what came in, written up by the model chosen for Digest,
/// with the items it is about. Nothing is written until the owner switches Digest on.
struct DigestView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let open: (Opened) -> Void
    @State private var weekly = false
    @State private var refused: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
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
                            Text("Write digests").font(.sans(16, .medium))
                            Text("Daily at 7:00 · Weekly on Sunday").font(.mono(12)).foregroundStyle(theme.mute)
                        }
                    }
                    .tint(theme.accent)
                    if let refused { StatusLine(text: refused, bad: true) }

                    if let digest = weekly ? digests.weekly : digests.daily {
                        written(digest)
                        if !digests.on { Quiet(Empty.digestOff) }
                    } else {
                        Quiet(digests.on ? Empty.digest : Empty.digestOff)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(16)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .navigationTitle("Digest")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadDigests() }
        .task { await reader.loadDigests() }
    }

    @ViewBuilder private func written(_ digest: Api.DigestOut) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AIBadge()
                Text("Written from your stream").font(.mono(12)).foregroundStyle(theme.mute)
            }
            Text(digestTitle(kind: digest.kind, day: digest.day))
                .font(.sans(22, .semibold, relativeTo: .title2))
                .accessibilityAddTraits(.isHeader)
            Text(digest.lead.isEmpty ? digest.problem : digest.lead).font(.sans(17)).lineSpacing(6)
        }
        ForEach(Array(digest.sections.enumerated()), id: \.offset) { _, section in
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(section.head)
                Text(section.text).font(.sans(16)).lineSpacing(5)
                // What a claim rests on: every item the section drew on, to open and check.
                ForEach(Array(section.cites.enumerated()), id: \.offset) { _, cite in
                    Button {
                        if let item = cite.itemId { open(Opened(id: item)) }
                    } label: {
                        HStack(spacing: 10) {
                            SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 16)
                            Text(cite.title).font(.sans(15)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(theme.card, in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(cite.itemId == nil)
                }
            }
        }
    }
}
