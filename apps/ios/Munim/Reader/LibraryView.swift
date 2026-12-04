import SwiftUI

/// What the owner has kept: the second tab.
struct LibraryView: View {
    enum Shelf: Hashable {
        case later, saved, highlights
    }

    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    shelf("Read later", .later, reader.counts?.later)
                    shelf("Saved", .saved, reader.counts?.saved)
                    shelf("Highlights", .highlights, reader.counts?.highlights)
                } header: {
                    SectionLabel("Yours")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Library")
            .screenHeader("Library")
            .task { await reader.loadCounts() }
            .navigationDestination(for: Shelf.self) { shelf in
                if shelf == .highlights {
                    HighlightsView { path.append($0) }
                } else {
                    ShelfView(shelf: shelf) { path.append(Opened(id: $0.id)) }
                }
            }
            .navigationDestination(for: Opened.self) { ItemView(opened: $0) }
        }
    }

    private func shelf(_ name: String, _ shelf: Shelf, _ count: Int?) -> some View {
        NavigationLink(value: shelf) {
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
    let shelf: LibraryView.Shelf
    let open: (Api.ItemOut) -> Void

    @State private var address = ""
    @State private var busy = false
    @State private var refused: String?
    @FocusState private var typing: Bool

    var body: some View {
        ItemList(
            query: Reader.Query(show: shelf == .later ? .later : .saved),
            empty: shelf == .later ? "Nothing to read later." : "Nothing saved yet.",
            open: open
        ) {
            if shelf == .later {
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
        .navigationTitle(shelf == .later ? "Read later" : "Saved")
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
