import SwiftUI

/// What the owner has kept and what they follow: the second tab.
struct LibraryView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    row("Read later", .later, reader.counts?.later)
                    row("Saved", .saved, reader.counts?.saved)
                    row("Highlights", .highlights, reader.counts?.highlights)
                } header: {
                    SectionLabel("Yours")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)

                Section {
                    row("RSS feeds", .feeds, reader.feeds?.count)
                    row("Watches", .watches, reader.counts?.watches)
                    row("Digest", .digest, nil)
                } header: {
                    SectionLabel("Following")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Library")
            .screenHeader("Library")
            .task {
                async let counts: Void = reader.loadCounts()
                async let feeds: Void = reader.loadFeeds()
                _ = await (counts, feeds)
            }
            .readerPlaces($path)
        }
    }

    private func row(_ name: String, _ place: Place, _ count: Int?) -> some View {
        NavigationLink(value: place) {
            HStack {
                Text(name).font(.sans(16))
                Spacer()
                Text(count.map(String.init) ?? "").font(.mono(12.5)).foregroundStyle(theme.mute)
            }
            .frame(minHeight: 30)
        }
    }
}

/// Read later, with the field that saves a page by its address, or Saved.
struct ShelfView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let later: Bool
    let open: (Api.ItemOut) -> Void

    @State private var address = ""
    @State private var busy = false
    @State private var refused: String?
    @FocusState private var typing: Bool

    var body: some View {
        ItemList(
            query: Reader.Query(show: later ? .later : .saved),
            empty: later ? "Nothing to read later." : "Nothing saved yet.",
            open: open
        ) {
            if later {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Page address")
                    HStack(spacing: 8) {
                        TextField("example.com/an-article", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing)
                            .onSubmit(save)
                            .modifier(MunimField(focused: typing))
                            .accessibilityLabel("Page address")
                        Button(busy ? "Saving…" : "Save page", action: save)
                            .buttonStyle(MunimButton())
                            .frame(width: 118)
                            .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let refused {
                        StatusLine(text: refused, bad: true)
                    } else {
                        Text("Munim fetches that one page and keeps its article. It never follows a link from it or goes round a paywall.")
                            .font(.sans(13.5, relativeTo: .footnote))
                            .foregroundStyle(theme.mute)
                    }
                }
            } else {
                Text("A saved item is kept whole on your server: its text, every reply and its pictures, as the source gave them.")
                    .font(.sans(13.5, relativeTo: .footnote))
                    .foregroundStyle(theme.mute)
            }
        }
        .navigationTitle(later ? "Read later" : "Saved")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() {
        guard !busy, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        refused = nil
        Task {
            do {
                try await reader.savePage(address)
                address = ""
                typing = false
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}
