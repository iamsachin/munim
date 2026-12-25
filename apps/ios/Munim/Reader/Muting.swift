import SwiftUI

typealias MuteKind = Api.MuteIn.KindPayload

extension Reader {
    /// Hides what this matches, at once, with Undo for ten seconds (owner's request, mocked and
    /// approved 2026-12-25). Throws the server's reason if it would not.
    func mute(_ kind: MuteKind, _ name: String) async throws {
        guard let made = try await attempt({ try await $0.readerApiAddMute(body: .json(.init(kind: kind, name: name))).created.body.json }) else { return }
        say("Muted \(made.name).") { [weak self] in Task { await self?.takeBack(made.id) } }
        await readAgain()
    }

    func unmute(_ mute: Api.MuteOut) async {
        await call(or: { self.say("Not unmuted. \($0)") }) {
            _ = try await $0.readerApiRemoveMute(path: .init(muteId: mute.id)).noContent
            self.say("Unmuted \(mute.name).") { [weak self] in
                Task { try? await self?.mute(.init(rawValue: mute.kind.rawValue)!, mute.name) }
            }
        }
        await readAgain()
    }

    /// Shows one item in spite of the mute that hides it, or leaves it hidden after all.
    func showMuted(_ id: Int, _ shown: Bool = true) async {
        await call(or: { self.say("Not shown. \($0)") }) {
            _ = try await $0.readerApiChangeItem(path: .init(itemId: id), body: .json(.init(unmuted: shown))).ok
            if shown {
                self.say("It is back in your lists.") { [weak self] in Task { await self?.showMuted(id, false) } }
            }
        }
        await readAgain()
    }

    private func takeBack(_ id: Int) async {
        await call { _ = try await $0.readerApiRemoveMute(path: .init(muteId: id)).noContent }
        await readAgain()
    }

    /// A mute reaches every list there is: the ones held are read again.
    private func readAgain() async {
        await loadMutes()
        for query in lists.keys { await load(query) }
        await loadCounts()
        await loadWatches()
    }

    func loadMutes() async {
        await call { self.mutes = try await $0.readerApiListMutes().ok.body.json }
    }
}

/// What a kind of mute is called and asks for, in the web app's words.
extension MuteKind {
    var words: (chip: String, label: String, hint: String, of: String) {
        switch self {
        case .word: ("Word or phrase", "Hide titles with", "Whole words, in any case", "Word in a title")
        case .site: ("Site", "Hide everything from", "Its address, such as example.com", "Site")
        case .person: ("Person", "Hide posts by", "Their name as it is shown on an item", "Person")
        }
    }
}

/// The end of a row's long press: who posted it, its site, or words of its title. A page the
/// owner saved is never hidden, so it has none.
struct MuteMenu: View {
    @Environment(Reader.self) private var reader
    let item: Api.ItemOut
    let word: () -> Void

    var body: some View {
        if item.source != .web {
            Section {
                if let by = item.by, !by.isEmpty { button(.person, by) }
                if let site = item.site, !site.isEmpty { button(.site, site) }
                Button("Mute a word…", systemImage: "speaker.slash", action: word)
            }
        }
    }

    private func button(_ kind: MuteKind, _ name: String) -> some View {
        Button("Mute \(name)", systemImage: "speaker.slash") {
            Task {
                do { try await reader.mute(kind, name) } catch { reader.say("Not muted. \(reason(error))") }
            }
        }
    }
}

/// Mutes a word, a site or a person by typing it, and says first what that would hide.
struct MuteSheet: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var kind = MuteKind.word
    @State private var typed = ""
    @State private var wrong: String?
    @State private var would = ""
    @FocusState private var typing: Bool

    private var name: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        ForEach(MuteKind.allCases, id: \.self) { each in
                            Chip(title: each.words.chip, on: kind == each) {
                                kind = each
                                wrong = nil
                            }
                        }
                    }
                    Field(label: kind.words.label, hint: kind.words.hint, wrong: wrong) {
                        TextField("", text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing)
                            .onSubmit(mute)
                            .modifier(MunimField(focused: typing))
                            .accessibilityLabel(kind.words.label)
                    }
                    Text(would).font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(theme.mute)
                    Button("Mute", action: mute).buttonStyle(MunimButton())
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("Mute")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(theme.accent)
        .presentationDetents([.medium, .large])
        .presentationBackground(theme.bg)
        .onAppear { typing = true }
        .onChange(of: typed) { wrong = nil }
        .task(id: [kind.rawValue, name]) { await tryIt() }
    }

    /// Asked once typing has paused: each new letter cancels the wait before it.
    private func tryIt() async {
        guard !name.isEmpty else { return would = "Type something to see what it would hide." }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let asked = try await reader.attempt { try await $0.readerApiTryMute(query: .init(kind: .init(rawValue: kind.rawValue)!, name: name)).ok.body.json }
            if let asked, !Task.isCancelled {
                would = "This would have hidden \(asked.week) \(asked.week == 1 ? "item" : "items") last week."
            }
        } catch {
            if !Task.isCancelled { would = reason(error) }
        }
    }

    /// The button is always live: pressed with nothing typed, it says what is missing.
    private func mute() {
        guard !name.isEmpty else { return wrong = "Type what to hide first." }
        Task {
            do {
                try await reader.mute(kind, name)
                dismiss()
            } catch {
                wrong = reason(error)
            }
        }
    }
}

/// What the owner never wants to see, and what that hid: the web's Muted screen.
struct MutedView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(reader.mutes?.mutes ?? [], id: \.id) { mute in
                    line(mute.name, "\(MuteKind(rawValue: mute.kind.rawValue)!.words.of) · \(mute.week) hidden last week") {
                        Button("Unmute") { Task { await reader.unmute(mute) } }
                            .accessibilityLabel("Unmute \(mute.name)")
                    }
                }
                if reader.mutes?.mutes.isEmpty == true { Quiet("Nothing is muted.") }
                Button("Mute something") { adding = true }.frame(minHeight: 44).tint(theme.accent)
            } header: {
                SectionLabel("Muted")
            } footer: {
                Text("Muted items leave every list, Today and the Digest. They are hidden, not deleted. What you saved, tagged, highlighted or put on Read later always stays.")
                    .font(.sans(13, relativeTo: .footnote))
                    .foregroundStyle(theme.mute)
            }
            .listRowBackground(theme.panel)
            .listRowSeparatorTint(Theme.rule)

            if let lately = reader.mutes?.lately, !lately.isEmpty {
                Section {
                    ForEach(lately, id: \.id) { item in
                        HStack(spacing: 10) {
                            SourceTag(source: item.source.rawValue, icon: item.icon, size: 24).frame(width: 28)
                            line(item.title, "Hidden by \(item.by)") {
                                Button("Show it") { Task { await reader.showMuted(item.id) } }
                                    .accessibilityLabel("Show it: \(item.title)")
                            }
                        }
                    }
                } header: {
                    SectionLabel("Hidden lately")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)
            }
        }
        .font(.sans(16))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("Muted")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadMutes() }
        .task { await reader.loadMutes() }
        .sheet(isPresented: $adding) { MuteSheet() }
    }

    private func line(_ name: String, _ says: String, @ViewBuilder button: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(2)
                Text(says).font(.meta(12)).foregroundStyle(theme.mute)
            }
            Spacer()
            button()
                .font(.sans(15, .semibold))
                .frame(minHeight: 44)
                .contentShape(.rect)
                .tint(theme.accent)
                .buttonStyle(.borderless)
        }
        .accessibilityElement(children: .contain)
    }
}
