import SwiftUI

/// Whether a highlight has every word typed: in its words, its note, its tags, or what it is
/// from. The web's rule (`hasWords` in `reader/units.ts`), with its cases.
func hasWords(_ highlight: Api.HighlightOut, _ typed: String) -> Bool {
    let all = ([highlight.quote, highlight.note ?? "", highlight.title, highlight.origin] + highlight.tags).joined(separator: "\n").lowercased()
    return typed.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { all.contains($0) }
}

/// Which highlights are listed. The web's `KINDS`.
enum Noted: String, CaseIterable {
    case all = "All", noted = "With a note", written = "Handwritten", spoken = "Spoken", books = "In books"

    func has(_ highlight: Api.HighlightOut) -> Bool {
        let place = highlight.place
        return switch self {
        case .all: true
        case .noted: place.noted
        case .written: place.ink != nil
        case .spoken: place.noted && place.made == .spoken
        case .books: highlight.bookId != nil
        }
    }
}

/// The marked words as they are marked: filled, underlined, ringed or barred at the side. A
/// drawing is shown on its picture, and a note by itself needs no words.
struct QuoteMarked: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let place: Api.HighlightPlace
    var picture: String?
    var size: CGFloat = 16

    var body: some View {
        let words = Text(place.quote).font(.sans(size)).foregroundStyle(theme.ink)
        switch place.mark {
        case .highlight:
            words.padding(.horizontal, 3).background(place.tint.mark(theme), in: .rect(cornerRadius: 2)).multilineTextAlignment(.leading)
        case .underline: words.underline(color: theme.accent).multilineTextAlignment(.leading)
        case .circle:
            words.padding(.horizontal, 10).padding(.vertical, 3).multilineTextAlignment(.leading)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.accent, lineWidth: 2))
        case .bar:
            words.multilineTextAlignment(.leading).padding(.leading, 11)
                .overlay(alignment: .leading) { Rectangle().fill(theme.accent).frame(width: 3) }
        case .picture:
            if let picture, let server = session.server {
                AsyncImage(url: URL(string: picture, relativeTo: server)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit().overlay { Drawing(strokes: place.strokes ?? []) }
                    } else {
                        Rectangle().fill(theme.card).frame(height: 140)
                            .overlay { if phase.error != nil { Text("Picture not available").font(.meta(12)).foregroundStyle(theme.mute) } }
                    }
                }
                .frame(maxWidth: 420, maxHeight: 280, alignment: .leading)
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityLabel("Your drawing on a picture")
            }
        case .note: EmptyView()
        }
    }
}

/// A file to hand to iOS's share sheet, once it has been made.
struct Shared: Identifiable {
    let id: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_: UIActivityViewController, context: Context) {}
}

/// Every passage the owner has marked, newest first, with its note and where it is from. They
/// are searched, copied and shared from here (owner's request, approved 2026-12-25).
struct HighlightsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    let open: (Opened) -> Void
    let go: (Place) -> Void
    @State private var editing: Api.HighlightOut?
    /// The highlight whose tags are being changed.
    @State private var tagging: Api.HighlightOut?
    @State private var typed = ""
    @State private var kind = Noted.all
    @State private var tint: Tint?
    /// A book opened at a highlight in it.
    @State private var book: BookAt?
    @State private var sharing: Shared?
    @State private var preparing = false

    var body: some View {
        Group {
            if pad == nil { list } else { cards }
        }
        .background(theme.bg)
        .navigationTitle("Highlights")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadHighlights() }
        .task {
            async let highlights: Void = reader.loadHighlights()
            async let asks: Void = reader.loadAsks()
            _ = await (highlights, asks)
        }
        .sheet(item: $sharing) { ShareSheet(file: $0.id).presentationDetents([.medium, .large]) }
        .sheet(item: $editing) { NoteSheet(id: $0.id) }
        .fullScreenCover(item: $book) { BookScreen(id: $0.id, title: $0.title, at: $0.at) }
        .sheet(item: $tagging) { highlight in
            TagSheet(tags: highlight.tags) { names in Task { await reader.tag(highlight: highlight.id, names) } }
        }
    }

    private var list: some View {
        List {
            if let highlights = reader.highlights {
                if highlights.isEmpty {
                    none.listRowSeparator(.hidden).listRowBackground(theme.bg)
                } else {
                    let shown = highlights.filter { kind.has($0) && hasWords($0, typed) && (tint == nil || $0.place.tint == tint) }
                    VStack(alignment: .leading, spacing: 8) { search; kinds }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.bg)
                    ForEach(shown) { highlight in
                        row(highlight)
                            .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(theme.bg.overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).padding(.horizontal, 16) })
                            .swipeActions(edge: .trailing) {
                                Button("Note", systemImage: "square.and.pencil") { editing = highlight }.tint(theme.a2)
                                Button("Tags", systemImage: "tag") { tagging = highlight }.tint(theme.dim)
                            }
                    }
                    share(shown, of: highlights.count).listRowSeparator(.hidden).listRowBackground(theme.bg)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120).listRowSeparator(.hidden).listRowBackground(theme.bg)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// An iPad's: two columns of cards, read across.
    private var cards: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let highlights = reader.highlights {
                    if highlights.isEmpty {
                        none
                    } else {
                        let shown = highlights.filter { kind.has($0) && hasWords($0, typed) && (tint == nil || $0.place.tint == tint) }
                        HStack(spacing: 12) { search.frame(maxWidth: 420); kinds }
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(0..<2, id: \.self) { column in
                                LazyVStack(spacing: 16) {
                                    ForEach(shown.enumerated().filter { $0.offset % 2 == column }.map(\.element)) { highlight in
                                        row(highlight).buttonStyle(.plain).padding(.vertical, 4).boxed()
                                    }
                                }
                            }
                        }
                        share(shown, of: highlights.count)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(16)
        }
    }

    private var none: some View {
        Text(pad == nil ? "Nothing highlighted yet. Select some words in an item and choose Highlight." : "Nothing here yet. Circle, underline or highlight something you read.")
            .font(.sans(15))
            .foregroundStyle(theme.mute)
            .frame(maxWidth: .infinity, minHeight: 120)
    }

    @ViewBuilder private func share(_ shown: [Api.HighlightOut], of all: Int) -> some View {
        if shown.isEmpty {
            Text(typed.isEmpty ? "No highlight is of that kind or colour." : "No highlight has those words.").font(.sans(15)).foregroundStyle(theme.mute)
        } else {
            Button(preparing ? "Preparing the file…" : "Share \(shown.count == all ? "all" : "\(shown.count)") as Markdown") {
                preparing = true
                Task {
                    sharing = await reader.markdown(shown.map(\.id)).map(Shared.init)
                    preparing = false
                }
            }
            .disabled(preparing)
            .font(.sans(15, .semibold))
            .foregroundStyle(theme.accent)
            .frame(minHeight: 44)
        }
    }

    private var kinds: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                TintDots(on: tint) { tint = tint == $0 ? nil : $0 }
                ForEach(Noted.allCases, id: \.self) { each in Chip(title: each.rawValue, on: kind == each) { kind = each } }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var search: some View {
        TextField("Search highlights", text: $typed, prompt: Text("Search highlights").foregroundStyle(theme.mute))
            .font(.sans(16))
            .foregroundStyle(theme.ink)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(theme.card, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.dim))
    }

    private func row(_ highlight: Api.HighlightOut) -> some View {
        Button {
            // One made in an item opens the item at it; one made in an answer, its conversation.
            if let id = highlight.bookId {
                book = BookAt(id: id, title: highlight.title, at: highlight.at)
            } else if let item = highlight.itemId {
                open(Opened(id: item, highlight: highlight.id))
            } else if let ask = highlight.askId, let first = conversations(reader.asks ?? []).first(where: { $0.contains { $0.id == ask } })?.first {
                go(.conversation(first: first.id))
            } else if let kind = highlight.digestKind, let day = highlight.digestDay {
                go(.digestOf(kind: kind.rawValue, day: day))
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                QuoteMarked(place: highlight.place, picture: highlight.picture)
                if highlight.place.noted { NoteSaid(place: highlight.place) }
                HStack(spacing: 8) {
                    if let source = highlight.source {
                        SourceTag(source: source.rawValue, icon: highlight.icon, size: 14)
                    } else if highlight.bookId != nil {
                        Image(systemName: "book").font(.system(size: 12)).foregroundStyle(theme.mute).accessibilityLabel("Book")
                    } else {
                        AIBadge()
                    }
                    Text(highlight.at.map { "\(highlight.title), page \(BookMeasure.page(at: $0))" } ?? highlight.title).font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                }
                // Its own tags, apart from its item's.
                if !highlight.tags.isEmpty {
                    Text(highlight.tags.joined(separator: " · ")).font(.meta(12, .semibold)).foregroundStyle(theme.accent).lineLimit(1)
                        .accessibilityLabel("Tags: \(highlight.tags.joined(separator: ", "))")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = highlight.quote }
            ShareLink("Share", item: "\(highlight.quote)\n\n\(highlight.title)")
            Button("Note, or remove", systemImage: "square.and.pencil") { editing = highlight }
            Button("Tags", systemImage: "tag") { tagging = highlight }
        }
    }
}

/// A highlight's note, to write or change, and the way to remove the highlight.
struct NoteSheet: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let id: Int
    @State private var note = ""
    /// The note as it was when this opened.
    @State private var was = ""
    @State private var removing = false
    @FocusState private var typing: Bool

    private var highlight: Api.HighlightOut? { reader.highlights?.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let highlight { QuoteMarked(place: highlight.place, picture: highlight.picture) }
                    if let ink = highlight?.ink {
                        InkPicture(ink: ink, words: highlight?.how == .written ? highlight?.note ?? "" : "")
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.card, in: .rect(cornerRadius: 8))
                    }
                    if let highlight, highlight.place.mark == .highlight {
                        TintDots(on: highlight.place.tint) { tint in Task { await reader.tint(id, tint) } }.padding(.leading, -8)
                    }
                    SectionLabel("Note")
                    // What was written or said is read into words, which can be put right here.
                    Text(highlight?.ink != nil ? "Read from your handwriting. Changing the words leaves the ink as it is."
                        : highlight?.how == .spoken ? "Written down from your voice." : "What you want to remember about it").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
                    TextField("", text: $note, axis: .vertical)
                        .accessibilityLabel("Note")
                        .lineLimit(3...8)
                        .focused($typing)
                        .font(.sans(16))
                        .padding(12)
                        .background(theme.card, in: .rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(typing ? theme.accent : theme.line))
                        .accessibilityLabel("Note")
                    Button("Remove highlight") { removing = true }
                        .font(.sans(15, .semibold))
                        .tint(theme.a3)
                        .frame(minHeight: 44)
                        // Asked first, like anything that cannot be taken back with one tap.
                        .confirmationDialog("Remove this highlight?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove it", role: .destructive) {
                                Task {
                                    await reader.removeHighlight(id)
                                    dismiss()
                                }
                            }
                        } message: {
                            Text("Its note goes with it.")
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await reader.note(id, note.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                    }
                }
            }
            .task {
                if reader.highlights == nil { await reader.loadHighlights() }
                note = highlight?.note ?? ""
                was = note
            }
        }
        // Once something is typed only Cancel throws it away, not a swipe.
        .interactiveDismissDisabled(note != was)
        .presentationDetents([.medium, .large])
    }
}
