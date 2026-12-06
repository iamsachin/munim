import SwiftUI

/// Tags: the words the owner files items and highlights under (owner's request, 2026-12-07,
/// as on the web; not in the mockups). An item's are under its title, a highlight's in its
/// row, and the Library lists them all: each is a view of what is under it.

/// A tag as it is kept: lower case, single spaces, at most forty characters. The server does
/// the same, and what it answers is what is shown; this is what is shown until it has.
func tidyTag(_ typed: String) -> String {
    String(typed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
        .trimmingCharacters(in: .whitespaces)
}

/// Which of four colours a tag is drawn in: always the same for the same name, so that tags
/// are told apart at a glance (owner's choice, 2026-12-07). The web's rule, with its test
/// cases (`tagTone` in `reader/Tags.tsx`): the name's UTF-16 units added up, and the
/// remainder by four. In order: blue, purple, green, the accent.
func tagTone(_ name: String) -> Int {
    name.utf16.reduce(0) { $0 + Int($1) } % 4
}

extension Theme {
    func tone(ofTag name: String) -> Color { [a2, a4, ok, accent][tagTone(name)] }
}

extension Api.TagOut: Identifiable {
    public var id: String { name }
}

/// An open item's tags, and the way to add one, as the web has them (owner's request,
/// 2026-12-07): each tag leads to everything under it and has a mark that takes it off, and
/// after them is a pill with a plus. Pressed, the pill is an empty tag to type in: Return
/// makes it a tag and leaves an empty one for the next. While it is open, the tags already in
/// use are offered under it, one touch each.
struct TagRow: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let tags: [String]
    /// What is done with the tags it is to have: all of them.
    let set: ([String]) -> Void
    @State private var adding = false
    @State private var typed = ""
    @FocusState private var typing: Bool

    /// The tags in use that this does not have.
    private var offered: [String] { (reader.tags ?? []).map(\.name).filter { !tags.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        let tone = theme.tone(ofTag: tag)
                        HStack(spacing: 0) {
                            NavigationLink(value: Place.tagged(tag)) {
                                Text(tag).font(.sans(12.5, .semibold, relativeTo: .caption)).foregroundStyle(tone)
                                    .padding(.leading, 10)
                                    .frame(minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel("Tag: \(tag)")
                            Button {
                                set(tags.filter { $0 != tag })
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(tone.opacity(0.7))
                                    .padding(.leading, 8)
                                    .padding(.trailing, 10)
                                    .frame(minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel("Remove tag \(tag)")
                        }
                        .buttonStyle(.plain)
                        .background { pill(tone.opacity(0.4), fill: tone.opacity(0.12)) }
                    }
                    if adding {
                        TextField("", text: $typed)
                            .font(.sans(12.5, .semibold, relativeTo: .caption))
                            .foregroundStyle(theme.ink)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing)
                            .onSubmit {
                                add()
                                // An empty one for the next: the keyboard stays.
                                typing = true
                            }
                            .frame(minWidth: 80)
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background { pill(theme.accent) }
                            .accessibilityLabel("New tag")
                    } else {
                        Button {
                            adding = true
                            typing = true
                        } label: {
                            Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.mute)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background { pill(theme.dim) }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add tag")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if adding, !offered.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(offered, id: \.self) { name in
                            Button(name) { set(tags + [name]) }
                                .font(.sans(13.5, relativeTo: .footnote))
                                .foregroundStyle(theme.accent)
                                .frame(minHeight: 44)
                                .accessibilityLabel("Use tag \(name)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        // Left with a name in it, it is a tag; left empty, it is the plus again.
        .onChange(of: typing) {
            if !typing {
                add()
                adding = false
            }
        }
        .task { await reader.loadTags() }
    }

    /// A tag's shape: small (owner's request, 2026-12-07), inside 44 pt that take the touch.
    private func pill(_ edge: Color, fill: Color = .clear) -> some View {
        Capsule().fill(fill).overlay(Capsule().strokeBorder(edge)).frame(height: 26)
    }

    private func add() {
        let name = tidyTag(typed)
        if !name.isEmpty, !tags.contains(name) { set(tags + [name]) }
        typed = ""
    }
}

/// A highlight's tags, to add to and take from: a field for a new one, and under it every
/// tag in use, ticked if the highlight has it. Each change is kept at once. (An open item's
/// are changed where they are shown; a highlight's row is one button, with no room for that.)
struct TagSheet: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// The tags it has, and what is done with the tags it is to have.
    let tags: [String]
    let set: ([String]) -> Void
    @State private var own: [String] = []
    @State private var typed = ""
    @State private var missing = false
    @FocusState private var typing: Bool

    /// Its own and every other in use, by name.
    private var all: [String] { Set(own + (reader.tags ?? []).map(\.name)).sorted() }

    var body: some View {
        NavigationStack {
            List {
                Field(label: "Tag", hint: "Kept in lower case. Tick one below to use it again.", wrong: missing ? "Type a tag first" : nil) {
                    HStack(spacing: 8) {
                        TextField("", text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing)
                            .onSubmit(add)
                            .modifier(MunimField(focused: typing))
                            .accessibilityLabel("Tag")
                        Button("Add tag", action: add).buttonStyle(MunimButton()).frame(width: 110)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(theme.bg)
                ForEach(all, id: \.self) { name in
                    let on = own.contains(name)
                    Button {
                        if on { own.removeAll { $0 == name } } else { own.append(name) }
                        set(own)
                    } label: {
                        HStack {
                            Text(name).font(.sans(16)).foregroundStyle(theme.ink)
                            Spacer()
                            if on { Image(systemName: "checkmark").foregroundStyle(theme.accent) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .listRowBackground(theme.bg)
                    .listRowSeparatorTint(Theme.rule)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(theme.accent)
        .onAppear { own = tags }
        .task { await reader.loadTags() }
    }

    /// The button is always live: pressed with nothing typed, it says what is missing.
    private func add() {
        let name = tidyTag(typed)
        guard !name.isEmpty else {
            missing = true
            return
        }
        if !own.contains(name) {
            own.append(name)
            set(own)
        }
        typed = ""
        missing = false
    }
}

/// Every tag in use, with how much is under it: one of the Library's lists.
struct TagsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let go: (Place) -> Void

    var body: some View {
        List {
            if let tags = reader.tags {
                if tags.isEmpty {
                    Text("No tags yet. Open an item and choose Add tag.")
                        .font(.sans(15))
                        .foregroundStyle(theme.mute)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.bg)
                } else {
                    ForEach(tags) { tag in
                        Button {
                            go(.tagged(tag.name))
                        } label: {
                            HStack {
                                Text(tag.name).font(.sans(16, .semibold)).foregroundStyle(theme.ink)
                                Spacer()
                                Text("\(tag.items + tag.highlights)").font(.meta(13)).foregroundStyle(theme.mute)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.dim)
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(tag.name), \(tag.items + tag.highlights)")
                        .listRowBackground(theme.bg)
                        .listRowSeparatorTint(Theme.rule)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120).listRowSeparator(.hidden).listRowBackground(theme.bg)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("Tags")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadTags() }
        .task { await reader.loadTags() }
    }
}

/// Everything under one tag: the highlights that have it, then the items that do.
struct TaggedView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let name: String
    let open: (Opened) -> Void

    var body: some View {
        let marked = (reader.highlights ?? []).filter { $0.tags.contains(name) }
        ItemList(query: Reader.Query(tag: name), empty: marked.isEmpty ? "Nothing has this tag." : "No item has this tag.", open: { open(Opened(id: $0.id)) }) {
            if !marked.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Highlights")
                    ForEach(marked) { highlight in
                        Button {
                            // One made in an item opens the item at it.
                            if let item = highlight.itemId { open(Opened(id: item, highlight: highlight.id)) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(highlight.quote)
                                    .font(.sans(15))
                                    .foregroundStyle(theme.ink)
                                    .padding(.horizontal, 3)
                                    .background(theme.mark, in: .rect(cornerRadius: 2))
                                    .multilineTextAlignment(.leading)
                                Text(highlight.title).font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    SectionLabel("Items")
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await reader.loadHighlights() }
    }
}
