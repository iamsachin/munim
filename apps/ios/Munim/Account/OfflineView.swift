import SwiftUI

/// Whether this iPhone keeps items to read with no connection, and what it keeps (owner's
/// request, mocked and approved 2026-12-10). Its last line, about where they are kept, is the
/// owner's approved wording.
struct OfflineView: View {
    @Environment(Reader.self) private var reader
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var on = Kept.on
    /// Read again whenever what is kept changes: how much, and when it was brought up to date.
    @State private var room = 0
    @State private var synced: Date?
    @State private var wanted = 0

    var body: some View {
        List {
            Section {
                Toggle(isOn: $on) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Keep items on this \(thisDevice)")
                        Text("Read later and Saved, so they open with no connection. Switched off, what is kept is removed.")
                            .font(.sans(13, relativeTo: .footnote))
                            .foregroundStyle(theme.mute)
                    }
                }
                .tint(theme.accent)
            }
            .listRowBackground(theme.panel)

            if on {
                Section {
                    LabeledContent("Items kept", value: "\(reader.onPhone.count) of \(wanted)")
                    LabeledContent("Room used", value: Int64(room).formatted(.byteCount(style: .file)))
                    LabeledContent("Last brought up to date", value: synced.map { "\(age(of: $0)) ago" } ?? "Not yet")
                } header: {
                    SectionLabel("On this \(thisDevice)")
                } footer: {
                    Text("Kept items are stored in Munim\u{2019}s own space on this \(thisDevice) and are removed when you sign out. They stay on your server either way.")
                        .font(.sans(13, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .padding(.top, 6)
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Offline reading")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: on) {
            Task {
                await reader.keep(on)
                look()
            }
        }
        .onChange(of: reader.onPhone) { look() }
        .task {
            look()
            await reader.keepUp()
            look()
        }
    }

    private func look() {
        room = reader.store.size
        synced = reader.store.about.synced
        wanted = reader.store.wanted.count
    }
}
