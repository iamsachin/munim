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
                            Text("Write digests").font(.sans(16, .semibold))
                            Text("Daily at 7:00 · Weekly on Sunday").font(.meta(12)).foregroundStyle(theme.mute)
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
        .readable()
        .navigationTitle("Digest")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadDigests() }
        .task { await reader.loadDigests() }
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
                Text(digest.lead).font(.sans(17)).lineSpacing(6)
            } under: {}
        }
        ForEach(Array(digest.sections.enumerated()), id: \.offset) { _, section in
            AISheet {
                Text(section.head).font(.sans(16, .semibold)).accessibilityAddTraits(.isHeader)
                Text(section.text).font(.sans(16)).lineSpacing(5)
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
